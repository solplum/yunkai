package com.zhuolin.yunkai.perf

import com.zhuolin.yunkai.memory.PrivacyGate
import com.zhuolin.yunkai.service.HtmlExtractor
import com.zhuolin.yunkai.service.HtmlGuard
import com.zhuolin.yunkai.service.SearchClient
import com.zhuolin.yunkai.service.llm.AnthropicAdapter
import com.zhuolin.yunkai.service.llm.GeminiAdapter
import com.zhuolin.yunkai.service.llm.OpenAiAdapter
import okio.Buffer
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Test

class CoreRegressionTest {

    @Test
    fun privacyGate_secretMatchesGreedyDelimiterLikeSpecRegex() {
        val secretRe = Regex(
            "(密码|口令|passwd|password|pwd|api[\\s_-]?key|secret|密钥)[^\\n]{0,20}[:：=为是]\\s*\\S+",
            RegexOption.IGNORE_CASE,
        )
        val cases = listOf(
            "password: hint: s3cr3t123",
            "密码: 提示: abcd9999",
            "password:a密码:b",
            "password: real:   ",
            "api_key: foo=bar:baz",
            "pwd: x\nnext line: ok",
            "secret: one: two: three: four: five",
            "token: harmless value",
        )
        for (input in cases) {
            val expected = secretRe.replace(input, "[redacted-secret]")
            val actual = PrivacyGate.redact(input, PrivacyGate.Gear.STRICT)
            assertEquals("mismatch for input=$input", expected, actual)
            assertEquals("detect mismatch for input=$input", secretRe.containsMatchIn(input), PrivacyGate.Category.SECRET in PrivacyGate.detect(input))
        }
    }

    @Test
    fun htmlGuard_stripsVerticalTabAndFormFeedEventHandlersAndInjectsViewportAfterScriptStrip() {
        val vtab = "<!doctype html><html><body><img\u000Bonerror=alert(1) src=x></body></html>"
        val resVtab = HtmlGuard.sanitize(vtab)
        assertNotNull(resVtab)
        assertFalse("vtab onerror leaked: $resVtab", resVtab!!.contains("onerror", ignoreCase = true))

        val ff = "<!doctype html><html><body><img onerror\u000C=alert(1) src=x></body></html>"
        val resFf = HtmlGuard.sanitize(ff)
        assertNotNull(resFf)
        assertFalse("formfeed onerror leaked: $resFf", resFf!!.contains("onerror", ignoreCase = true))

        val fakeViewport = "<script>const x = 'name=\"viewport\"';</script><html><body>hi</body></html>"
        val resVp = HtmlGuard.sanitize(fakeViewport)
        assertNotNull(resVp)
        assertTrue("viewport missing after script strip: $resVp", resVp!!.contains("name=\"viewport\"", ignoreCase = true))

        val fakeHead = "<script>const h = '<head>';</script><html><body>hi</body></html>"
        val resHead = HtmlGuard.sanitize(fakeHead)
        assertNotNull(resHead)
        assertTrue("viewport missing when <head> was only inside <script>: $resHead", resHead!!.contains("name=\"viewport\"", ignoreCase = true))
    }

    @Test
    fun htmlExtractor_handlesClosingTagPrefixAndSelfClosingScriptStyle() {
        assertEquals("Hello", HtmlExtractor.stripTags("<style>a{color:red}</stylefake>b{color:blue}</style><p>Hello</p>"))
        assertEquals("World", HtmlExtractor.stripTags("<script>var x=1;</scripting>var y=2;</script><p>World</p>"))
        assertEquals("IMPORTANT", HtmlExtractor.stripTags("<script src=\"a.js\"/><p>IMPORTANT</p><script>x()</script>"))
        assertEquals("VISIBLE", HtmlExtractor.stripTags("<style/><p>VISIBLE</p><style>hide</style>"))
        assertEquals("ok", HtmlExtractor.stripTags("<style>a{}</style   ><p>ok</p>"))
    }

    @Test
    fun searchClient_handlesHugeNumericEntityWithoutWrappingOverflow() {
        val decoded = SearchClient.decodeEntities("a &#99999999999999999; b &#65;")
        assertTrue("expected trailing A: $decoded", decoded.endsWith("A"))
        assertTrue("expected literal huge entity preserved: $decoded", decoded.contains("&#99999999999999999;"))
    }

    @Test
    fun openAiAdapter_doesNotInjectContentOutsideDeltaOrFromSecondChoice() {
        val payload1 = "data: {\"choices\":[{\"delta\":{\"role\":\"assistant\"}}],\"extra\":{\"content\":\"FAKE\"}}\n\ndata: [DONE]\n\n"
        val msg1 = OpenAiAdapter.parseStream(Buffer().writeUtf8(payload1), {}, null, {})
        assertEquals("", msg1.content)

        val payload2 = "data: {\"choices\":[{\"delta\":{}},{\"delta\":{\"content\":\"WRONG_CHOICE\"}}]}\n\ndata: [DONE]\n\n"
        val msg2 = OpenAiAdapter.parseStream(Buffer().writeUtf8(payload2), {}, null, {})
        assertEquals("", msg2.content)

        val payload3 = "data: {\"extra\":{\"delta\":{\"content\":\"SPOOFED\"}},\"choices\":[{\"delta\":{}}]}\n\ndata: [DONE]\n\n"
        val msg3 = OpenAiAdapter.parseStream(Buffer().writeUtf8(payload3), {}, null, {})
        assertEquals("", msg3.content)

        val payload4 = "data: {\"choices\":[],\"delta\":{\"content\":\"NO_CHOICE\"}}\n\ndata: [DONE]\n\n"
        val msg4 = OpenAiAdapter.parseStream(Buffer().writeUtf8(payload4), {}, null, {})
        assertEquals("", msg4.content)
    }

    @Test
    fun anthropicAdapter_doesNotLeakTextOutsideDeltaObject() {
        val sse = "data: {\"type\":\"content_block_delta\",\"delta\":{\"type\":\"text_delta\"},\"other\":{\"text\":\"LEAK\"}}\n\n" +
            "data: {\"type\":\"message_stop\"}\n\n"
        val msg = AnthropicAdapter.parseStream(Buffer().writeUtf8(sse), {}, null, {})
        assertEquals("", msg.content)

        val spoof = "data: {\"type\":\"other\",\"extra\":{\"type\":\"content_block_delta\",\"delta\":{\"type\":\"text_delta\",\"text\":\"SPOOF\"}}}\n\n" +
            "data: {\"type\":\"message_stop\"}\n\n"
        val msgSpoof = AnthropicAdapter.parseStream(Buffer().writeUtf8(spoof), {}, null, {})
        assertEquals("", msgSpoof.content)
    }

    @Test
    fun geminiAdapter_doesNotDropSecondTextPartOrThoughtSignature() {
        val sse = "data: {\"candidates\":[{\"content\":{\"parts\":[{\"text\":\"Hello\"},{\"text\":\" world\"}]}}]}\n\n" +
            "data: {\"candidates\":[{\"content\":{\"parts\":[{\"text\":\"!\"}]},\"finishReason\":\"STOP\"}]}\n\n"
        val msg = GeminiAdapter.parseStream(Buffer().writeUtf8(sse), {}, null, {})
        assertEquals("Hello world!", msg.content)

        val spoof = "data: {\"extra\":{\"parts\":[{\"text\":\"SPOOF\"}]},\"candidates\":[{\"content\":{\"parts\":[]},\"finishReason\":\"STOP\"}]}\n\n"
        val msgSpoof = GeminiAdapter.parseStream(Buffer().writeUtf8(spoof), {}, null, {})
        assertEquals("", msgSpoof.content)
    }

    @Test
    fun llmFastPaths_hitCanonicalSingleTextDeltas() {
        assertEquals(
            "abcd",
            com.zhuolin.yunkai.service.llm.extractOpenAiFastContent("""{"choices":[{"delta":{"content":"abcd"}}]}"""),
        )
        assertEquals(
            "abcd",
            com.zhuolin.yunkai.service.llm.extractAnthropicFastText("""{"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"abcd"}}"""),
        )
        assertEquals(
            "abcd",
            com.zhuolin.yunkai.service.llm.extractGeminiFastText("""{"candidates":[{"content":{"parts":[{"text":"abcd"}]}}]}"""),
        )
        assertEquals(
            null,
            com.zhuolin.yunkai.service.llm.extractGeminiFastText("""{"candidates":[{"content":{"parts":[{"text":"Hello"},{"text":" world"}]}}]}"""),
        )
        assertEquals(
            "",
            com.zhuolin.yunkai.service.llm.extractOpenAiFastContent("""{"choices":[{"delta":{"content":""}}]}"""),
        )
    }
}
