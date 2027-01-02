package com.zhuolin.yunkai.service.llm

import com.zhuolin.yunkai.model.AppConfig
import com.zhuolin.yunkai.model.ChatMsg
import com.zhuolin.yunkai.model.FunctionCall
import com.zhuolin.yunkai.model.ToolCall
import com.zhuolin.yunkai.model.ToolDef
import com.zhuolin.yunkai.service.LlmClient
import com.zhuolin.yunkai.service.OpenAiMessage
import java.io.IOException
import java.util.UUID
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.add
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.buildJsonArray
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.encodeToJsonElement
import kotlinx.serialization.json.put
import okhttp3.HttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.Request
import okio.BufferedSource

object GeminiAdapter : ModelAdapter {
    override val protocol = ModelProtocol.GEMINI

    private val modelsSuffix = Regex("/models(?:/[^/]+)?$")
    private val queryCredentials = setOf("key", "api_key", "x-goog-api-key")

    private fun modelsUrl(cfg: AppConfig): HttpUrl.Builder {
        val base = cfg.baseUrl.trim().toHttpUrl()
        val path = base.encodedPath.trimEnd('/').replace(modelsSuffix, "")
        val versioned = if (path.endsWith("/v1beta") || path.endsWith("/v1")) path else "$path/v1beta"
        return base.newBuilder().encodedPath("$versioned/models").fragment(null).apply {
            base.queryParameterNames.filter { it.lowercase() in queryCredentials || it.equals("alt", true) }
                .forEach { removeAllQueryParameters(it) }
        }
    }

    private fun request(cfg: AppConfig, url: HttpUrl): Request.Builder =
        Request.Builder().url(url).header("x-goog-api-key", cfg.apiKey)

    override fun buildChatRequest(
        cfg: AppConfig,
        model: String,
        messages: List<ChatMsg>,
        tools: List<ToolDef>?,
        stream: Boolean,
    ): Request {
        val method = if (stream) "streamGenerateContent" else "generateContent"
        val url = modelsUrl(cfg).addPathSegment("${model.removePrefix("models/")}:$method").apply {
            if (stream) addQueryParameter("alt", "sse")
        }.build()
        val body = buildJsonObject {
            val systemParts = messages.filter { it.role == "system" }.flatMap { message ->
                message.contentParts?.mapNotNull { if (it.type == "text") it.text else null }
                    ?: listOf(message.content)
            }.filter { it.isNotEmpty() }
            if (systemParts.isNotEmpty()) {
                put("systemInstruction", buildJsonObject { put("parts", JsonArray(systemParts.map(::textPart))) })
            }
            put("contents", contents(messages))
            val declarations = tools.orEmpty().mapNotNull { it.function }.map { function ->
                buildJsonObject {
                    put("name", function.name)
                    put("description", function.description)
                    function.parameters?.let { put("parameters", adapterJson.encodeToJsonElement(it)) }
                }
            }
            if (declarations.isNotEmpty()) {
                put("tools", buildJsonArray {
                    add(buildJsonObject { put("functionDeclarations", JsonArray(declarations)) })
                })
            }
            put("generationConfig", buildJsonObject {
                put("maxOutputTokens", LlmClient.MAX_TOKENS)
                put("temperature", 0.6)
            })
        }
        return request(cfg, url).postJson(body.toString()).build()
    }

    private fun contents(messages: List<ChatMsg>): JsonArray = buildJsonArray {
        val callNames = mutableMapOf<String, String>()
        val toolResults = mutableListOf<JsonObject>()

        fun flushToolResults() {
            if (toolResults.isEmpty()) return
            add(turn("user", toolResults.toList()))
            toolResults.clear()
        }

        for (message in messages) {
            if (message.role == "tool") {
                val id = message.toolCallId ?: continue
                val name = callNames[id] ?: continue
                toolResults += functionResponse(id, name, message.content)
                continue
            }
            if (message.role == "system") continue
            flushToolResults()
            val parts = messageParts(message)
            when (message.role) {
                "user" -> if (parts.isNotEmpty()) add(turn("user", parts))
                "assistant" -> {
                    val calls = message.toolCalls.orEmpty().map { call ->
                        callNames[call.id] = call.function.name
                        functionCall(call)
                    }
                    if (parts.isNotEmpty() || calls.isNotEmpty()) add(turn("model", parts + calls))
                }
            }
        }
        flushToolResults()
    }

    private fun turn(role: String, parts: List<JsonObject>): JsonObject = buildJsonObject {
        put("role", role)
        put("parts", JsonArray(parts))
    }

    private fun textPart(text: String): JsonObject = buildJsonObject { put("text", text) }

    private fun messageParts(message: ChatMsg): List<JsonObject> = message.contentParts?.mapNotNull { part ->
        when (part.type) {
            "text" -> part.text?.takeIf { it.isNotEmpty() }?.let(::textPart)
            "image_url" -> parseInlineImage(part.imageUrl?.url)?.let { image ->
                buildJsonObject {
                    put("inlineData", buildJsonObject {
                        put("mimeType", image.mimeType)
                        put("data", image.data)
                    })
                }
            }
            else -> null
        }
    } ?: listOfNotNull(message.content.takeIf { it.isNotEmpty() }?.let(::textPart))

    private fun functionCall(call: ToolCall): JsonObject = buildJsonObject {
        put("functionCall", buildJsonObject {
            if (call.id.isNotBlank()) put("id", call.id)
            put("name", call.function.name)
            put("args", call.function.arguments.jsonObjectOrNull() ?: JsonObject(emptyMap()))
        })
    }

    private fun functionResponse(id: String, name: String, content: String): JsonObject = buildJsonObject {
        val value = content.jsonElementOrNull() ?: JsonPrimitive(content)
        put("functionResponse", buildJsonObject {
            if (id.isNotBlank()) put("id", id)
            put("name", name)
            put("response", value as? JsonObject ?: buildJsonObject { put("result", value) })
        })
    }

    override fun parseChatResponse(body: String): OpenAiMessage {
        val output = StreamOutput({}, null, {})
        val calls = mutableListOf<ToolCall>()
        readParts(body, output, calls)
        return output.message(calls)
    }

    override fun parseStream(
        source: BufferedSource,
        onDelta: (String) -> Unit,
        onThinking: ((String) -> Unit)?,
        onEmit: () -> Unit,
    ): OpenAiMessage {
        val output = StreamOutput(onDelta, onThinking, onEmit)
        val calls = mutableListOf<ToolCall>()
        var sawFinishReason = false
        while (true) {
            val payload = source.readSseData() ?: break
            if (payload == "[DONE]") {
                sawFinishReason = true
                break
            }
            // Fast path only when parts holds a single {"text":"..."} object (no extra parts/signatures/candidates).
            val partsMarker = "\"parts\":[{\"text\":"
            val partsIdx = payload.indexOf(partsMarker)
            if (partsIdx >= 0 && payload.indexOf("\"parts\":", partsIdx + 8) < 0 &&
                !payload.contains("\"functionCall\"") && !payload.contains("\"thought\"") &&
                !payload.contains("\"finishReason\"") && !payload.contains("\"error\"") &&
                !payload.contains("\"inlineData\"") && !payload.contains("\"thoughtSignature\"")
            ) {
                val closePart = findObjectClose(payload, partsIdx + 9)
                if (closePart > 0 && closePart + 1 < payload.length && payload[closePart + 1] == ']') {
                    val fastText = extractFastJsonString(payload, "\"text\":", partsIdx + 9, closePart)
                    if (fastText != null) {
                        output.text(fastText)
                        continue
                    }
                }
            }
            if (readParts(payload, output, calls)) {
                sawFinishReason = true
            }
        }
        if (!sawFinishReason && calls.isEmpty()) {
            throw IOException("Gemini 流式响应中断（未收到 finishReason 结束标记）")
        }
        return output.message(calls)
    }

    private fun readParts(body: String, output: StreamOutput, calls: MutableList<ToolCall>): Boolean {
        val candidate = body.jsonObjectOrNull()?.array("candidates")?.firstOrNull() as? JsonObject ?: return false
        for (entry in candidate.obj("content")?.array("parts").orEmpty()) {
            val part = entry as? JsonObject ?: continue
            val text = part.string("text")
            if ((part["thought"] as? JsonPrimitive)?.booleanOrNull == true) output.thinking(text)
            else output.text(text)

            val call = part.obj("functionCall") ?: continue
            val name = call.string("name")?.takeIf { it.isNotBlank() } ?: continue
            val id = call.string("id")?.takeIf { it.isNotBlank() } ?: "call_${UUID.randomUUID()}"
            calls += ToolCall(id, "function", FunctionCall(name, call["args"].jsonArguments()))
            output.toolEmitted()
        }
        return !candidate.string("finishReason").isNullOrBlank()
    }

    override fun buildListModelsRequest(cfg: AppConfig): Request = request(cfg, modelsUrl(cfg).build()).get().build()

    override fun parseListModelsResponse(body: String): List<String> =
        body.jsonObjectOrNull()?.array("models").orEmpty().mapNotNull { entry ->
            (entry as? JsonObject)?.string("name")?.removePrefix("models/")?.takeIf { it.isNotBlank() }
        }
}
