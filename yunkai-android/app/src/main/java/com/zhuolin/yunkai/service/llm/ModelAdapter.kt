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

private fun skipWs(s: String, from: Int, limit: Int): Int {
    var i = from
    while (i < limit) {
        val c = s[i]
        if (c != ' ' && c != '\t' && c != '\r' && c != '\n') break
        i++
    }
    return i
}

private fun skipJsonString(s: String, quoteIdx: Int, limit: Int): Int {
    if (quoteIdx >= limit || s[quoteIdx] != '"') return -1
    var i = quoteIdx + 1
    while (i < limit) {
        val c = s[i]
        if (c == '"') return i + 1
        if (c == '\\') {
            if (i + 1 >= limit) return -1
            i += 2
            continue
        }
        if (c < ' ') return -1
        i++
    }
    return -1
}

private fun skipJsonContainer(s: String, start: Int, limit: Int, openCh: Char, closeCh: Char): Int {
    var depth = 0
    var i = start
    while (i < limit) {
        val c = s[i]
        if (c == '"') {
            i = skipJsonString(s, i, limit)
            if (i < 0) return -1
            continue
        }
        if (c == openCh) depth++
        else if (c == closeCh) {
            depth--
            if (depth == 0) return i + 1
        }
        i++
    }
    return -1
}

private fun skipJsonValue(s: String, start: Int, limit: Int): Int {
    if (start >= limit) return -1
    return when (s[start]) {
        '"' -> skipJsonString(s, start, limit)
        '{' -> skipJsonContainer(s, start, limit, '{', '}')
        '[' -> skipJsonContainer(s, start, limit, '[', ']')
        else -> {
            var i = start
            while (i < limit) {
                val c = s[i]
                if (c == ',' || c == '}' || c == ']' || c == ' ' || c == '\t' || c == '\r' || c == '\n') break
                i++
            }
            if (i > start) i else -1
        }
    }
}

private fun skipRemainingArray(s: String, elemEnd: Int, limit: Int): Int {
    var i = skipWs(s, elemEnd, limit)
    while (i < limit) {
        if (s[i] == ']') return i + 1
        if (s[i] != ',') return -1
        val next = skipWs(s, i + 1, limit)
        val end = skipJsonValue(s, next, limit)
        if (end < 0) return -1
        i = skipWs(s, end, limit)
    }
    return -1
}

private fun keyEquals(s: String, keyStart: Int, keyEndQuote: Int, lit: String): Boolean =
    (keyEndQuote - keyStart) == lit.length && s.regionMatches(keyStart, lit, 0, lit.length)

private fun parseJsonStringValue(s: String, startQuote: Int, endQuoteExclusive: Int): String? {
    val start = startQuote + 1
    val end = endQuoteExclusive - 1
    if (end < start) return null
    var i = start
    while (i < end) {
        if (s[i] == '\\') return unescapeJsonSlice(s, start, end)
        i++
    }
    return s.substring(start, end)
}

private const val FIELD_SKIP = -1
private const val SCAN_ABORT = -2

// Single-pass JSON object walker. onField returns >= 0 (after value), FIELD_SKIP (-1), or SCAN_ABORT (-2).
// Returns index immediately after '}' on success, or SCAN_ABORT (-2) on malformed/abort.
private inline fun scanObject(
    s: String,
    openBrace: Int,
    limit: Int,
    onField: (keyStart: Int, keyEndQuote: Int, valStart: Int) -> Int,
): Int {
    if (openBrace < 0 || openBrace >= limit || s[openBrace] != '{') return SCAN_ABORT
    var i = skipWs(s, openBrace + 1, limit)
    if (i < limit && s[i] == '}') return i + 1
    while (i < limit) {
        if (s[i] != '"') return SCAN_ABORT
        val ks = i + 1
        val keyAfter = skipJsonString(s, i, limit)
        if (keyAfter < 0) return SCAN_ABORT
        i = skipWs(s, keyAfter, limit)
        if (i >= limit || s[i] != ':') return SCAN_ABORT
        val vs = skipWs(s, i + 1, limit)
        if (vs >= limit) return SCAN_ABORT
        val consumed = onField(ks, keyAfter - 1, vs)
        val valEnd = when {
            consumed == SCAN_ABORT -> return SCAN_ABORT
            consumed == FIELD_SKIP -> skipJsonValue(s, vs, limit)
            else -> consumed
        }
        if (valEnd < 0) return SCAN_ABORT
        i = skipWs(s, valEnd, limit)
        if (i >= limit) return SCAN_ABORT
        if (s[i] == '}') return i + 1
        if (s[i] != ',') return SCAN_ABORT
        i = skipWs(s, i + 1, limit)
    }
    return SCAN_ABORT
}

internal fun extractOpenAiFastContent(payload: String): String? {
    val n = payload.length
    val rootOpen = skipWs(payload, 0, n)
    var content: String? = null
    val rootEnd = scanObject(payload, rootOpen, n) { ks, ke, vs ->
        if (!keyEquals(payload, ks, ke, "choices")) return@scanObject FIELD_SKIP
        content = null
        if (payload[vs] != '[') return@scanObject SCAN_ABORT
        val c0 = skipWs(payload, vs + 1, n)
        if (c0 >= n || payload[c0] != '{') return@scanObject SCAN_ABORT
        val c0End = scanObject(payload, c0, n) { cks, cke, cvs ->
            if (!keyEquals(payload, cks, cke, "delta")) return@scanObject FIELD_SKIP
            content = null
            if (payload[cvs] != '{') return@scanObject SCAN_ABORT
            scanObject(payload, cvs, n) { dks, dke, dvs ->
                if (!keyEquals(payload, dks, dke, "content")) return@scanObject FIELD_SKIP
                val sEnd = skipJsonString(payload, dvs, n)
                if (sEnd < 0) return@scanObject SCAN_ABORT
                val text = parseJsonStringValue(payload, dvs, sEnd) ?: return@scanObject SCAN_ABORT
                content = text
                sEnd
            }
        }
        if (c0End < 0) return@scanObject SCAN_ABORT
        val arrEnd = skipRemainingArray(payload, c0End, n)
        if (arrEnd < 0) SCAN_ABORT else arrEnd
    }
    return if (rootEnd >= 0 && skipWs(payload, rootEnd, n) == n) content else null
}

internal fun extractAnthropicFastText(payload: String): String? {
    val n = payload.length
    val rootOpen = skipWs(payload, 0, n)
    var evTypeOk = false
    var deltaTypeOk = false
    var text: String? = null
    val rootEnd = scanObject(payload, rootOpen, n) { ks, ke, vs ->
        when {
            keyEquals(payload, ks, ke, "type") -> {
                val sEnd = skipJsonString(payload, vs, n)
                if (sEnd < 0) return@scanObject SCAN_ABORT
                evTypeOk = parseJsonStringValue(payload, vs, sEnd) == "content_block_delta"
                sEnd
            }
            keyEquals(payload, ks, ke, "delta") -> {
                deltaTypeOk = false
                text = null
                if (payload[vs] != '{') return@scanObject SCAN_ABORT
                scanObject(payload, vs, n) { dks, dke, dvs ->
                    when {
                        keyEquals(payload, dks, dke, "type") -> {
                            val sEnd = skipJsonString(payload, dvs, n)
                            if (sEnd < 0) return@scanObject SCAN_ABORT
                            deltaTypeOk = parseJsonStringValue(payload, dvs, sEnd) == "text_delta"
                            sEnd
                        }
                        keyEquals(payload, dks, dke, "text") -> {
                            val sEnd = skipJsonString(payload, dvs, n)
                            if (sEnd < 0) return@scanObject SCAN_ABORT
                            val parsed = parseJsonStringValue(payload, dvs, sEnd) ?: return@scanObject SCAN_ABORT
                            text = parsed
                            sEnd
                        }
                        else -> FIELD_SKIP
                    }
                }
            }
            else -> FIELD_SKIP
        }
    }
    return if (rootEnd >= 0 && skipWs(payload, rootEnd, n) == n && evTypeOk && deltaTypeOk) text else null
}

internal fun extractGeminiFastText(payload: String): String? {
    val n = payload.length
    val rootOpen = skipWs(payload, 0, n)
    var text: String? = null
    val rootEnd = scanObject(payload, rootOpen, n) { ks, ke, vs ->
        if (!keyEquals(payload, ks, ke, "candidates")) return@scanObject FIELD_SKIP
        text = null
        if (payload[vs] != '[') return@scanObject SCAN_ABORT
        val c0 = skipWs(payload, vs + 1, n)
        if (c0 >= n || payload[c0] != '{') return@scanObject SCAN_ABORT
        val c0End = scanObject(payload, c0, n) { cks, cke, cvs ->
            if (!keyEquals(payload, cks, cke, "content")) return@scanObject FIELD_SKIP
            text = null
            if (payload[cvs] != '{') return@scanObject SCAN_ABORT
            scanObject(payload, cvs, n) { mks, mke, mvs ->
                if (!keyEquals(payload, mks, mke, "parts")) return@scanObject FIELD_SKIP
                text = null
                if (payload[mvs] != '[') return@scanObject SCAN_ABORT
                val p0 = skipWs(payload, mvs + 1, n)
                if (p0 >= n || payload[p0] != '{') return@scanObject SCAN_ABORT
                val p0End = scanObject(payload, p0, n) { pks, pke, pvs ->
                    if (!keyEquals(payload, pks, pke, "text")) return@scanObject FIELD_SKIP
                    val sEnd = skipJsonString(payload, pvs, n)
                    if (sEnd < 0) return@scanObject SCAN_ABORT
                    val parsed = parseJsonStringValue(payload, pvs, sEnd) ?: return@scanObject SCAN_ABORT
                    text = parsed
                    sEnd
                }
                if (p0End < 0) return@scanObject SCAN_ABORT
                val arrEnd = skipWs(payload, p0End, n)
                if (arrEnd >= n || payload[arrEnd] != ']') return@scanObject SCAN_ABORT
                arrEnd + 1
            }
        }
        if (c0End < 0) return@scanObject SCAN_ABORT
        val arrEnd = skipRemainingArray(payload, c0End, n)
        if (arrEnd < 0) SCAN_ABORT else arrEnd
    }
    return if (rootEnd >= 0 && skipWs(payload, rootEnd, n) == n) text else null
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
