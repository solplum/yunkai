package com.zhuolin.yunkai.memory

import java.math.BigDecimal
import java.math.RoundingMode
import kotlin.math.ln

/**
 * BM25 检索引擎（忆枢协议 §8，Kotlin 侧同构实现）。
 *
 * 切词（§8.1）：ASCII 转小写；CJK 段（U+4E00–U+9FFF）二元滑窗、段长 1 单字成 token；
 * 连续 ASCII 字母数字段整段一个 token；其余字符仅作分隔。
 * 打分（§8.2）：k1=1.2、b=0.75，idf=ln(1+(N-df+0.5)/(df+0.5))，查询 token 去重。
 * 新近度（§8.3）：final = bm25 · (1 + 0.1 · recency)，recency = max(0, 1 - ageDays/30)。
 * 排序（§8.4）：final 降序 → createdAt 新者前 → id 小者前；分数四舍五入到 4 位小数。
 * 空查询（含纯标点切词后为空，§8.5）→ 返回最近 topK 条，score 0.0；0 分文档不过滤。
 */
object Bm25 {
    const val K1 = 1.2
    const val B = 0.75
    const val RECENCY_WEIGHT = 0.1

    private const val MS_PER_DAY = 86400000.0
    private const val RECENCY_WINDOW_DAYS = 30.0
    private const val MIN_SCORE_DENOM_BIAS = 1.0 - B

    data class Doc(val id: Long, val content: String, val createdAt: Long)
    data class Hit(val id: Long, val score: Double)

    fun isCjk(c: Char): Boolean = c.code in 0x4E00..0x9FFF

    fun isAsciiAlnum(c: Char): Boolean =
        (c in 'a'..'z') || (c in 'A'..'Z') || (c in '0'..'9')

    private fun lowerAscii(c: Char): Char =
        if (c in 'A'..'Z') (c.code + 32).toChar() else c

    fun tokenize(text: String): List<String> {
        val out = ArrayList<String>()
        var i = 0
        val n = text.length
        while (i < n) {
            val raw = text[i]
            if (isAsciiAlnum(raw)) {
                val start = i
                var hasUpper = raw in 'A'..'Z'
                i++
                while (i < n) {
                    val ch = text[i]
                    if (!isAsciiAlnum(ch)) break
                    if (ch in 'A'..'Z') hasUpper = true
                    i++
                }
                if (!hasUpper) {
                    out.add(text.substring(start, i))
                } else {
                    val chars = CharArray(i - start)
                    for (k in chars.indices) chars[k] = lowerAscii(text[start + k])
                    out.add(String(chars))
                }
            } else if (isCjk(raw)) {
                val start = i
                i++
                while (i < n && isCjk(text[i])) i++
                val len = i - start
                if (len == 1) {
                    out.add(text.substring(start, i))
                } else {
                    for (k in start until i - 1) out.add(text.substring(k, k + 2))
                }
            } else {
                i++
            }
        }
        return out
    }

    private fun asciiSliceEqualsLower(text: String, start: Int, end: Int, lowerToken: String): Boolean {
        val len = end - start
        if (len != lowerToken.length) return false
        for (k in 0 until len) {
            if (lowerAscii(text[start + k]) != lowerToken[k]) return false
        }
        return true
    }

    private fun compareRanked(
        scoreA: Double, createdA: Long, idA: Long,
        scoreB: Double, createdB: Long, idB: Long,
    ): Int {
        val sc = scoreB.compareTo(scoreA)
        if (sc != 0) return sc
        val cc = createdB.compareTo(createdA)
        if (cc != 0) return cc
        return idA.compareTo(idB)
    }

    private fun selectTopK(
        corpus: List<Doc>,
        scores: DoubleArray,
        topK: Int,
        matchedOnly: IntArray?,
        matchedCount: Int,
    ): List<Hit> {
        if (topK <= 0 || corpus.isEmpty()) return emptyList()
        val k = minOf(topK, corpus.size)
        val bestIdx = IntArray(k)
        var filled = 0
        var worstPos = 0

        fun tryInsert(docIdx: Int) {
            val sc = scores[docIdx]
            val doc = corpus[docIdx]
            if (filled < k) {
                bestIdx[filled++] = docIdx
                if (filled == k) {
                    worstPos = 0
                    for (p in 1 until k) {
                        val wi = bestIdx[worstPos]
                        val pi = bestIdx[p]
                        if (compareRanked(scores[pi], corpus[pi].createdAt, corpus[pi].id, scores[wi], corpus[wi].createdAt, corpus[wi].id) > 0) {
                            worstPos = p
                        }
                    }
                }
                return
            }
            val wi = bestIdx[worstPos]
            if (compareRanked(sc, doc.createdAt, doc.id, scores[wi], corpus[wi].createdAt, corpus[wi].id) < 0) {
                bestIdx[worstPos] = docIdx
                worstPos = 0
                for (p in 1 until k) {
                    val curWi = bestIdx[worstPos]
                    val pi = bestIdx[p]
                    if (compareRanked(scores[pi], corpus[pi].createdAt, corpus[pi].id, scores[curWi], corpus[curWi].createdAt, corpus[curWi].id) > 0) {
                        worstPos = p
                    }
                }
            }
        }

        if (matchedOnly != null) {
            for (i in 0 until matchedCount) tryInsert(matchedOnly[i])
            if (filled < k) {
                val used = BooleanArray(corpus.size)
                for (i in 0 until matchedCount) used[matchedOnly[i]] = true
                for (i in corpus.indices) {
                    if (!used[i]) tryInsert(i)
                }
            }
        } else {
            for (i in corpus.indices) tryInsert(i)
        }

        // Insertion sort final top-k (k is tiny, typically 5..50).
        for (i in 1 until filled) {
            val cur = bestIdx[i]
            val curSc = scores[cur]
            val curDoc = corpus[cur]
            var j = i - 1
            while (j >= 0) {
                val prev = bestIdx[j]
                if (compareRanked(curSc, curDoc.createdAt, curDoc.id, scores[prev], corpus[prev].createdAt, corpus[prev].id) >= 0) break
                bestIdx[j + 1] = prev
                j--
            }
            bestIdx[j + 1] = cur
        }
        val hits = ArrayList<Hit>(filled)
        for (i in 0 until filled) {
            val idx = bestIdx[i]
            hits.add(Hit(corpus[idx].id, round4(scores[idx])))
        }
        return hits
    }

    /**
     * Reusable inverted postings index for repeated BM25 searches over an archival corpus.
     */
    class Index(val corpus: List<Doc>) {
        private val n = corpus.size
        private val docLengths = IntArray(n)
        private val avgdl: Double
        private val postings: HashMap<String, Postings> = HashMap()

        private class Postings {
            var docIds = IntArray(4)
            var tfs = IntArray(4)
            var size = 0

            fun addOrInc(docIdx: Int) {
                if (size > 0 && docIds[size - 1] == docIdx) {
                    tfs[size - 1]++
                    return
                }
                if (size == docIds.size) {
                    val nextCap = docIds.size * 2
                    docIds = docIds.copyOf(nextCap)
                    tfs = tfs.copyOf(nextCap)
                }
                docIds[size] = docIdx
                tfs[size] = 1
                size++
            }
        }

        init {
            var totalLen = 0L
            for (dIdx in 0 until n) {
                val toks = tokenize(corpus[dIdx].content)
                docLengths[dIdx] = toks.size
                totalLen += toks.size
                for (t in toks) {
                    var p = postings[t]
                    if (p == null) {
                        p = Postings()
                        postings[t] = p
                    }
                    p.addOrInc(dIdx)
                }
            }
            avgdl = if (n > 0) totalLen.toDouble() / n else 0.0
        }

        fun search(query: String, topK: Int, nowMs: Long): List<Hit> {
            val qTokens = tokenize(query).distinct()
            if (topK <= 0 || n == 0) return emptyList()
            val scores = DoubleArray(n)
            if (qTokens.isEmpty()) {
                return selectTopK(corpus, scores, topK, null, 0)
            }
            val matched = IntArray(minOf(n, 256).coerceAtLeast(16))
            var matchedBuf = matched
            var matchedCount = 0
            val seen = BooleanArray(n)
            val invAvgdl = if (avgdl > 0.0) B / avgdl else 0.0

            for (t in qTokens) {
                val p = postings[t] ?: continue
                val df = p.size
                val idf = ln(1.0 + (n - df + 0.5) / (df + 0.5))
                val idfScaled = idf * (K1 + 1.0)
                for (i in 0 until df) {
                    val docIdx = p.docIds[i]
                    val f = p.tfs[i].toDouble()
                    val denom = f + K1 * (MIN_SCORE_DENOM_BIAS + invAvgdl * docLengths[docIdx])
                    scores[docIdx] += idfScaled * f / denom
                    if (!seen[docIdx]) {
                        seen[docIdx] = true
                        if (matchedCount == matchedBuf.size) {
                            matchedBuf = matchedBuf.copyOf(matchedBuf.size * 2)
                        }
                        matchedBuf[matchedCount++] = docIdx
                    }
                }
            }
            for (i in 0 until matchedCount) {
                val docIdx = matchedBuf[i]
                val ageDays = maxOf(0.0, (nowMs - corpus[docIdx].createdAt) / MS_PER_DAY)
                val recency = maxOf(0.0, 1.0 - ageDays / RECENCY_WINDOW_DAYS)
                scores[docIdx] *= (1.0 + RECENCY_WEIGHT * recency)
            }
            return selectTopK(corpus, scores, topK, matchedBuf, matchedCount)
        }
    }

    /**
     * Zero-allocation single-pass cold search (no per-doc Token list / Map / Set allocations).
     */
    fun search(corpus: List<Doc>, query: String, topK: Int, nowMs: Long): List<Hit> {
        if (topK <= 0 || corpus.isEmpty()) return emptyList()
        val qTokens = tokenize(query).distinct()
        val n = corpus.size
        if (qTokens.isEmpty()) {
            return selectTopK(corpus, DoubleArray(n), topK, null, 0)
        }

        // Partition unique query tokens into zero-alloc match tables.
        val qLen = qTokens.size
        val cjk2Pack = IntArray(qLen)
        val cjk2Idx = IntArray(qLen)
        var cjk2Count = 0
        var cjk2FirstMask = 0L
        var cjk2HashMask = 0L
        val cjk1Code = IntArray(qLen)
        val cjk1Idx = IntArray(qLen)
        var cjk1Count = 0
        val asciiTok = ArrayList<String>(qLen)
        val asciiIdx = IntArray(qLen)
        var asciiCount = 0
        var asciiLenMask = 0L

        for (qi in 0 until qLen) {
            val t = qTokens[qi]
            val c0 = t[0]
            if (isCjk(c0)) {
                if (t.length == 1) {
                    cjk1Code[cjk1Count] = c0.code
                    cjk1Idx[cjk1Count] = qi
                    cjk1Count++
                } else if (t.length == 2) {
                    val c1 = t[1].code
                    cjk2Pack[cjk2Count] = (c0.code shl 16) or c1
                    cjk2Idx[cjk2Count] = qi
                    cjk2Count++
                    cjk2FirstMask = cjk2FirstMask or (1L shl (c0.code and 63))
                    cjk2HashMask = cjk2HashMask or (1L shl (((c0.code * 31) xor c1) and 63))
                }
            } else {
                asciiTok.add(t)
                asciiIdx[asciiCount] = qi
                asciiCount++
                if (t.length < 63) asciiLenMask = asciiLenMask or (1L shl t.length)
            }
        }

        val df = IntArray(qLen)
        val docTf = IntArray(qLen)
        val docLengths = IntArray(n)
        // Store sparse (docIdx, qIdx, tf) postings only for documents that hit at least one query token.
        var postDoc = IntArray(minOf(n, 256).coerceAtLeast(16))
        var postQ = IntArray(postDoc.size)
        var postTf = IntArray(postDoc.size)
        var postCount = 0
        var totalLen = 0L

        for (dIdx in 0 until n) {
            val text = corpus[dIdx].content
            val tLen = text.length
            var dl = 0
            var i = 0
            var docMatched = false

            while (i < tLen) {
                val raw = text[i]
                if (isAsciiAlnum(raw)) {
                    val start = i
                    i++
                    while (i < tLen && isAsciiAlnum(text[i])) i++
                    dl++
                    if (asciiCount > 0) {
                        val tokLen = i - start
                        if (tokLen >= 63 || (asciiLenMask and (1L shl tokLen)) != 0L) {
                            for (a in 0 until asciiCount) {
                                if (asciiSliceEqualsLower(text, start, i, asciiTok[a])) {
                                    val qi = asciiIdx[a]
                                    docTf[qi]++
                                    docMatched = true
                                    break
                                }
                            }
                        }
                    }
                } else if (isCjk(raw)) {
                    val start = i
                    i++
                    while (i < tLen && isCjk(text[i])) i++
                    val runLen = i - start
                    if (runLen == 1) {
                        dl++
                        if (cjk1Count > 0) {
                            val code = raw.code
                            for (c in 0 until cjk1Count) {
                                if (cjk1Code[c] == code) {
                                    val qi = cjk1Idx[c]
                                    docTf[qi]++
                                    docMatched = true
                                    break
                                }
                            }
                        }
                    } else {
                        dl += runLen - 1
                        if (cjk2Count > 0) {
                            var prev = text[start].code
                            for (k in start + 1 until i) {
                                val cur = text[k].code
                                if ((cjk2FirstMask and (1L shl (prev and 63))) != 0L &&
                                    (cjk2HashMask and (1L shl (((prev * 31) xor cur) and 63))) != 0L
                                ) {
                                    val packed = (prev shl 16) or cur
                                    for (c in 0 until cjk2Count) {
                                        if (cjk2Pack[c] == packed) {
                                            val qi = cjk2Idx[c]
                                            docTf[qi]++
                                            docMatched = true
                                            break
                                        }
                                    }
                                }
                                prev = cur
                            }
                        }
                    }
                } else {
                    i++
                }
            }
            docLengths[dIdx] = dl
            totalLen += dl

            if (docMatched) {
                for (qi in 0 until qLen) {
                    val f = docTf[qi]
                    if (f > 0) {
                        df[qi]++
                        if (postCount == postDoc.size) {
                            val cap = postDoc.size * 2
                            postDoc = postDoc.copyOf(cap)
                            postQ = postQ.copyOf(cap)
                            postTf = postTf.copyOf(cap)
                        }
                        postDoc[postCount] = dIdx
                        postQ[postCount] = qi
                        postTf[postCount] = f
                        postCount++
                        docTf[qi] = 0
                    }
                }
            }
        }

        val avgdl = totalLen.toDouble() / n
        val invAvgdl = if (avgdl > 0.0) B / avgdl else 0.0
        val idfScaled = DoubleArray(qLen) { qi ->
            val d = df[qi]
            if (d == 0) 0.0 else ln(1.0 + (n - d + 0.5) / (d + 0.5)) * (K1 + 1.0)
        }

        val scores = DoubleArray(n)
        val seen = BooleanArray(n)
        var matched = IntArray(minOf(n, postCount).coerceAtLeast(16))
        var matchedCount = 0

        for (p in 0 until postCount) {
            val dIdx = postDoc[p]
            val qi = postQ[p]
            val f = postTf[p].toDouble()
            val denom = f + K1 * (MIN_SCORE_DENOM_BIAS + invAvgdl * docLengths[dIdx])
            scores[dIdx] += idfScaled[qi] * f / denom
            if (!seen[dIdx]) {
                seen[dIdx] = true
                if (matchedCount == matched.size) {
                    matched = matched.copyOf(matched.size * 2)
                }
                matched[matchedCount++] = dIdx
            }
        }
        for (i in 0 until matchedCount) {
            val dIdx = matched[i]
            val ageDays = maxOf(0.0, (nowMs - corpus[dIdx].createdAt) / MS_PER_DAY)
            val recency = maxOf(0.0, 1.0 - ageDays / RECENCY_WINDOW_DAYS)
            scores[dIdx] *= (1.0 + RECENCY_WEIGHT * recency)
        }
        return selectTopK(corpus, scores, topK, matched, matchedCount)
    }

    /** 分数四舍五入到 4 位小数（HALF_UP，对拍容差 1e-4，禁依赖 .xxxx5 边界）。 */
    fun round4(v: Double): Double =
        BigDecimal(v).setScale(4, RoundingMode.HALF_UP).toDouble()
}
