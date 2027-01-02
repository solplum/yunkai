package com.zhuolin.yunkai.service.llm

// Zero-regex RFC 8259 JSON number slice scanner; returns end index or -1.
internal fun skipJsonNumber(s: String, start: Int, limit: Int): Int {
    if (start >= limit) return -1
    var i = start
    if (s[i] == '-') {
        i++
        if (i >= limit) return -1
    }
    if (s[i] == '0') {
        i++
    } else if (s[i] in '1'..'9') {
        i++
        while (i < limit && s[i] in '0'..'9') i++
    } else {
        return -1
    }
    if (i < limit && s[i] == '.') {
        i++
        if (i >= limit || s[i] !in '0'..'9') return -1
        while (i < limit && s[i] in '0'..'9') i++
    }
    if (i < limit && (s[i] == 'e' || s[i] == 'E')) {
        i++
        if (i < limit && (s[i] == '+' || s[i] == '-')) i++
        if (i >= limit || s[i] !in '0'..'9') return -1
        while (i < limit && s[i] in '0'..'9') i++
    }
    return i
}

internal fun isValidJsonNumber(s: String): Boolean = s.isNotEmpty() && skipJsonNumber(s, 0, s.length) == s.length

private fun skipWs(s: String, from: Int, limit: Int): Int {
    var i = from
    while (i < limit) {
        val c = s[i]
        if (c != ' ' && c != '\t' && c != '\r' && c != '\n') break
        i++
    }
    return i
}

private fun isHexDigit(c: Char): Boolean = c in '0'..'9' || c in 'a'..'f' || c in 'A'..'F'

private fun skipJsonStringStrict(s: String, quoteIdx: Int, limit: Int, allowEscapes: Boolean = true): Int {
    if (quoteIdx >= limit || s[quoteIdx] != '"') return -1
    var i = quoteIdx + 1
    while (i < limit) {
        val c = s[i]
        if (c == '"') return i + 1
        if (c == '\\') {
            if (!allowEscapes || i + 1 >= limit) return -1
            val esc = s[i + 1]
            if (esc == 'u') {
                if (i + 6 > limit || !isHexDigit(s[i + 2]) || !isHexDigit(s[i + 3]) ||
                    !isHexDigit(s[i + 4]) || !isHexDigit(s[i + 5])
                ) return -1
                i += 6
            } else if (esc == '"' || esc == '\\' || esc == '/' || esc == 'b' ||
                esc == 'f' || esc == 'n' || esc == 'r' || esc == 't'
            ) {
                i += 2
            } else {
                return -1
            }
            continue
        }
        if (c < ' ') return -1
        i++
    }
    return -1
}

private const val MAX_FAST_SKIP_DEPTH = 32

private fun skipJsonValueStrict(s: String, start: Int, limit: Int, depth: Int = 0): Int {
    if (start >= limit || depth > MAX_FAST_SKIP_DEPTH) return -1
    return when (s[start]) {
        '"' -> skipJsonStringStrict(s, start, limit)
        '{' -> scanObject(s, start, limit, depth + 1) { _, _, _ -> FIELD_SKIP }.let { if (it >= 0) it else -1 }
        '[' -> {
            var i = skipWs(s, start + 1, limit)
            if (i < limit && s[i] == ']') return i + 1
            while (i < limit) {
                val end = skipJsonValueStrict(s, i, limit, depth + 1)
                if (end < 0) return -1
                i = skipWs(s, end, limit)
                if (i >= limit) return -1
                if (s[i] == ']') return i + 1
                if (s[i] != ',') return -1
                i = skipWs(s, i + 1, limit)
            }
            -1
        }
        't' -> if (s.regionMatches(start, "true", 0, 4)) start + 4 else -1
        'f' -> if (s.regionMatches(start, "false", 0, 5)) start + 5 else -1
        'n' -> if (s.regionMatches(start, "null", 0, 4)) start + 4 else -1
        '-', in '0'..'9' -> skipJsonNumber(s, start, limit)
        else -> -1
    }
}

private fun skipRemainingArray(s: String, elemEnd: Int, limit: Int): Int {
    var i = skipWs(s, elemEnd, limit)
    while (i < limit) {
        if (s[i] == ']') return i + 1
        if (s[i] != ',') return -1
        val next = skipWs(s, i + 1, limit)
        val end = skipJsonValueStrict(s, next, limit, 1)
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

private fun matchCanonicalString(s: String, strQuote: Int, suffix: String): String? {
    val n = s.length
    val sEnd = skipJsonStringStrict(s, strQuote, n)
    if (sEnd < 0 || sEnd + suffix.length != n || !s.regionMatches(sEnd, suffix, 0, suffix.length)) return null
    return parseJsonStringValue(s, strQuote, sEnd)
}

private const val FIELD_SKIP = -1
private const val SCAN_ABORT = -2

// Single-pass JSON object walker. Aborts on any escaped key so callers fall back to adapterJson.
private inline fun scanObject(
    s: String,
    openBrace: Int,
    limit: Int,
    depth: Int = 0,
    onField: (keyStart: Int, keyEndQuote: Int, valStart: Int) -> Int,
): Int {
    if (openBrace < 0 || openBrace >= limit || depth > MAX_FAST_SKIP_DEPTH || s[openBrace] != '{') return SCAN_ABORT
    var i = skipWs(s, openBrace + 1, limit)
    if (i < limit && s[i] == '}') return i + 1
    while (i < limit) {
        if (s[i] != '"') return SCAN_ABORT
        val ks = i + 1
        val keyAfter = skipJsonStringStrict(s, i, limit, allowEscapes = false)
        if (keyAfter < 0) return SCAN_ABORT
        i = skipWs(s, keyAfter, limit)
        if (i >= limit || s[i] != ':') return SCAN_ABORT
        val vs = skipWs(s, i + 1, limit)
        if (vs >= limit) return SCAN_ABORT
        val consumed = onField(ks, keyAfter - 1, vs)
        val valEnd = when {
            consumed == SCAN_ABORT -> return SCAN_ABORT
            consumed == FIELD_SKIP -> skipJsonValueStrict(s, vs, limit, depth)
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

private const val OPENAI_FAST_PREFIX = """{"choices":[{"delta":{"content":""""
private const val OPENAI_FAST_SUFFIX = "}}]}"
private const val ANTHROPIC_FAST_PREFIX = """{"type":"content_block_delta","index":"""
private const val ANTHROPIC_FAST_MID = ""","delta":{"type":"text_delta","text":""""
private const val ANTHROPIC_FAST_SUFFIX = "}}"
private const val GEMINI_FAST_PREFIX = """{"candidates":[{"content":{"parts":[{"text":""""
private const val GEMINI_FAST_SUFFIX = "}]}}]}"

internal fun extractOpenAiFastContent(payload: String): String? {
    if (payload.startsWith(OPENAI_FAST_PREFIX)) {
        matchCanonicalString(payload, OPENAI_FAST_PREFIX.length - 1, OPENAI_FAST_SUFFIX)?.let { return it }
    }
    val n = payload.length
    val rootOpen = skipWs(payload, 0, n)
    var content: String? = null
    val rootEnd = scanObject(payload, rootOpen, n) { ks, ke, vs ->
        if (keyEquals(payload, ks, ke, "error")) return@scanObject SCAN_ABORT
        if (!keyEquals(payload, ks, ke, "choices")) return@scanObject FIELD_SKIP
        content = null
        if (payload[vs] != '[') return@scanObject SCAN_ABORT
        val c0 = skipWs(payload, vs + 1, n)
        if (c0 >= n || payload[c0] != '{') return@scanObject SCAN_ABORT
        val c0End = scanObject(payload, c0, n, 1) { cks, cke, cvs ->
            if (keyEquals(payload, cks, cke, "error")) return@scanObject SCAN_ABORT
            if (!keyEquals(payload, cks, cke, "delta")) return@scanObject FIELD_SKIP
            content = null
            if (payload[cvs] != '{') return@scanObject SCAN_ABORT
            scanObject(payload, cvs, n, 2) { dks, dke, dvs ->
                when {
                    keyEquals(payload, dks, dke, "tool_calls") ||
                        keyEquals(payload, dks, dke, "reasoning") ||
                        keyEquals(payload, dks, dke, "reasoning_content") ||
                        keyEquals(payload, dks, dke, "error") -> SCAN_ABORT
                    keyEquals(payload, dks, dke, "content") -> {
                        val sEnd = skipJsonStringStrict(payload, dvs, n)
                        if (sEnd < 0) return@scanObject SCAN_ABORT
                        val text = parseJsonStringValue(payload, dvs, sEnd) ?: return@scanObject SCAN_ABORT
                        content = text
                        sEnd
                    }
                    else -> FIELD_SKIP
                }
            }
        }
        if (c0End < 0) return@scanObject SCAN_ABORT
        val arrEnd = skipRemainingArray(payload, c0End, n)
        if (arrEnd < 0) SCAN_ABORT else arrEnd
    }
    return if (rootEnd >= 0 && skipWs(payload, rootEnd, n) == n) content else null
}

internal fun extractAnthropicFastText(payload: String): String? {
    if (payload.startsWith(ANTHROPIC_FAST_PREFIX)) {
        var i = ANTHROPIC_FAST_PREFIX.length
        if (i < payload.length && payload[i] == '0') {
            i++
        } else if (i < payload.length && payload[i] in '1'..'9') {
            i++
            while (i < payload.length && payload[i] in '0'..'9') i++
        }
        if (i > ANTHROPIC_FAST_PREFIX.length &&
            payload.regionMatches(i, ANTHROPIC_FAST_MID, 0, ANTHROPIC_FAST_MID.length)
        ) {
            matchCanonicalString(payload, i + ANTHROPIC_FAST_MID.length - 1, ANTHROPIC_FAST_SUFFIX)?.let { return it }
        }
    }
    val n = payload.length
    val rootOpen = skipWs(payload, 0, n)
    var evTypeOk = false
    var deltaTypeOk = false
    var text: String? = null
    val rootEnd = scanObject(payload, rootOpen, n) { ks, ke, vs ->
        when {
            keyEquals(payload, ks, ke, "error") -> SCAN_ABORT
            keyEquals(payload, ks, ke, "type") -> {
                val sEnd = skipJsonStringStrict(payload, vs, n)
                if (sEnd < 0) return@scanObject SCAN_ABORT
                evTypeOk = parseJsonStringValue(payload, vs, sEnd) == "content_block_delta"
                sEnd
            }
            keyEquals(payload, ks, ke, "delta") -> {
                deltaTypeOk = false
                text = null
                if (payload[vs] != '{') return@scanObject SCAN_ABORT
                scanObject(payload, vs, n, 1) { dks, dke, dvs ->
                    when {
                        keyEquals(payload, dks, dke, "type") -> {
                            val sEnd = skipJsonStringStrict(payload, dvs, n)
                            if (sEnd < 0) return@scanObject SCAN_ABORT
                            deltaTypeOk = parseJsonStringValue(payload, dvs, sEnd) == "text_delta"
                            sEnd
                        }
                        keyEquals(payload, dks, dke, "text") -> {
                            val sEnd = skipJsonStringStrict(payload, dvs, n)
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
    if (payload.startsWith(GEMINI_FAST_PREFIX)) {
        matchCanonicalString(payload, GEMINI_FAST_PREFIX.length - 1, GEMINI_FAST_SUFFIX)?.let { return it }
    }
    val n = payload.length
    val rootOpen = skipWs(payload, 0, n)
    var text: String? = null
    val rootEnd = scanObject(payload, rootOpen, n) { ks, ke, vs ->
        if (keyEquals(payload, ks, ke, "error")) return@scanObject SCAN_ABORT
        if (!keyEquals(payload, ks, ke, "candidates")) return@scanObject FIELD_SKIP
        text = null
        if (payload[vs] != '[') return@scanObject SCAN_ABORT
        val c0 = skipWs(payload, vs + 1, n)
        if (c0 >= n || payload[c0] != '{') return@scanObject SCAN_ABORT
        val c0End = scanObject(payload, c0, n, 1) { cks, cke, cvs ->
            if (keyEquals(payload, cks, cke, "finishReason") || keyEquals(payload, cks, cke, "error")) return@scanObject SCAN_ABORT
            if (!keyEquals(payload, cks, cke, "content")) return@scanObject FIELD_SKIP
            text = null
            if (payload[cvs] != '{') return@scanObject SCAN_ABORT
            scanObject(payload, cvs, n, 2) { mks, mke, mvs ->
                if (!keyEquals(payload, mks, mke, "parts")) return@scanObject FIELD_SKIP
                text = null
                if (payload[mvs] != '[') return@scanObject SCAN_ABORT
                val p0 = skipWs(payload, mvs + 1, n)
                if (p0 >= n || payload[p0] != '{') return@scanObject SCAN_ABORT
                val p0End = scanObject(payload, p0, n, 3) { pks, pke, pvs ->
                    when {
                        keyEquals(payload, pks, pke, "functionCall") ||
                            keyEquals(payload, pks, pke, "thought") ||
                            keyEquals(payload, pks, pke, "inlineData") ||
                            keyEquals(payload, pks, pke, "thoughtSignature") -> SCAN_ABORT
                        keyEquals(payload, pks, pke, "text") -> {
                            val sEnd = skipJsonStringStrict(payload, pvs, n)
                            if (sEnd < 0) return@scanObject SCAN_ABORT
                            val parsed = parseJsonStringValue(payload, pvs, sEnd) ?: return@scanObject SCAN_ABORT
                            text = parsed
                            sEnd
                        }
                        else -> FIELD_SKIP
                    }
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
