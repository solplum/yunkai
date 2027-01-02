package com.zhuolin.yunkai.service

// 剥标签：HTML→纯文本（单遍流式扫描：去 style/script→去标签→解码实体→压空白→早停截 4000 字）。
object HtmlExtractor {
    private const val MAX_OUT_LEN = 4000

    fun stripTags(html: String): String {
        val n = html.length
        if (n == 0) return ""
        val sb = StringBuilder(minOf(n, MAX_OUT_LEN))
        var needSpace = false
        var i = 0

        fun emitChar(c: Char) {
            if (c.isWhitespace()) {
                if (sb.isNotEmpty()) needSpace = true
                return
            }
            if (needSpace) {
                if (sb.length < MAX_OUT_LEN) sb.append(' ')
                needSpace = false
            }
            if (sb.length < MAX_OUT_LEN) sb.append(c)
        }

        while (i < n && sb.length < MAX_OUT_LEN) {
            val c = html[i]
            if (c == '<') {
                val gt = html.indexOf('>', i + 1)
                if (gt > i) {
                    if (!isSelfClosingTag(html, gt)) {
                        if (matchesTagStart(html, i, "style")) {
                            val skipEnd = findClosingTagEnd(html, gt + 1, "</style")
                            if (skipEnd > 0) {
                                i = skipEnd
                                if (sb.isNotEmpty()) needSpace = true
                                continue
                            }
                        } else if (matchesTagStart(html, i, "script")) {
                            val skipEnd = findClosingTagEnd(html, gt + 1, "</script")
                            if (skipEnd > 0) {
                                i = skipEnd
                                if (sb.isNotEmpty()) needSpace = true
                                continue
                            }
                        }
                    }
                    i = gt + 1
                    if (sb.isNotEmpty()) needSpace = true
                    continue
                }
                emitChar(c)
                i++
            } else if (c == '&') {
                val decoded = matchEntity(html, i)
                if (decoded != null) {
                    emitChar(decoded.ch)
                    i += decoded.len
                } else {
                    emitChar(c)
                    i++
                }
            } else {
                emitChar(c)
                i++
            }
        }
        return sb.toString()
    }

    private fun findClosingTagEnd(html: String, from: Int, closePrefix: String): Int {
        val n = html.length
        val cLen = closePrefix.length
        var idx = from
        while (idx + cLen < n) {
            val closeIdx = html.indexOf(closePrefix, idx, ignoreCase = true)
            if (closeIdx < 0 || closeIdx + cLen >= n) return -1
            val after = html[closeIdx + cLen]
            if (after == '>' || after == '/' || after.isWhitespace()) {
                val endGt = html.indexOf('>', closeIdx + cLen)
                return if (endGt >= 0) endGt + 1 else -1
            }
            idx = closeIdx + cLen
        }
        return -1
    }

    private fun isSelfClosingTag(html: String, gt: Int): Boolean {
        var j = gt - 1
        while (j >= 0 && html[j].isWhitespace()) j--
        return j >= 0 && html[j] == '/'
    }

    private fun matchesTagStart(html: String, pos: Int, tag: String): Boolean {
        val tLen = tag.length
        if (pos + 1 + tLen >= html.length) return false
        if (!html.regionMatches(pos + 1, tag, 0, tLen, ignoreCase = true)) return false
        val after = html[pos + 1 + tLen]
        return after == '>' || after == '/' || after.isWhitespace()
    }

    private class EntityMatch(val ch: Char, val len: Int)

    private fun matchEntity(s: String, i: Int): EntityMatch? {
        val rem = s.length - i
        if (rem < 4) return null
        return when (s[i + 1]) {
            'a' -> if (rem >= 5 && s.startsWith("&amp;", i)) EntityMatch('&', 5) else null
            'l' -> if (s.startsWith("&lt;", i)) EntityMatch('<', 4) else null
            'g' -> if (s.startsWith("&gt;", i)) EntityMatch('>', 4) else null
            'n' -> if (rem >= 6 && s.startsWith("&nbsp;", i)) EntityMatch(' ', 6) else null
            'q' -> if (rem >= 6 && s.startsWith("&quot;", i)) EntityMatch('"', 6) else null
            '#' -> if (rem >= 5 && s.startsWith("&#39;", i)) EntityMatch('\'', 5) else null
            else -> null
        }
    }
}
