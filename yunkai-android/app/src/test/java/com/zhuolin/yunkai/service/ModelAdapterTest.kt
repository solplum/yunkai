package com.zhuolin.yunkai.service

import com.zhuolin.yunkai.model.AppConfig
import com.zhuolin.yunkai.model.ChatMsg
import com.zhuolin.yunkai.model.ContentImage
import com.zhuolin.yunkai.model.ContentPart
import com.zhuolin.yunkai.model.FunctionCall
import com.zhuolin.yunkai.model.FunctionDef
import com.zhuolin.yunkai.model.JsonSchema
import com.zhuolin.yunkai.model.ToolCall
import com.zhuolin.yunkai.model.ToolDef
import com.zhuolin.yunkai.service.llm.AnthropicAdapter
import com.zhuolin.yunkai.service.llm.GeminiAdapter
import com.zhuolin.yunkai.service.llm.ModelAdapters
import com.zhuolin.yunkai.service.llm.ModelProtocol
import com.zhuolin.yunkai.service.llm.ModelRole
import com.zhuolin.yunkai.service.llm.ModelRoleRouter
import com.zhuolin.yunkai.service.llm.OpenAiAdapter
import java.io.IOException
import java.util.concurrent.TimeUnit
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.int
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import okhttp3.OkHttpClient
import okio.Buffer
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test

class ModelAdapterTest {
    private lateinit var server: MockWebServer
    private val http = OkHttpClient()
    private val json = Json { ignoreUnknownKeys = true }

    @Before
    fun setUp() {
        server = MockWebServer()
        server.start()
    }

    @After
    fun tearDown() {
        server.shutdown()
    }

    private fun cfg(path: String = "/v1", protocol: String = "auto"): AppConfig = AppConfig(
        baseUrl = server.url(path).toString().trimEnd('/'),
        apiKey = "test-key",
        model = "main-model",
        longModel = "long-model",
        apiProtocol = protocol,
    )

    private fun toolDefs(): List<ToolDef> = listOf(
        ToolDef("function", FunctionDef("search", "Search the web", JsonSchema("object"))),
    )

    private fun toolMessages(): List<ChatMsg> = listOf(
        ChatMsg("assistant", "", toolCalls = listOf(
            ToolCall("call-1", "function", FunctionCall("search", "{\"q\":\"one\"}")),
            ToolCall("call-2", "function", FunctionCall("search", "{\"q\":\"two\"}")),
        )),
        ChatMsg("tool", "first", toolCallId = "call-1"),
        ChatMsg("tool", "second", toolCallId = "call-2"),
    )

    private fun requestBody(request: okhttp3.Request): String = Buffer().also { request.body!!.writeTo(it) }.readUtf8()

    private fun execute(request: okhttp3.Request) = http.newCall(request).execute()

    private fun received() = requireNotNull(server.takeRequest(2, TimeUnit.SECONDS))

    @Test
    fun `protocol resolution and role routing are deterministic`() {
        assertEquals("auto", ModelProtocol.sanitize(" AUTO "))
        assertEquals("auto", ModelProtocol.sanitize(null))
        assertEquals("gemini", ModelProtocol.sanitize(" GEMINI "))
        assertEquals("auto", ModelProtocol.sanitize("unknown"))
        assertEquals(ModelProtocol.ANTHROPIC, ModelProtocol.resolve("auto", "https://api.anthropic.com"))
        assertEquals(ModelProtocol.ANTHROPIC, ModelProtocol.resolve("auto", "https://proxy/v1/messages"))
        assertEquals(ModelProtocol.GEMINI, ModelProtocol.resolve("auto", "https://generativelanguage.googleapis.com"))
        assertEquals(ModelProtocol.GEMINI, ModelProtocol.resolve("auto", "https://proxy/models/a:streamGenerateContent"))
        assertEquals(ModelProtocol.GEMINI, ModelProtocol.resolve("auto", "https://proxy/v1beta/models/a:generateContent"))
        assertEquals(ModelProtocol.OPENAI, ModelProtocol.resolve("auto", "https://proxy/chat/completions"))
        assertEquals(ModelProtocol.OPENAI, ModelProtocol.resolve("openai", "https://api.anthropic.com"))

        val c = cfg("/v1").apply {
            visionModel = " vision-model "
            lightModel = " light-model "
        }
        assertEquals("vision-model", ModelRoleRouter.pick(c, ModelRole.VISION))
        assertEquals("light-model", ModelRoleRouter.pick(c, ModelRole.LIGHT))
        val defaults = c.copy(visionModel = " ", lightModel = "")
        assertEquals("main-model", ModelRoleRouter.pick(defaults, ModelRole.VISION))
        assertEquals("main-model", ModelRoleRouter.pick(defaults, ModelRole.LIGHT))
        assertEquals("long-model", ModelRoleRouter.pick(c.copy(baseUrl = "https://open.bigmodel.cn/api"), ModelRole.MAIN, true))
        val zhipu = c.copy(baseUrl = "https://gateway.example/Zhipu/v1")
        assertEquals("long-model", ModelRoleRouter.pick(zhipu, ModelRole.MAIN, true))
        assertEquals("main-model", ModelRoleRouter.pick(zhipu, ModelRole.MAIN))
        assertEquals("main-model", ModelRoleRouter.pick(zhipu.copy(longModel = ""), ModelRole.MAIN, true))
        assertEquals("main-model", ModelRoleRouter.pick(c.copy(baseUrl = "https://other.example"), ModelRole.MAIN, true))
        assertTrue(ModelAdapters.forConfig(c.copy(apiProtocol = "openai")) === OpenAiAdapter)
        assertTrue(ModelAdapters.forConfig(cfg("/v1/messages")) === AnthropicAdapter)
        assertTrue(ModelAdapters.forConfig(cfg(protocol = "gemini")) === GeminiAdapter)
    }

    @Test
    fun `openai builds native request and normalizes object arguments`() {
        server.enqueue(MockResponse().setBody(
            "{\"choices\":[{\"message\":{\"content\":null,\"tool_calls\":[" +
                "{\"id\":\"c1\",\"type\":\"function\",\"function\":{\"name\":\"search\",\"arguments\":{\"q\":\"x\"}}}" +
                "]}}]}",
        ))
        val req = OpenAiAdapter.buildChatRequest(cfg(protocol = "openai"), "open-model", listOf(ChatMsg("user", "", contentParts = listOf(
            ContentPart("text", text = "hi"),
            ContentPart("image_url", imageUrl = ContentImage("data:image/png;base64,AAAA")),
        ))), toolDefs(), false)
        assertEquals("/v1/chat/completions", req.url!!.encodedPath)
        assertEquals("Bearer test-key", req.header("Authorization"))
        val body = requestBody(req)
        assertTrue(body.contains("\"model\":\"open-model\""))
        assertTrue(body.contains("\"max_tokens\":16384"))
        assertTrue(body.contains("\"tools\""))
        assertTrue(body.contains("\"content\":["))
        assertTrue(body.contains("data:image/png;base64,AAAA"))
        val m = OpenAiAdapter.parseChatResponse(execute(req).use { it.body!!.string() })
        val recorded = received()
        assertEquals("POST", recorded.method)
        assertEquals("/v1/chat/completions", recorded.path)
        assertEquals(body, recorded.body.readUtf8())
        assertEquals("", m.content)
        assertEquals("{\"q\":\"x\"}", m.toolCalls!![0].function.arguments)
        server.enqueue(MockResponse().setBody("{\"data\":[{\"id\":\"open-a\"}]}"))
        val listReq = OpenAiAdapter.buildListModelsRequest(cfg(protocol = "openai"))
        assertEquals("/v1/models", listReq.url!!.encodedPath)
        assertEquals(listOf("open-a"), OpenAiAdapter.parseListModelsResponse(execute(listReq).use { it.body!!.string() }))
        assertEquals("GET", received().method)
        assertEquals("/v1/chat/completions", OpenAiAdapter.buildChatRequest(cfg("/v1/chat/completions", "openai"), "m", emptyList(), null, false).url!!.encodedPath)
    }

    @Test
    fun `openai stream accumulates text thinking and fragmented tool calls`() {
        server.enqueue(MockResponse().setBody(
            "data: {\"choices\":[{\"delta\":{\"reasoning_content\":\"think\"}}]}\n\n" +
                "data: {\"choices\":[{\"delta\":{\"reasoning\":\"fallback\"}}]}\n\n" +
                "data: {\"choices\":[{\"delta\":{\"content\":\"hel\"}}]}\n\n" +
                "data: {\"choices\":[{\"delta\":{\"content\":\"lo\"}}]}\n\n" +
                "data: {\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"id\":\"c1\",\"function\":{\"name\":\"search\",\"arguments\":\"{\\\"q\\\"\"}}]}}]}\n\n" +
                "data: {\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"function\":{\"arguments\":\":\\\"x\\\"}\"}}]}}]}\n\n" +
                "data: {\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":1,\"id\":\"c2\",\"function\":{\"name\":\"find\",\"arguments\":[1,2]}}]}}]}\n\n" +
                "data: [DONE]\n\n",
        ))
        val req = OpenAiAdapter.buildChatRequest(cfg(protocol = "openai"), "m", listOf(ChatMsg("user", "q")), null, true)
        val deltas = mutableListOf<String>()
        val thinking = mutableListOf<String>()
        var emits = 0
        val msg = execute(req).use { response ->
            OpenAiAdapter.parseStream(response.body!!.source(), deltas::add, { thinking.add(it) }, { emits++ })
        }
        assertEquals("hello", msg.content)
        assertEquals(listOf("think", "thinkfallback"), thinking)
        assertEquals(listOf("{\"q\":\"x\"}", "[1,2]"), msg.toolCalls!!.map { it.function.arguments })
        assertEquals(listOf("hel", "hello"), deltas)
        assertEquals(7, emits)
    }

    @Test
    fun `anthropic request merges system and adjacent tool results`() {
        server.enqueue(MockResponse().setBody("{\"content\":[{\"type\":\"text\",\"text\":\"ok\"},{\"type\":\"tool_use\",\"id\":\"u1\",\"name\":\"search\",\"input\":{\"q\":\"x\"}}]}"))
        val messages = listOf(
            ChatMsg("system", "system prompt"),
            ChatMsg("system", "another prompt"),
            ChatMsg("user", "look", contentParts = listOf(
                ContentPart("text", text = "look"),
                ContentPart("image_url", imageUrl = ContentImage("data:image/png;base64,AAAA")),
            )),
        ) + toolMessages()
        val req = AnthropicAdapter.buildChatRequest(cfg(protocol = "anthropic"), "claude", messages, toolDefs(), false)
        assertEquals("/v1/messages", req.url!!.encodedPath)
        assertEquals("test-key", req.header("x-api-key"))
        assertEquals("2023-06-01", req.header("anthropic-version"))
        val wire = json.parseToJsonElement(requestBody(req)).jsonObject
        assertEquals("system prompt\n\nanother prompt", wire["system"]!!.jsonPrimitive.content)
        assertEquals(16384, wire["max_tokens"]!!.jsonPrimitive.int)
        val bodyMessages = wire["messages"]!!.jsonArray
        val user = bodyMessages[0].jsonObject
        assertEquals("user", user["role"]!!.jsonPrimitive.content)
        val image = user["content"]!!.jsonArray[1].jsonObject["source"]!!.jsonObject
        assertEquals("image/png", image["media_type"]!!.jsonPrimitive.content)
        assertEquals("AAAA", image["data"]!!.jsonPrimitive.content)
        val uses = bodyMessages[1].jsonObject["content"]!!.jsonArray.map { it.jsonObject }
        assertEquals(listOf("tool_use", "tool_use"), uses.map { it["type"]!!.jsonPrimitive.content })
        assertEquals("two", uses[1]["input"]!!.jsonObject["q"]!!.jsonPrimitive.content)
        val tool = wire["tools"]!!.jsonArray.single().jsonObject
        assertEquals("object", tool["input_schema"]!!.jsonObject["type"]!!.jsonPrimitive.content)
        val mergedTool = bodyMessages.last().jsonObject
        assertEquals("user", mergedTool["role"]!!.jsonPrimitive.content)
        val results = mergedTool["content"]!!.jsonArray.map { it.jsonObject }
        assertEquals(listOf("tool_result", "tool_result"), results.map { it["type"]!!.jsonPrimitive.content })
        assertEquals(listOf("call-1", "call-2"), results.map { it["tool_use_id"]!!.jsonPrimitive.content })
        val reply = AnthropicAdapter.parseChatResponse(execute(req).use { it.body!!.string() })
        assertEquals("ok", reply.content)
        assertEquals("{\"q\":\"x\"}", reply.toolCalls!!.single().function.arguments)
        assertEquals("/v1/messages", AnthropicAdapter.buildChatRequest(cfg("/v1/messages", "anthropic"), "claude", emptyList(), null, false).url!!.encodedPath)
    }

    @Test
    fun `anthropic stream emits text thinking tool input and list models`() {
        server.enqueue(MockResponse().setBody(
            "event: content_block_start\ndata: {\"type\":\"content_block_start\",\"index\":0,\"content_block\":{\"type\":\"thinking\"}}\n\n" +
                "data: {\"type\":\"content_block_delta\",\"index\":0,\"delta\":{\"type\":\"thinking_delta\",\"thinking\":\"plan\"}}\n\n" +
                "data: {\"type\":\"content_block_start\",\"index\":1,\"content_block\":{\"type\":\"text\"}}\n\n" +
                "data: {\"type\":\"content_block_delta\",\"index\":1,\"delta\":{\"type\":\"text_delta\",\"text\":\"done\"}}\n\n" +
                "data: {\"type\":\"content_block_start\",\"index\":2,\"content_block\":{\"type\":\"tool_use\",\"id\":\"u1\",\"name\":\"search\",\"input\":{}}}\n\n" +
                "data: {\"type\":\"content_block_delta\",\"index\":2,\"delta\":{\"type\":\"input_json_delta\",\"partial_json\":\"{\\\"q\\\":\"}}\n\n" +
                "data: {\"type\":\"content_block_delta\",\"index\":2,\"delta\":{\"type\":\"input_json_delta\",\"partial_json\":\"\\\"x\\\"}\"}}\n\n" +
                "data: {\"type\":\"message_stop\"}\n\n",
        ))
        val req = AnthropicAdapter.buildChatRequest(cfg(protocol = "anthropic"), "claude", listOf(ChatMsg("user", "q")), toolDefs(), true)
        val deltas = mutableListOf<String>()
        val thinking = mutableListOf<String>()
        var emits = 0
        val msg = execute(req).use { response ->
            AnthropicAdapter.parseStream(response.body!!.source(), deltas::add, { thinking.add(it) }, { emits++ })
        }
        assertEquals("done", msg.content)
        assertEquals(listOf("done"), deltas)
        assertEquals(listOf("plan"), thinking)
        assertEquals("{\"q\":\"x\"}", msg.toolCalls!![0].function.arguments)
        assertTrue(emits >= 3)

        server.enqueue(MockResponse().setBody("{\"data\":[{\"id\":\"claude-3\"},{\"id\":\"claude-haiku\"}] }"))
        val listReq = AnthropicAdapter.buildListModelsRequest(cfg("/v1/messages", "anthropic"))
        assertEquals("/v1/models", listReq.url!!.encodedPath)
        assertEquals("test-key", listReq.header("x-api-key"))
        assertEquals("2023-06-01", listReq.header("anthropic-version"))
        assertEquals(listOf("claude-3", "claude-haiku"), AnthropicAdapter.parseListModelsResponse(execute(listReq).use { it.body!!.string() }))
    }

    @Test
    fun `gemini request maps multimodal history and function response id`() {
        server.enqueue(MockResponse().setBody("{\"candidates\":[{\"content\":{\"parts\":[{\"text\":\"ok\"}]}}]}"))
        val messages = listOf(
            ChatMsg("system", "system prompt"),
            ChatMsg("user", "picture", contentParts = listOf(
                ContentPart("text", text = "picture"),
                ContentPart("image_url", imageUrl = ContentImage("data:image/jpeg;base64,BBBB")),
            )),
            ChatMsg("assistant", "", toolCalls = listOf(ToolCall("call-9", "function", FunctionCall("search", "{\"q\":\"x\"}")))),
            ChatMsg("tool", "result", toolCallId = "call-9"),
        )
        val base = cfg("/v1beta/models/previous:generateContent?key=old&alt=sse", "gemini")
        val req = GeminiAdapter.buildChatRequest(base, "models/gemini-test", messages, toolDefs(), false)
        assertEquals("/v1beta/models/gemini-test:generateContent", req.url!!.encodedPath)
        assertEquals("test-key", req.header("x-goog-api-key"))
        assertNull(req.url!!.queryParameter("key"))
        assertNull(req.url!!.encodedQuery)
        val wire = json.parseToJsonElement(requestBody(req)).jsonObject
        assertEquals("system prompt", wire["systemInstruction"]!!.jsonObject["parts"]!!.jsonArray[0].jsonObject["text"]!!.jsonPrimitive.content)
        val parts = wire["contents"]!!.jsonArray.flatMap { it.jsonObject["parts"]!!.jsonArray }
        assertTrue(parts.any { it.jsonObject["inlineData"]?.jsonObject?.get("mimeType")?.jsonPrimitive?.content == "image/jpeg" })
        assertEquals("search", parts.first { it.jsonObject.containsKey("functionCall") }.jsonObject["functionCall"]!!.jsonObject["name"]!!.jsonPrimitive.content)
        val fr = parts.first { it.jsonObject.containsKey("functionResponse") }.jsonObject["functionResponse"]!!.jsonObject
        assertEquals("call-9", fr["id"]!!.jsonPrimitive.content)
        assertEquals("search", fr["name"]!!.jsonPrimitive.content)
        assertEquals("result", fr["response"]!!.jsonObject["result"]!!.jsonPrimitive.content)
        val generation = wire["generationConfig"]!!.jsonObject
        assertEquals(16384, generation["maxOutputTokens"]!!.jsonPrimitive.int)
        assertEquals("0.6", generation["temperature"]!!.jsonPrimitive.content)
        val declaration = wire["tools"]!!.jsonArray.single().jsonObject["functionDeclarations"]!!.jsonArray.single().jsonObject
        assertEquals("search", declaration["name"]!!.jsonPrimitive.content)
        assertEquals("ok", GeminiAdapter.parseChatResponse(execute(req).use { it.body!!.string() }).content)
        val recorded = received()
        assertEquals("/v1beta/models/gemini-test:generateContent", recorded.path)
        assertEquals("test-key", recorded.getHeader("x-goog-api-key"))
    }

    @Test
    fun `gemini stream and list models use header auth without query key`() {
        server.enqueue(MockResponse().setBody(
            "data: {\"candidates\":[{\"content\":{\"parts\":[{\"thought\":true,\"text\":\"think\"}]}}]}\n\n" +
                "data: {\"candidates\":[{\"content\":{\"parts\":[{\"text\":\"answer\"},{\"functionCall\":{\"name\":\"search\",\"args\":{\"q\":\"x\"}}}]},\"finishReason\":\"STOP\"}]}\n\n",
        ))
        val config = cfg("/v1", "gemini")
        val req = GeminiAdapter.buildChatRequest(config, "model-from-role", listOf(ChatMsg("user", "q")), toolDefs(), true)
        assertEquals("/v1/models/model-from-role:streamGenerateContent", req.url!!.encodedPath)
        assertEquals("alt=sse", req.url!!.encodedQuery)
        assertNull(req.url!!.queryParameter("key"))
        val deltas = mutableListOf<String>()
        val thinking = mutableListOf<String>()
        var emits = 0
        val msg = execute(req).use { response ->
            GeminiAdapter.parseStream(response.body!!.source(), deltas::add, { thinking.add(it) }, { emits++ })
        }
        assertEquals("answer", msg.content)
        assertEquals("think", thinking.last())
        assertEquals("search", msg.toolCalls!![0].function.name)
        assertEquals("{\"q\":\"x\"}", msg.toolCalls!![0].function.arguments)
        assertTrue(emits >= 3)

        server.enqueue(MockResponse().setBody("{\"models\":[{\"name\":\"models/gemini-a\"},{\"name\":\"models/gemini-b\"}]}"))
        val listReq = GeminiAdapter.buildListModelsRequest(config)
        assertEquals("/v1/models", listReq.url!!.encodedPath)
        assertEquals("test-key", listReq.header("x-goog-api-key"))
        assertNull(listReq.url!!.queryParameter("key"))
        assertEquals(listOf("gemini-a", "gemini-b"), GeminiAdapter.parseListModelsResponse(execute(listReq).use { it.body!!.string() }))
        assertEquals("/v1beta/models", GeminiAdapter.buildListModelsRequest(cfg("/", "gemini")).url.encodedPath)
    }

    @Test
    fun `malformed native responses stay safe`() {
        assertEquals("", AnthropicAdapter.parseChatResponse("{} ").content)
        assertEquals("", GeminiAdapter.parseChatResponse("{\"candidates\":[]}").content)
        assertEquals(emptyList<String>(), OpenAiAdapter.parseListModelsResponse("{\"data\":null}"))
        assertTrue(ModelAdapters.forConfig(cfg(protocol = "unknown")) === OpenAiAdapter)
        val openAi = OpenAiAdapter.parseChatResponse("""{"choices":[{"message":{"content":false,"tool_calls":[null,
            {"function":{"name":"missing"}}, {"function":{"name":"broken","arguments":"{\"q\":bad}"}},
            {"function":{"name":"null","arguments":null}}]}}]}""")
        assertEquals("", openAi.content)
        assertEquals(listOf("{}", "{}", "{}"), openAi.toolCalls!!.map { it.function.arguments })
        val gemini = GeminiAdapter.parseChatResponse("""{"candidates":[{"content":{"parts":[null,
            {"thought":true,"text":"plan"},{"text":"answer"},{"functionCall":{"id":"f1","name":"search"}}]}}]}""")
        assertEquals("answer", gemini.content)
        assertEquals(ToolCall("f1", "function", FunctionCall("search", "{}")), gemini.toolCalls!!.single())
    }

    @Test
    fun `openai and anthropic reject streams with no terminator`() {
        assertThrows(IOException::class.java) {
            OpenAiAdapter.parseStream(Buffer().writeUtf8("data: {}\n"), {}, null, {})
        }
        assertThrows(IOException::class.java) {
            AnthropicAdapter.parseStream(Buffer().writeUtf8("data: {}\n"), {}, null, {})
        }
        assertThrows(IOException::class.java) {
            GeminiAdapter.parseStream(
                Buffer().writeUtf8("data: {\"candidates\":[{\"content\":{\"parts\":[{\"text\":\"partial\"}]}}]}\n\n"),
                {},
                null,
                {},
            )
        }
    }

    @Test
    fun `anthropic rejects tool use truncated by max tokens`() {
        val truncatedStream = """
            data: {"type":"content_block_start","index":0,"content_block":{"type":"tool_use","id":"tu_1","name":"search","input":{}}}

            data: {"type":"message_delta","delta":{"stop_reason":"max_tokens"}}

            data: {"type":"message_stop"}

        """.trimIndent()
        assertThrows(IOException::class.java) {
            AnthropicAdapter.parseStream(Buffer().writeUtf8(truncatedStream), {}, null, {})
        }
        assertThrows(IOException::class.java) {
            AnthropicAdapter.parseChatResponse(
                """{"stop_reason":"max_tokens","content":[{"type":"tool_use","id":"tu_1","name":"search","input":{}}]}""",
            )
        }
    }
}
