package com.zhuolin.yunkai.service

// 渲染形态判定：一条回答该渲染成画布卡还是文本气泡的唯一入口。
// 前缀 <!DOCTYPE（大小写不敏感）或 <html → 'html'，否则 'text'；
object ReplyKind {
    const val HTML: String = "html"
    const val TEXT: String = "text"

    fun detect(content: String): String {
        val start = skipWsStart(content)
        val len = content.length - start
        if (len >= 9 && content.regionMatches(start, "<!doctype", 0, 9, ignoreCase = true)) return HTML
        if (len >= 5 && content.regionMatches(start, "<html", 0, 5, ignoreCase = true)) return HTML
        return TEXT
    }

    private fun skipWsStart(s: String): Int {
        var i = 0
        while (i < s.length && s[i].isWhitespace()) i++
        return i
    }
}

// HTML 兜底：剥 markdown 围栏、校验、补 viewport、长度限制。
// 预编译全部安全正则 + 大小写不敏感子串门控，避免对干净 HTML 做 15 遍全量扫描与拷贝。
object HtmlGuard {
    private const val MAX_HTML_LEN = 300_000
    private const val VIEWPORT_META = "<meta name=\"viewport\" content=\"width=device-width, initial-scale=1.0\">"

    private val FENCE_HEAD_RE = Regex("^```[a-zA-Z]*\\s*")
    private val FENCE_TAIL_RE = Regex("```\\s*$")
    private val SCRIPT_BLOCK_RE = Regex("<script[\\s\\S]*?</script\\s*>", RegexOption.IGNORE_CASE)
    private val SCRIPT_TAG_RE = Regex("<script[^>]*/?>", RegexOption.IGNORE_CASE)
    private val ON_DQ_RE = Regex("\\son[a-zA-Z]+\\s*=\\s*\"[^\"]*\"", RegexOption.IGNORE_CASE)
    private val ON_SQ_RE = Regex("\\son[a-zA-Z]+\\s*=\\s*'[^']*'", RegexOption.IGNORE_CASE)
    private val ON_BARE_RE = Regex("\\son[a-zA-Z]+\\s*=\\s*[^\\s>]+", RegexOption.IGNORE_CASE)
    private val PSEUDO_PROTO_RE = Regex(
        "(\\s(?:href|src|action|xlink:href)\\s*=\\s*)(?:\"[^\"]*(?:javascript|vbscript)[^\"]*\"|'[^']*(?:javascript|vbscript)[^']*'|(?:javascript|vbscript):[^\\s>]+)",
        RegexOption.IGNORE_CASE,
    )
    private val IFRAME_BLOCK_RE = Regex("<iframe[\\s\\S]*?</iframe\\s*>", RegexOption.IGNORE_CASE)
    private val IFRAME_TAG_RE = Regex("<iframe[^>]*/?>", RegexOption.IGNORE_CASE)
    private val META_REFRESH_RE = Regex("<meta[^>]*http-equiv\\s*=\\s*[\"']?refresh[\"']?[^>]*/?>", RegexOption.IGNORE_CASE)
    private val OBJECT_BLOCK_RE = Regex("<object[\\s\\S]*?</object\\s*>", RegexOption.IGNORE_CASE)
    private val OBJECT_TAG_RE = Regex("<object[^>]*/?>", RegexOption.IGNORE_CASE)
    private val EMBED_TAG_RE = Regex("<embed[^>]*/?>", RegexOption.IGNORE_CASE)
    private val BASE_TAG_RE = Regex("<base\\s[^>]*/?>", RegexOption.IGNORE_CASE)
    private val HEAD_OPEN_RE = Regex("<head([^>]*)>", RegexOption.IGNORE_CASE)
    private val HTML_OPEN_RE = Regex("<html([^>]*)>", RegexOption.IGNORE_CASE)

    private const val F_SCRIPT = 1
    private const val F_ON = 2
    private const val F_PSEUDO = 4
    private const val F_IFRAME = 8
    private const val F_META_REFRESH = 16
    private const val F_OBJECT = 32
    private const val F_EMBED = 64
    private const val F_BASE = 128
    private const val F_HEAD = 256
    private const val F_VIEWPORT = 512
    private const val F_HTML = 1024

    private fun lowerAscii(c: Char): Char = if (c in 'A'..'Z') (c.code + 32).toChar() else c

    private fun asciiMatchAt(s: String, pos: Int, lowerLit: String): Boolean {
        val len = lowerLit.length
        if (pos + len > s.length) return false
        for (k in 0 until len) {
            if (lowerAscii(s[pos + k]) != lowerLit[k]) return false
        }
        return true
    }

    // Single linear ASCII scan computing all gate flags in one pass (avoids 9x Unicode ignoreCase scans).
    private fun scanFlags(t: String): Int {
        val n = t.length
        var flags = 0
        var hasMeta = false
        var hasRefresh = false
        var i = 0
        while (i < n) {
            val c = t[i]
            if (c == '<' && i + 4 < n) {
                val c1 = lowerAscii(t[i + 1])
                when (c1) {
                    's' -> if (asciiMatchAt(t, i + 1, "script")) flags = flags or F_SCRIPT
                    'i' -> if (asciiMatchAt(t, i + 1, "iframe")) flags = flags or F_IFRAME
                    'm' -> if (asciiMatchAt(t, i + 1, "meta")) hasMeta = true
                    'o' -> if (asciiMatchAt(t, i + 1, "object")) flags = flags or F_OBJECT
                    'e' -> if (asciiMatchAt(t, i + 1, "embed")) flags = flags or F_EMBED
                    'b' -> if (asciiMatchAt(t, i + 1, "base")) flags = flags or F_BASE
                    'h' -> {
                        if (asciiMatchAt(t, i + 1, "head")) flags = flags or F_HEAD
                        else if (asciiMatchAt(t, i + 1, "html")) flags = flags or F_HTML
                    }
                }
            } else if ((c == ' ' || c in '\t'..'\r') && i + 3 < n) {
                val c1 = lowerAscii(t[i + 1])
                val c2 = lowerAscii(t[i + 2])
                if ((flags and F_ON) == 0 && c1 == 'o' && c2 == 'n') {
                    val c3 = t[i + 3]
                    if (c3 in 'a'..'z' || c3 in 'A'..'Z') {
                        var j = i + 4
                        while (j < n && (t[j] in 'a'..'z' || t[j] in 'A'..'Z')) j++
                        while (j < n && (t[j] == ' ' || t[j] in '\t'..'\r')) j++
                        if (j < n && t[j] == '=') flags = flags or F_ON
                    }
                }
            } else {
                val lc = lowerAscii(c)
                if (lc == 'j' && (flags and F_PSEUDO) == 0 && asciiMatchAt(t, i, "javascript")) {
                    flags = flags or F_PSEUDO
                } else if (lc == 'v' && (flags and F_PSEUDO) == 0 && asciiMatchAt(t, i, "vbscript")) {
                    flags = flags or F_PSEUDO
                } else if (lc == 'r' && !hasRefresh && asciiMatchAt(t, i, "refresh")) {
                    hasRefresh = true
                } else if (lc == 'n' && (flags and F_VIEWPORT) == 0 && asciiMatchAt(t, i, "name=\"viewport\"")) {
                    flags = flags or F_VIEWPORT
                }
            }
            i++
        }
        if (hasMeta && hasRefresh) flags = flags or F_META_REFRESH
        return flags
    }

    fun sanitize(raw: String): String? {
        var t = raw.trim()
        if (t.startsWith("```")) {
            t = FENCE_TAIL_RE.replace(FENCE_HEAD_RE.replace(t, ""), "").trim()
        }
        val startsDoctype = t.length >= 14 && asciiMatchAt(t, 0, "<!doctype html")
        var flags = scanFlags(t)
        if (!startsDoctype && (flags and F_HTML) == 0) return null

        if ((flags and F_SCRIPT) != 0) {
            t = SCRIPT_BLOCK_RE.replace(t, "")
            t = SCRIPT_TAG_RE.replace(t, "")
        }
        if ((flags and F_ON) != 0) {
            t = ON_DQ_RE.replace(t, "")
            t = ON_SQ_RE.replace(t, "")
            t = ON_BARE_RE.replace(t, "")
        }
        if ((flags and F_PSEUDO) != 0) {
            t = PSEUDO_PROTO_RE.replace(t, "$1\"\"")
        }
        if ((flags and F_IFRAME) != 0) {
            t = IFRAME_BLOCK_RE.replace(t, "")
            t = IFRAME_TAG_RE.replace(t, "")
        }
        if ((flags and F_META_REFRESH) != 0) {
            t = META_REFRESH_RE.replace(t, "")
        }
        if ((flags and F_OBJECT) != 0) {
            t = OBJECT_BLOCK_RE.replace(t, "")
            t = OBJECT_TAG_RE.replace(t, "")
        }
        if ((flags and F_EMBED) != 0) {
            t = EMBED_TAG_RE.replace(t, "")
        }
        if ((flags and F_BASE) != 0) {
            t = BASE_TAG_RE.replace(t, "")
        }
        val strippedBlock = (flags and (F_SCRIPT or F_IFRAME or F_OBJECT)) != 0
        if (strippedBlock) {
            flags = scanFlags(t)
        }
        if ((flags and F_VIEWPORT) == 0) {
            if ((flags and F_HEAD) != 0) {
                t = HEAD_OPEN_RE.replace(t) { m -> "<head${m.groupValues[1]}>$VIEWPORT_META" }
            } else {
                t = HTML_OPEN_RE.replace(t) { m -> "<html${m.groupValues[1]}><head>$VIEWPORT_META</head>" }
            }
        }
        if (t.length > MAX_HTML_LEN) return null
        return t
    }
}
