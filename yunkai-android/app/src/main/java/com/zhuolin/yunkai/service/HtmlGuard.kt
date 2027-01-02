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

    fun sanitize(raw: String): String? {
        var t = raw.trim()
        if (t.startsWith("```")) {
            t = FENCE_TAIL_RE.replace(FENCE_HEAD_RE.replace(t, ""), "").trim()
        }
        val startsDoctype = t.length >= 14 && t.regionMatches(0, "<!doctype html", 0, 14, ignoreCase = true)
        if (!startsDoctype && t.indexOf("<html", ignoreCase = true) < 0) return null

        if (t.indexOf("<script", ignoreCase = true) >= 0) {
            t = SCRIPT_BLOCK_RE.replace(t, "")
            t = SCRIPT_TAG_RE.replace(t, "")
        }
        if (hasInlineEventCandidate(t)) {
            t = ON_DQ_RE.replace(t, "")
            t = ON_SQ_RE.replace(t, "")
            t = ON_BARE_RE.replace(t, "")
        }
        if (t.indexOf("javascript", ignoreCase = true) >= 0 || t.indexOf("vbscript", ignoreCase = true) >= 0) {
            t = PSEUDO_PROTO_RE.replace(t, "$1\"\"")
        }
        if (t.indexOf("<iframe", ignoreCase = true) >= 0) {
            t = IFRAME_BLOCK_RE.replace(t, "")
            t = IFRAME_TAG_RE.replace(t, "")
        }
        if (t.indexOf("<meta", ignoreCase = true) >= 0 && t.indexOf("refresh", ignoreCase = true) >= 0) {
            t = META_REFRESH_RE.replace(t, "")
        }
        if (t.indexOf("<object", ignoreCase = true) >= 0) {
            t = OBJECT_BLOCK_RE.replace(t, "")
            t = OBJECT_TAG_RE.replace(t, "")
        }
        if (t.indexOf("<embed", ignoreCase = true) >= 0) {
            t = EMBED_TAG_RE.replace(t, "")
        }
        if (t.indexOf("<base", ignoreCase = true) >= 0) {
            t = BASE_TAG_RE.replace(t, "")
        }
        if (t.indexOf("name=\"viewport\"", ignoreCase = true) < 0) {
            val headIdx = t.indexOf("<head", ignoreCase = true)
            if (headIdx >= 0) {
                t = HEAD_OPEN_RE.replace(t) { m -> "<head${m.groupValues[1]}>$VIEWPORT_META" }
            } else {
                t = HTML_OPEN_RE.replace(t) { m -> "<html${m.groupValues[1]}><head>$VIEWPORT_META</head>" }
            }
        }
        if (t.length > MAX_HTML_LEN) return null
        return t
    }

    private fun hasInlineEventCandidate(t: String): Boolean {
        val n = t.length
        var i = 0
        while (i + 3 < n) {
            val c = t[i]
            if (c == ' ' || c == '\t' || c == '\n' || c == '\r' || c == '\u000C') {
                val c1 = t[i + 1]
                val c2 = t[i + 2]
                if ((c1 == 'o' || c1 == 'O') && (c2 == 'n' || c2 == 'N')) {
                    val c3 = t[i + 3]
                    if (c3 in 'a'..'z' || c3 in 'A'..'Z') {
                        var j = i + 4
                        while (j < n && (t[j] in 'a'..'z' || t[j] in 'A'..'Z')) j++
                        while (j < n && (t[j] == ' ' || t[j] == '\t' || t[j] == '\n' || t[j] == '\r')) j++
                        if (j < n && t[j] == '=') return true
                    }
                }
            }
            i++
        }
        return false
    }
}
