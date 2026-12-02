package com.zhuolin.yunkai.service.llm

import com.zhuolin.yunkai.model.AppConfig
import com.zhuolin.yunkai.model.ChatMsg
import com.zhuolin.yunkai.model.ToolCall
import com.zhuolin.yunkai.model.ToolDef
import com.zhuolin.yunkai.service.OpenAiMessage
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import okio.BufferedSource

enum class ModelProtocol(val wire: String) {
    AUTO("auto"), OPENAI("openai"), ANTHROPIC("anthropic"), GEMINI("gemini");

    companion object {
        fun sanitize(raw: String?): String = fromWire(raw).wire

        fun resolve(wire: String, baseUrl: String): ModelProtocol {
            val configured = fromWire(wire)
            if (configured != AUTO) return configured

            val url = baseUrl.trim().toHttpUrlOrNull()
            val path = (url?.encodedPath ?: baseUrl.substringBefore('?').substringBefore('#')).lowercase()
            return when {
                url?.host == "api.anthropic.com" || "/v1/messages" in path -> ANTHROPIC
                url?.host == "generativelanguage.googleapis.com" ||
                    ":generatecontent" in path || ":streamgeneratecontent" in path -> GEMINI
                else -> OPENAI
            }
        }

        private fun fromWire(raw: String?): ModelProtocol {
            val normalized = raw?.trim()?.lowercase()
            return entries.firstOrNull { it.wire == normalized } ?: AUTO
        }
    }
}

enum class ModelRole { MAIN, VISION, LIGHT }

object ModelRoleRouter {
    fun pick(cfg: AppConfig, role: ModelRole, longFormActive: Boolean = false): String = when (role) {
        ModelRole.VISION -> cfg.visionModel.trim().ifEmpty { cfg.model }
        ModelRole.LIGHT -> cfg.lightModel.trim().ifEmpty { cfg.model }
        ModelRole.MAIN -> {
            val isZhipu = cfg.baseUrl.contains("bigmodel", ignoreCase = true) ||
                cfg.baseUrl.contains("zhipu", ignoreCase = true)
            if (longFormActive && cfg.longModel.isNotEmpty() && isZhipu) cfg.longModel else cfg.model
        }
    }
}

interface ModelAdapter {
    val protocol: ModelProtocol
    fun buildChatRequest(cfg: AppConfig, model: String, messages: List<ChatMsg>, tools: List<ToolDef>?, stream: Boolean): Request
    fun parseChatResponse(body: String): OpenAiMessage

    // The callbacks receive cumulative text. onEmit marks output that makes a retry unsafe.
    fun parseStream(
        source: BufferedSource,
        onDelta: (String) -> Unit,
        onThinking: ((String) -> Unit)?,
        onEmit: () -> Unit,
    ): OpenAiMessage

    fun buildListModelsRequest(cfg: AppConfig): Request
    fun parseListModelsResponse(body: String): List<String>
}

object ModelAdapters {
    fun forConfig(cfg: AppConfig): ModelAdapter = when (ModelProtocol.resolve(cfg.apiProtocol, cfg.baseUrl)) {
        ModelProtocol.AUTO, ModelProtocol.OPENAI -> OpenAiAdapter
        ModelProtocol.ANTHROPIC -> AnthropicAdapter
        ModelProtocol.GEMINI -> GeminiAdapter
    }
}

internal val adapterJson = Json { encodeDefaults = true; explicitNulls = false }

internal fun String.jsonElementOrNull(): JsonElement? = try {
    adapterJson.parseToJsonElement(this).takeIf { it.hasValidLiterals() }
} catch (_: IllegalArgumentException) {
    null
}

internal fun String.jsonObjectOrNull(): JsonObject? = jsonElementOrNull() as? JsonObject
internal fun JsonObject.obj(key: String): JsonObject? = this[key] as? JsonObject
internal fun JsonObject.array(key: String): List<JsonElement> = (this[key] as? JsonArray).orEmpty()
internal fun JsonObject.string(key: String): String? = (this[key] as? JsonPrimitive)?.takeIf { it.isString }?.content

private val jsonNumber = Regex("-?(?:0|[1-9][0-9]*)(?:\\.[0-9]+)?(?:[eE][+-]?[0-9]+)?")

// The JSON tree reader can retain unquoted literals. Check those before sending arguments downstream.
private fun JsonElement.hasValidLiterals(): Boolean = when (this) {
    JsonNull -> true
    is JsonObject -> values.all { it.hasValidLiterals() }
    is JsonArray -> all { it.hasValidLiterals() }
    is JsonPrimitive -> isString || content == "true" || content == "false" || jsonNumber.matches(content)
}

internal fun JsonElement?.jsonArguments(): String {
    val raw = (this as? JsonPrimitive)?.takeIf { it.isString }?.content
    val element = if (raw == null) this?.takeIf { it.hasValidLiterals() } else raw.jsonElementOrNull()
    if (element == null || element is JsonNull) return "{}"
    return element.toString()
}

internal fun Request.Builder.postJson(body: String): Request.Builder =
    header("Content-Type", "application/json").post(body.toRequestBody("application/json".toMediaType()))

internal fun BufferedSource.readSseData(): String? {
    while (true) {
        val line = readUtf8Line() ?: return null
        if (line.startsWith("data:")) return line.removePrefix("data:").trim()
    }
}

internal data class InlineImage(val mimeType: String, val data: String)

private val inlineImagePattern = Regex("data:([^;\\s,]+);base64,([\\s\\S]+)", RegexOption.IGNORE_CASE)

internal fun parseInlineImage(url: String?): InlineImage? {
    val match = url?.let(inlineImagePattern::matchEntire) ?: return null
    return InlineImage(match.groupValues[1], match.groupValues[2])
}

internal class StreamOutput(
    private val onDelta: (String) -> Unit,
    private val onThinking: ((String) -> Unit)?,
    private val onEmit: () -> Unit,
) {
    private val content = StringBuilder()
    private val reasoning = StringBuilder()

    fun text(chunk: String?) {
        if (chunk.isNullOrEmpty()) return
        content.append(chunk)
        onEmit()
        onDelta(content.toString())
    }

    fun thinking(chunk: String?) {
        if (chunk.isNullOrEmpty()) return
        reasoning.append(chunk)
        onEmit()
        onThinking?.invoke(reasoning.toString())
    }

    fun toolEmitted() = onEmit()

    fun message(toolCalls: List<ToolCall>): OpenAiMessage =
        OpenAiMessage(content = content.toString(), toolCalls = toolCalls.ifEmpty { null })
}
