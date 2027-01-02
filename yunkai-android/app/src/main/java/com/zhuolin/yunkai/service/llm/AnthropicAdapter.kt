package com.zhuolin.yunkai.service.llm

import com.zhuolin.yunkai.model.AppConfig
import com.zhuolin.yunkai.model.ChatMsg
import com.zhuolin.yunkai.model.ContentPart
import com.zhuolin.yunkai.model.FunctionCall
import com.zhuolin.yunkai.model.ToolCall
import com.zhuolin.yunkai.model.ToolDef
import com.zhuolin.yunkai.service.LlmClient
import com.zhuolin.yunkai.service.OpenAiMessage
import java.io.IOException
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonArrayBuilder
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonArray
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.encodeToJsonElement
import kotlinx.serialization.json.put
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.Request
import okio.BufferedSource

/** Native Anthropic Messages API adapter. */
object AnthropicAdapter : ModelAdapter {
    override val protocol: ModelProtocol = ModelProtocol.ANTHROPIC

    private const val ANTHROPIC_VERSION = "2023-06-01"
    private val emptyObject = JsonObject(emptyMap())
    private val emptySchema = buildJsonObject { put("type", "object") }

    private fun request(cfg: AppConfig, endpoint: String): Request.Builder {
        val base = cfg.baseUrl.trim().toHttpUrl()
        val path = base.encodedPath.trimEnd('/')
        val root = path.removeSuffix("/v1/messages").removeSuffix("/v1/models").removeSuffix("/v1")
        return Request.Builder()
            .url(base.newBuilder().encodedPath("$root/v1/$endpoint").fragment(null).build())
            .header("x-api-key", cfg.apiKey)
            .header("anthropic-version", ANTHROPIC_VERSION)
    }

    override fun buildChatRequest(
        cfg: AppConfig,
        model: String,
        messages: List<ChatMsg>,
        tools: List<ToolDef>?,
        stream: Boolean,
    ): Request {
        val body = buildJsonObject {
            put("model", model)
            put("max_tokens", LlmClient.MAX_TOKENS)
            put("stream", stream)
            val system = messages.asSequence()
                .filter { it.role.equals("system", ignoreCase = true) }
                .map { message ->
                    message.contentParts?.mapNotNull { if (it.type == "text") it.text else null }
                        ?.joinToString("\n") ?: message.content
                }
                .filter { it.isNotBlank() }
                .joinToString("\n\n")
            if (system.isNotEmpty()) put("system", system)
            put("messages", buildMessages(messages))
            val nativeTools = tools?.mapNotNull { tool ->
                val function = tool.function ?: return@mapNotNull null
                buildJsonObject {
                    put("name", function.name)
                    put("description", function.description)
                    put("input_schema", function.parameters?.let { adapterJson.encodeToJsonElement(it) } ?: emptySchema)
                }
            }
            if (!nativeTools.isNullOrEmpty()) put("tools", buildJsonArray { nativeTools.forEach(::add) })
        }.toString()
        return request(cfg, "messages").postJson(body).build()
    }

    override fun parseChatResponse(body: String): OpenAiMessage {
        val root = body.jsonObjectOrNull()
        val output = StreamOutput({}, null, {})
        val calls = root?.array("content").orEmpty().mapIndexedNotNull { index, element ->
            val block = element as? JsonObject ?: return@mapIndexedNotNull null
            when (block.string("type")) {
                "text" -> output.text(block.string("text"))
                "thinking" -> output.thinking(block.string("thinking"))
                "tool_use" -> return@mapIndexedNotNull toolFrom(block, index)?.toCall()
            }
            null
        }
        if (root?.string("stop_reason") == "max_tokens" && calls.isNotEmpty()) {
            throw IOException("Anthropic 工具调用因达到 max_tokens 上限被截断")
        }
        return output.message(calls)
    }

    override fun parseStream(
        source: BufferedSource,
        onDelta: (String) -> Unit,
        onThinking: ((String) -> Unit)?,
        onEmit: () -> Unit,
    ): OpenAiMessage {
        val output = StreamOutput(onDelta, onThinking, onEmit)
        val toolCalls = sortedMapOf<Int, PendingTool>()
        var stopReason: String? = null
        while (true) {
            val payload = source.readSseData()
                ?: throw IOException("流式响应中断（未收到结束标记，内容可能不完整）")
            if (payload.contains("\"content_block_delta\"") && payload.contains("\"type\":\"text_delta\"") && !payload.contains("\"error\"")) {
                val deltaIdx = payload.indexOf("\"delta\":")
                if (deltaIdx >= 0) {
                    val fastText = extractFastJsonString(payload, "\"text\":", deltaIdx + 8)
                    if (fastText != null) {
                        output.text(fastText)
                        continue
                    }
                }
            }
            val event = payload.jsonObjectOrNull() ?: continue
            when (event.string("type")) {
                "content_block_start" -> {
                    val block = event.obj("content_block") ?: continue
                    when (block.string("type")) {
                        "tool_use" -> {
                            val index = event.index() ?: continue
                            val tool = toolFrom(block, index) ?: continue
                            toolCalls[index] = tool
                            output.toolEmitted()
                        }
                        "text" -> output.text(block.string("text"))
                        "thinking" -> output.thinking(block.string("thinking"))
                    }
                }
                "content_block_delta" -> {
                    val delta = event.obj("delta") ?: continue
                    when (delta.string("type")) {
                        "text_delta" -> output.text(delta.string("text"))
                        "thinking_delta" -> output.thinking(delta.string("thinking"))
                        "input_json_delta" -> {
                            val index = event.index() ?: continue
                            val tool = toolCalls[index] ?: continue
                            val fragment = delta.string("partial_json")?.takeIf { it.isNotEmpty() } ?: continue
                            tool.input.append(fragment)
                            output.toolEmitted()
                        }
                    }
                }
                "message_delta" -> {
                    event.obj("delta")?.string("stop_reason")?.let { stopReason = it }
                }
                "message_stop" -> break
            }
        }
        val calls = toolCalls.values.map { it.toCall() }
        if (stopReason == "max_tokens" && calls.isNotEmpty()) {
            throw IOException("Anthropic 流式工具调用因达到 max_tokens 上限被截断")
        }
        return output.message(calls)
    }

    override fun buildListModelsRequest(cfg: AppConfig): Request = request(cfg, "models").get().build()

    override fun parseListModelsResponse(body: String): List<String> {
        val root = body.jsonObjectOrNull() ?: return emptyList()
        return root.array("data").mapNotNull { (it as? JsonObject)?.string("id")?.takeIf(String::isNotBlank) }
    }

    private fun buildMessages(messages: List<ChatMsg>): JsonArray = buildJsonArray {
        var index = 0
        while (index < messages.size) {
            val message = messages[index]
            if (message.role.equals("system", ignoreCase = true)) {
                index++
                continue
            }
            if (message.role.equals("tool", ignoreCase = true)) {
                val results = mutableListOf<JsonObject>()
                while (index < messages.size && messages[index].role.equals("tool", ignoreCase = true)) {
                    val tool = messages[index++]
                    val id = tool.toolCallId?.takeIf { it.isNotBlank() } ?: continue
                    results += buildJsonObject {
                        put("type", "tool_result")
                        put("tool_use_id", id)
                        put("content", tool.content)
                    }
                }
                if (results.isNotEmpty()) add(turn("user", JsonArray(results)))
                continue
            }
            val content = contentBlocks(message)
            if (content.isNotEmpty()) {
                val role = if (message.role.equals("assistant", ignoreCase = true)) "assistant" else "user"
                add(turn(role, content))
            }
            index++
        }
    }

    private fun turn(role: String, content: JsonArray): JsonObject = buildJsonObject {
        put("role", role)
        put("content", content)
    }

    private fun contentBlocks(message: ChatMsg): JsonArray = buildJsonArray {
        val parts = message.contentParts.orEmpty()
        if (message.contentParts == null && message.content.isNotEmpty()) putText(message.content)
        for (part in parts) {
            when (part.type.lowercase()) {
                "text" -> part.text?.let { if (it.isNotEmpty()) putText(it) }
                "image_url" -> parseImage(part)?.let(::add)
            }
        }
        if (message.role.equals("assistant", ignoreCase = true)) {
            message.toolCalls.orEmpty().forEach { call ->
                add(buildJsonObject {
                    put("type", "tool_use")
                    put("id", call.id)
                    put("name", call.function.name)
                    put("input", call.function.arguments.jsonObjectOrNull() ?: emptyObject)
                })
            }
        }
    }

    private fun JsonArrayBuilder.putText(value: String) {
        add(buildJsonObject {
            put("type", "text")
            put("text", value)
        })
    }

    private fun parseImage(part: ContentPart): JsonObject? {
        val image = parseInlineImage(part.imageUrl?.url) ?: return null
        return buildJsonObject {
            put("type", "image")
            put("source", buildJsonObject {
                put("type", "base64")
                put("media_type", image.mimeType)
                put("data", image.data)
            })
        }
    }

    private fun JsonObject.index(): Int? = (this["index"] as? JsonPrimitive)?.content?.toIntOrNull()?.takeIf { it >= 0 }

    private fun toolFrom(block: JsonObject, index: Int): PendingTool? {
        val name = block.string("name")?.takeIf { it.isNotBlank() } ?: return null
        val id = block.string("id")?.takeIf { it.isNotBlank() } ?: "call_$index"
        return PendingTool(id, name, block["input"].jsonArguments())
    }

    private class PendingTool(private val id: String, private val name: String, private val initialInput: String) {
        val input = StringBuilder()

        fun toCall(): ToolCall {
            // A streamed input replaces the content block's initial object.
            val raw = if (input.isEmpty()) initialInput else input.toString()
            return ToolCall(id, "function", FunctionCall(name, raw.jsonObjectOrNull()?.toString() ?: "{}"))
        }
    }

}
