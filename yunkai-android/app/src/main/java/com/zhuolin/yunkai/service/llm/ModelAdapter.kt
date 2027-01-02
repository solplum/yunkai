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

// Zero-regex RFC 8259 JSON number validator.
private fun isValidJsonNumber(s: String): Boolean {
    val n = s.length
    if (n == 0) return false
    var i = 0
    if (s[i] == '-') {
        i++
        if (i >= n) return false
    }
    if (s[i] == '0') {
        i++
    } else if (s[i] in '1'..'9') {
        i++
        while (i < n && s[i] in '0'..'9') i++
    } else {
        return false
    }
    if (i < n && s[i] == '.') {
        i++
        if (i >= n || s[i] !in '0'..'9') return false
        while (i < n && s[i] in '0'..'9') i++
    }
    if (i < n && (s[i] == 'e' || s[i] == 'E')) {
        i++
        if (i < n && (s[i] == '+' || s[i] == '-')) i++
        if (i >= n || s[i] !in '0'..'9') return false
        while (i < n && s[i] in '0'..'9') i++
    }
    return i == n
}

// Fast JSON string value extractor bounded strictly inside [fromIndex, toIndex) so it cannot leak across objects.
internal fun extractFastJsonString(
    payload: String,
    fieldMarker: String,
    fromIndex: Int = 0,
    toIndex: Int = payload.length,
): String? {
    val limit = minOf(toIndex, payload.length)
    val idx = payload.indexOf(fieldMarker, fromIndex)
    if (idx < 0 || idx + fieldMarker.length > limit) return null
    var i = idx + fieldMarker.length
    while (i < limit && (payload[i] == ' ' || payload[i] == '\t' || payload[i] == '\r' || payload[i] == '\n')) i++
    if (i >= limit || payload[i] != '"') return null
    i++
    val start = i
    var hasEscape = false
    while (i < limit) {
        val c = payload[i]
        if (c == '"') {
            return if (!hasEscape) payload.substring(start, i) else unescapeJsonSlice(payload, start, i)
        }
        if (c == '\\') {
            hasEscape = true
            i += 2
            continue
        }
        if (c < ' ') return null
        i++
    }
    return null
}

// Finds the matching closing '}' for a '{' at openBraceIdx, respecting strings and escapes.
internal fun findObjectClose(s: String, openBraceIdx: Int): Int {
    val n = s.length
    if (openBraceIdx < 0 || openBraceIdx >= n || s[openBraceIdx] != '{') return -1
    var depth = 0
    var inStr = false
    var i = openBraceIdx
    while (i < n) {
        val c = s[i]
        if (inStr) {
            if (c == '\\') {
                i += 2
                continue
            }
            if (c == '"') inStr = false
        } else {
            if (c == '"') inStr = true
            else if (c == '{') depth++
            else if (c == '}') {
                depth--
                if (depth == 0) return i
            }
        }
        i++
    }
    return -1
}

// Extracts a direct string field inside the object following objectMarker (e.g. "delta":{...}).
internal fun extractFastFieldInObject(payload: String, objectMarker: String, fieldMarker: String): String? {
    val objKeyIdx = payload.indexOf(objectMarker)
    if (objKeyIdx < 0) return null
    var brace = objKeyIdx + objectMarker.length
    val n = payload.length
    while (brace < n && (payload[brace] == ' ' || payload[brace] == '\t' || payload[brace] == '\r' || payload[brace] == '\n')) brace++
    if (brace >= n || payload[brace] != '{') return null
    val closeIdx = findObjectClose(payload, brace)
    if (closeIdx < 0) return null
    return extractFastJsonString(payload, fieldMarker, brace + 1, closeIdx)
}

private fun unescapeJsonSlice(s: String, start: Int, end: Int): String? {
    val sb = StringBuilder(end - start)
    var i = start
    while (i < end) {
        val c = s[i]
        if (c != '\\') {
            sb.append(c)
            i++
            continue
        }
        if (i + 1 >= end) return null
        when (val esc = s[i + 1]) {
            '"', '\\', '/' -> { sb.append(esc); i += 2 }
            'b' -> { sb.append('\b'); i += 2 }
            'f' -> { sb.append('\u000C'); i += 2 }
            'n' -> { sb.append('\n'); i += 2 }
            'r' -> { sb.append('\r'); i += 2 }
            't' -> { sb.append('\t'); i += 2 }
            'u' -> {
                if (i + 6 > end) return null
                var code = 0
                for (k in 0 until 4) {
                    val h = s[i + 2 + k]
                    val v = when (h) {
                        in '0'..'9' -> h - '0'
                        in 'a'..'f' -> h - 'a' + 10
                        in 'A'..'F' -> h - 'A' + 10
                        else -> return null
                    }
                    code = (code shl 4) or v
                }
                sb.append(code.toChar())
                i += 6
            }
            else -> return null
        }
    }
    return sb.toString()
}

// The JSON tree reader can retain unquoted literals. Check those before sending arguments downstream.
private fun JsonElement.hasValidLiterals(): Boolean = when (this) {
    JsonNull -> true
    is JsonObject -> values.all { it.hasValidLiterals() }
    is JsonArray -> all { it.hasValidLiterals() }
    is JsonPrimitive -> isString || content == "true" || content == "false" || isValidJsonNumber(content)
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
