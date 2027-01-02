package com.zhuolin.yunkai.memory

/**
 * 隐私闸门（忆枢协议 §5，写入前置）。
 *
 * 三类检测模式（§5.1，与 vectors/privacy_cases.json patterns 逐字一致）：
 * - secret：`(?i)(密码|口令|passwd|password|pwd|api[\s_-]?key|secret|密钥)[^\n]{0,20}[:：=为是]\s*\S+`
 * - idnum：`[1-9]\d{5}(?:19|20)\d{2}(?:0[1-9]|1[0-2])(?:0[1-9]|[12]\d|3[01])\d{3}[\dXx]`
 * - bankcard：`(?<![0-9A-Za-z_])\d{16,19}(?![0-9A-Za-z_])` 经 Luhn 校验（ASCII 边界，禁开 UNICODE_CHARACTER_CLASS）。
 *
 * 挡位矩阵（§5.2）：strict 全拒 / standard 放 secret 拒 idnum·bankcard / free 全放。
 */
object PrivacyGate {
    enum class Category(val wire: String) {
        SECRET("secret"), IDNUM("idnum"), BANKCARD("bankcard");

        companion object {
            fun fromWire(w: String): Category? = entries.firstOrNull { it.wire == w }
        }
    }

    enum class Gear(val wire: String) {
        STRICT("strict"), STANDARD("standard"), FREE("free");

        companion object {
            /** 未知挡位按默认 free 处理（避免偏好/常规内容误脱敏）。 */
            fun fromWire(w: String): Gear = entries.firstOrNull { it.wire == w } ?: FREE
        }
    }

    sealed interface GearResult {
        data object Allow : GearResult
        data class Reject(val category: Category) : GearResult
    }

    private const val SECRET_REDACTED = "[redacted-secret]"
    private const val IDNUM_REDACTED = "[redacted-idnum]"
    private const val BANKCARD_REDACTED = "[redacted-bankcard]"

    private fun isDigit(c: Char): Boolean = c in '0'..'9'

    private fun isAsciiWord(c: Char): Boolean =
        (c in '0'..'9') || (c in 'A'..'Z') || (c in 'a'..'z') || c == '_'

    private fun isAsciiSpace(c: Char): Boolean =
        c == ' ' || c == '\t' || c == '\n' || c == '\r' || c == '\u000B' || c == '\u000C'

    private fun isSecretDelim(c: Char): Boolean =
        c == ':' || c == '：' || c == '=' || c == '为' || c == '是'

    private fun lowerAscii(c: Char): Char =
        if (c in 'A'..'Z') (c.code + 32).toChar() else c

    private fun hasAnyDelimiter(text: String): Boolean {
        for (i in text.indices) {
            if (isSecretDelim(text[i])) return true
        }
        return false
    }

    private fun matchAsciiIgnoreCase(text: String, pos: Int, lowerLit: String): Int {
        val len = lowerLit.length
        if (pos + len > text.length) return -1
        for (k in 0 until len) {
            if (lowerAscii(text[pos + k]) != lowerLit[k]) return -1
        }
        return pos + len
    }

    // Returns end offset (exclusive) of a secret keyword starting at pos, or -1.
    private fun matchSecretKeyword(text: String, pos: Int): Int {
        val c = text[pos]
        if (c == '密') {
            if (pos + 1 < text.length && (text[pos + 1] == '码' || text[pos + 1] == '钥')) return pos + 2
            return -1
        }
        if (c == '口') {
            if (pos + 1 < text.length && text[pos + 1] == '令') return pos + 2
            return -1
        }
        val lc = lowerAscii(c)
        return when (lc) {
            'p' -> {
                val e1 = matchAsciiIgnoreCase(text, pos, "password")
                if (e1 > 0) return e1
                val e2 = matchAsciiIgnoreCase(text, pos, "passwd")
                if (e2 > 0) return e2
                matchAsciiIgnoreCase(text, pos, "pwd")
            }
            'a' -> {
                val e = matchAsciiIgnoreCase(text, pos, "api")
                if (e < 0) return -1
                var p = e
                if (p < text.length && (isAsciiSpace(text[p]) || text[p] == '_' || text[p] == '-')) p++
                matchAsciiIgnoreCase(text, p, "key")
            }
            's' -> matchAsciiIgnoreCase(text, pos, "secret")
            else -> -1
        }
    }

    // Returns match end (exclusive) for secretPattern starting at pos, or -1.
    // Scans rightmost delimiter first so greedy [^\n]{0,20} matches spec regex semantics.
    private fun matchSecretAt(text: String, pos: Int): Int {
        val kwEnd = matchSecretKeyword(text, pos)
        if (kwEnd < 0) return -1
        val n = text.length
        val maxGapEnd = minOf(n, kwEnd + 21) // up to 20 non-\n chars before delimiter
        var gapEnd = kwEnd
        while (gapEnd < maxGapEnd && text[gapEnd] != '\n') gapEnd++
        for (p in gapEnd - 1 downTo kwEnd) {
            if (isSecretDelim(text[p])) {
                var q = p + 1
                while (q < n && isAsciiSpace(text[q])) q++
                if (q < n) {
                    var end = q + 1
                    while (end < n && !isAsciiSpace(text[end])) end++
                    return end
                }
            }
        }
        return -1
    }

    private fun redactSecretFast(text: String): String {
        if (!hasAnyDelimiter(text)) return text
        val n = text.length
        var sb: StringBuilder? = null
        var last = 0
        var i = 0
        while (i < n) {
            val end = matchSecretAt(text, i)
            if (end > i) {
                val out = sb ?: StringBuilder(n).also { sb = it }
                out.append(text, last, i).append(SECRET_REDACTED)
                last = end
                i = end
            } else {
                i++
            }
        }
        val out = sb ?: return text
        out.append(text, last, n)
        return out.toString()
    }

    private fun hasSecretFast(text: String): Boolean {
        if (!hasAnyDelimiter(text)) return false
        val n = text.length
        for (i in 0 until n) {
            if (matchSecretAt(text, i) > i) return true
        }
        return false
    }

    private fun isIdNumAt(text: String, i: Int): Boolean {
        if (i + 18 > text.length) return false
        val c0 = text[i]
        if (c0 !in '1'..'9') return false
        for (k in 1..5) if (!isDigit(text[i + k])) return false
        val y1 = text[i + 6]
        val y2 = text[i + 7]
        if (!((y1 == '1' && y2 == '9') || (y1 == '2' && y2 == '0'))) return false
        if (!isDigit(text[i + 8]) || !isDigit(text[i + 9])) return false
        val m1 = text[i + 10]
        val m2 = text[i + 11]
        val validMonth = (m1 == '0' && m2 in '1'..'9') || (m1 == '1' && m2 in '0'..'2')
        if (!validMonth) return false
        val d1 = text[i + 12]
        val d2 = text[i + 13]
        val validDay = (d1 == '0' && d2 in '1'..'9') ||
            ((d1 == '1' || d1 == '2') && d2 in '0'..'9') ||
            (d1 == '3' && (d2 == '0' || d2 == '1'))
        if (!validDay) return false
        for (k in 14..16) if (!isDigit(text[i + k])) return false
        val chk = text[i + 17]
        return isDigit(chk) || chk == 'X' || chk == 'x'
    }

    private fun hasIdNumFast(text: String): Boolean {
        val limit = text.length - 18
        var i = 0
        while (i <= limit) {
            if (isIdNumAt(text, i)) return true
            i++
        }
        return false
    }

    private fun redactIdNumFast(text: String): String {
        val n = text.length
        val limit = n - 18
        var sb: StringBuilder? = null
        var last = 0
        var i = 0
        while (i <= limit) {
            if (isIdNumAt(text, i)) {
                val out = sb ?: StringBuilder(n).also { sb = it }
                out.append(text, last, i).append(IDNUM_REDACTED)
                i += 18
                last = i
            } else {
                i++
            }
        }
        val out = sb ?: return text
        out.append(text, last, n)
        return out.toString()
    }

    /** 标准银行卡 Luhn 校验（模 10 加权，自右起偶数位翻倍）。 */
    fun luhnValid(digits: String): Boolean = luhnValidRange(digits, 0, digits.length)

    private fun luhnValidRange(text: String, start: Int, end: Int): Boolean {
        if (end <= start) return false
        var sum = 0
        var alt = false
        for (i in end - 1 downTo start) {
            val ch = text[i]
            if (ch !in '0'..'9') return false
            var d = ch - '0'
            if (alt) {
                d *= 2
                if (d > 9) d -= 9
            }
            sum += d
            alt = !alt
        }
        return sum % 10 == 0
    }

    private fun hasBankcardFast(text: String): Boolean {
        val n = text.length
        var i = 0
        while (i < n) {
            if (isDigit(text[i])) {
                val start = i
                i++
                while (i < n && isDigit(text[i])) i++
                val len = i - start
                if (len in 16..19) {
                    val leftOk = start == 0 || !isAsciiWord(text[start - 1])
                    val rightOk = i == n || !isAsciiWord(text[i])
                    if (leftOk && rightOk && luhnValidRange(text, start, i)) return true
                }
            } else {
                i++
            }
        }
        return false
    }

    private fun redactBankcardFast(text: String): String {
        val n = text.length
        var sb: StringBuilder? = null
        var last = 0
        var i = 0
        while (i < n) {
            if (isDigit(text[i])) {
                val start = i
                i++
                while (i < n && isDigit(text[i])) i++
                val len = i - start
                if (len in 16..19) {
                    val leftOk = start == 0 || !isAsciiWord(text[start - 1])
                    val rightOk = i == n || !isAsciiWord(text[i])
                    if (leftOk && rightOk && luhnValidRange(text, start, i)) {
                        val out = sb ?: StringBuilder(n).also { sb = it }
                        out.append(text, last, start).append(BANKCARD_REDACTED)
                        last = i
                    }
                }
            } else {
                i++
            }
        }
        val out = sb ?: return text
        out.append(text, last, n)
        return out.toString()
    }

    private fun matches(category: Category, text: String): Boolean = when (category) {
        Category.SECRET -> hasSecretFast(text)
        Category.IDNUM -> hasIdNumFast(text)
        Category.BANKCARD -> hasBankcardFast(text)
    }

    /** 检测文本命中的类别，固定顺序 [secret, idnum, bankcard]（与对拍用例 expected_hits 一致）。 */
    fun detect(text: String): List<Category> =
        Category.entries.filter { matches(it, text) }

    /** 三挡矩阵判定：命中且该挡位拒绝 → Reject(首个被拒类别)，否则 Allow。 */
    fun check(content: String, gear: Gear): GearResult {
        val rejected = when (gear) {
            Gear.STRICT -> Category.entries
            Gear.STANDARD -> listOf(Category.IDNUM, Category.BANKCARD)
            Gear.FREE -> emptyList()
        }
        rejected.firstOrNull { matches(it, content) }?.let { return GearResult.Reject(it) }
        return GearResult.Allow
    }

    fun check(content: String, gear: String): GearResult = check(content, Gear.fromWire(gear))

    /** 转录脱敏（协议 §5.3）：命中该挡位拒绝类别的片段以占位符整体替换，顺序 [secret, idnum, bankcard]；
     *  bankcard 仅替换过 Luhn 的数字段；占位符不含数字与关键词，不连锁触发。 */
    fun redact(text: String, gear: Gear): String {
        if (gear == Gear.FREE || text.isEmpty()) return text
        var t = text
        if (gear == Gear.STRICT) t = redactSecretFast(t)
        t = redactIdNumFast(t)
        t = redactBankcardFast(t)
        return t
    }

    fun redact(text: String, gear: String): String = redact(text, Gear.fromWire(gear))
}
