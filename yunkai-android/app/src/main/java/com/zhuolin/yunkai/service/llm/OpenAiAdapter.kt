package com.zhuolin.yunkai.service.llm

import com.zhuolin.yunkai.model.AppConfig
import com.zhuolin.yunkai.model.ChatMsg
import com.zhuolin.yunkai.model.FunctionCall
import com.zhuolin.yunkai.model.ToolCall
import com.zhuolin.yunkai.model.ToolDef
import com.zhuolin.yunkai.service.LlmClient
import com.zhuolin.yunkai.service.OpenAiMessage
import java.io.IOException
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.Request
import okio.BufferedSource

object OpenAiAdapter : ModelAdapter {
    override val protocol = ModelProtocol.OPENAI

    private fun request(cfg: AppConfig, endpoint: String): Request.Builder {
        val base = cfg.baseUrl.trim().toHttpUrl()
        val path = base.encodedPath.trimEnd('/').removeSuffix("/chat/completions").removeSuffix("/models")
        return Request.Builder()
            .url(base.newBuilder().encodedPath("$path/$endpoint").fragment(null).build())
            .header("Authorization", "Bearer ${cfg.apiKey}")
    }

    override fun buildChatRequest(
        cfg: AppConfig,
        model: String,
        messages: List<ChatMsg>,
        tools: List<ToolDef>?,
        stream: Boolean,
    ): Request = request(cfg, "chat/completions")
        .postJson(LlmClient.buildRequestBody(model, messages, tools, stream))
        .build()

    override fun parseChatResponse(body: String): OpenAiMessage {
        val message = firstChoice(body)?.obj("message") ?: return OpenAiMessage()
        val calls = message.array("tool_calls").mapIndexedNotNull { index, value ->
            val call = value as? JsonObject ?: return@mapIndexedNotNull null
            val function = call.obj("function") ?: return@mapIndexedNotNull null
            val name = function.string("name")?.takeIf { it.isNotBlank() } ?: return@mapIndexedNotNull null
            ToolCall(
                id = call.string("id")?.takeIf { it.isNotBlank() } ?: "call_$index",
                type = call.string("type")?.takeIf { it.isNotBlank() } ?: "function",
                function = FunctionCall(name, function["arguments"].jsonArguments()),
            )
        }
        return OpenAiMessage(message.string("content").orEmpty(), calls.ifEmpty { null })
    }

    override fun parseStream(
        source: BufferedSource,
        onDelta: (String) -> Unit,
        onThinking: ((String) -> Unit)?,
        onEmit: () -> Unit,
    ): OpenAiMessage {
        val output = StreamOutput(onDelta, onThinking, onEmit)
        val pending = sortedMapOf<Int, PendingTool>()
        while (true) {
            val payload = source.readSseData()
                ?: throw IOException("流式响应中断（未收到结束标记，内容可能不完整）")
            if (payload == "[DONE]") break
            // Fast path for pure content deltas: skip full JSON AST + literal validation walk.
            if (!payload.contains("\"tool_calls\"") && !payload.contains("\"reasoning") && !payload.contains("\"error\"")) {
                val deltaIdx = payload.indexOf("\"delta\":")
                if (deltaIdx >= 0) {
                    val fastText = extractFastJsonString(payload, "\"content\":", deltaIdx + 8)
                    if (fastText != null) {
                        output.text(fastText)
                        continue
                    }
                }
            }
            val delta = firstChoice(payload)?.obj("delta") ?: continue
            output.thinking(delta.string("reasoning_content")?.takeIf { it.isNotEmpty() } ?: delta.string("reasoning"))
            output.text(delta.string("content"))
            delta.array("tool_calls").forEachIndexed { position, value ->
                val call = value as? JsonObject ?: return@forEachIndexed
                val index = (call["index"] as? JsonPrimitive)?.content?.toIntOrNull()?.takeIf { it >= 0 } ?: position
                val tool = pending.getOrPut(index) { PendingTool() }
                if (tool.add(call)) output.toolEmitted()
            }
        }
        return output.message(pending.mapNotNull { (index, tool) -> tool.toCall(index) })
    }

    private fun firstChoice(body: String): JsonObject? =
        body.jsonObjectOrNull()?.array("choices")?.firstOrNull() as? JsonObject

    private class PendingTool {
        private var id: String? = null
        private var name: String? = null
        private val arguments = StringBuilder()

        fun add(call: JsonObject): Boolean {
            val newId = call.string("id")?.takeIf { it.isNotBlank() }
            val function = call.obj("function")
            val newName = function?.string("name")?.takeIf { it.isNotBlank() }
            if (id == null) id = newId
            if (name == null) name = newName
            val value = function?.get("arguments")
            val fragment = when {
                value == null || value is JsonNull -> ""
                value is JsonPrimitive && value.isString -> value.content
                else -> value.toString()
            }
            arguments.append(fragment)
            return newId != null || newName != null || fragment.isNotEmpty()
        }

        fun toCall(index: Int): ToolCall? = name?.let {
            ToolCall(id ?: "call_$index", "function", FunctionCall(it, JsonPrimitive(arguments.toString()).jsonArguments()))
        }
    }

    override fun buildListModelsRequest(cfg: AppConfig): Request = request(cfg, "models").get().build()

    override fun parseListModelsResponse(body: String): List<String> =
        body.jsonObjectOrNull()?.array("data").orEmpty().mapNotNull { value ->
            (value as? JsonObject)?.string("id")?.takeIf { it.isNotBlank() }
        }
}
