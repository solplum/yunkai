package com.zhuolin.yunkai.service

import android.util.Log
import com.zhuolin.yunkai.model.AppConfig
import com.zhuolin.yunkai.model.SearchHit
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import java.net.URLEncoder
import java.util.concurrent.TimeUnit

// 搜索客户端：必应爬取(免key默认) / DeepSeek官方API(可选付费)，snippet 超 200/800 字截断。
// 语义唯一依据：yunkai-harmony/entry/src/main/ets/service/SearchClient.ets（逐行翻译）
class SearchClient(private val cfg: AppConfig) {

    // 按 cfg.searchProvider 分派（bing 爬取无需 key，deepseek 官方 API 支持自然语言）。
    // 必应对整句自然语言查询易被疑问词带偏，只对 bing 做关键词提取；DeepSeek 官方自研引擎支持整句保留原句
    suspend fun search(query: String): List<SearchHit> = when (cfg.searchProvider) {
        "deepseek" -> {
            val key = SearchClient.resolveDeepSeekKey(cfg)
            SearchClient.searchDeepSeek(key, query)
        }
        else -> SearchClient.searchBing(SearchClient.extractKeywords(query))
    }

    companion object {
        private const val TAG = "yunkai"

        // Chrome UA：read_web 与必应爬取共用同一伪装，避免被目标站按 UA 拦截
        const val CHROME_UA: String =
            "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0 Safari/537.36"

        private val httpClient = OkHttpClient.Builder()
            .readTimeout(20, TimeUnit.SECONDS)
            .connectTimeout(15, TimeUnit.SECONDS)
            .build()

        // 疑问词/时间词/口语句式停用词：整句提问剥掉后剩核心名词，搜索引擎召回质量更高
        // （STOPWORDS 列表与鸿蒙版逐字一致，一个词都不许改）
        private val STOPWORDS: List<String> = listOf(
            "为什么", "怎么回事", "怎么样", "怎样", "怎么办", "如何", "是什么", "什么是",
            "有什么", "有哪些", "有没有", "是不是", "哪一个", "哪些", "哪个", "哪里", "哪儿",
            "这周", "本周", "上周", "最近", "日前", "请问", "告诉我", "解释一下",
            "介绍一下", "想知道", "想弄懂", "想了解", "讲讲", "说说", "到底", "究竟", "一下",
            "我", "你", "他", "她", "它", "我们", "你们", "吗", "呢", "吧", "啊", "呀",
            "的", "了", "是", "有", "和", "与", "或", "都", "也", "很", "被", "把", "让", "对", "关于",
        )
        private val STOPWORDS_BY_FIRST: Map<Char, List<String>> = STOPWORDS
            .sortedByDescending { it.length }
            .groupBy { it[0] }

        private fun isPunct(c: Char): Boolean = when (c) {
            '，', '。', '？', '！', '、', '：', '；', '“', '”', '‘', '’',
            '（', '）', '《', '》', '【', '】', ',', '?', '!', ':', ';',
            '\'', '"', '(', ')', '[', ']', '{', '}' -> true
            else -> false
        }

        // 纯函数：自然语言问题 → 空格分隔的关键词串；全被停用词吃掉则回退原句
        fun extractKeywords(q: String): String {
            val trimmed = q.trim()
            if (trimmed.isEmpty()) return ""
            val n = trimmed.length
            val parts = ArrayList<String>(6)
            val wordBuf = StringBuilder()
            var i = 0

            fun flushWord() {
                if (wordBuf.isNotEmpty()) {
                    if (parts.size < 6) {
                        val w = wordBuf.toString()
                        if (!parts.contains(w)) parts.add(w)
                    }
                    wordBuf.setLength(0)
                }
            }

            while (i < n && parts.size < 6) {
                val c = trimmed[i]
                if (c.isWhitespace() || isPunct(c)) {
                    flushWord()
                    i++
                    continue
                }
                val bucket = STOPWORDS_BY_FIRST[c]
                var matchedLen = 0
                if (bucket != null) {
                    for (sw in bucket) {
                        if (i + sw.length <= n && trimmed.startsWith(sw, i)) {
                            matchedLen = sw.length
                            break
                        }
                    }
                }
                if (matchedLen > 0) {
                    flushWord()
                    i += matchedLen
                } else {
                    wordBuf.append(c)
                    i++
                }
            }
            flushWord()
            if (parts.isEmpty()) return trimmed
            return parts.joinToString(" ")
        }

        // 截断 helper：默认超 200 字截断，DeepSeek 模型长摘要可传参放宽（如 800 字）
        fun truncate(s: String, maxLen: Int = 200): String = if (s.length > maxLen) s.substring(0, maxLen) else s

        // 解析 DeepSeek Key：显式 searchApiKey 优先；若未填且 baseUrl 严格直连 api.deepseek.com 则自动复用模型 key
        fun resolveDeepSeekKey(cfg: AppConfig): String {
            if (cfg.searchApiKey.isNotEmpty()) return cfg.searchApiKey
            if (cfg.baseUrl.contains("api.deepseek.com")) return cfg.apiKey
            return ""
        }

        private fun postJson(url: String, key: String, body: String): String {
            val req = Request.Builder()
                .url(url)
                .header("Content-Type", "application/json")
                .header("Authorization", "Bearer $key")
                .post(body.toRequestBody("application/json".toMediaType()))
                .build()
            httpClient.newCall(req).execute().use { resp ->
                val text = resp.body?.string() ?: ""
                if (!resp.isSuccessful) throw Exception("搜索 HTTP ${resp.code}: ${text.take(300)}")
                return text
            }
        }

        // POST https://api.deepseek.com/v1/tools/search
        // 头 Authorization: Bearer {key}；体 {"query":safeQuery,"count":5}
        // 门0 防线：query 严格截断 128 字符，防官方接口报 400
        suspend fun searchDeepSeek(key: String, query: String): List<SearchHit> = withContext(Dispatchers.IO) {
            val safeQuery = query.trim().take(128)
            val text = postJson(
                "https://api.deepseek.com/v1/tools/search", key,
                Json.encodeToString(DeepSeekSearchReq.serializer(), DeepSeekSearchReq(safeQuery)),
            )
            parseDeepSeek(text)
        }

        // GET https://cn.bing.com/search?q={query}&mkt=zh-CN（本地爬取，免 key，国内直连稳）
        // 解析 li.b_algo 块：h2>a[href] 取标题与链接，p 取摘要；HTTP≠2xx 抛错同风格
        suspend fun searchBing(query: String): List<SearchHit> = withContext(Dispatchers.IO) {
            val url = "https://cn.bing.com/search?q=" +
                URLEncoder.encode(query, "UTF-8") + "&mkt=zh-CN"
            val req = Request.Builder()
                .url(url)
                .header("User-Agent", CHROME_UA)
                .header("Accept-Language", "zh-CN,zh;q=0.9")
                .build()
            val text = httpClient.newCall(req).execute().use { resp ->
                val body = resp.body?.string() ?: ""
                if (!resp.isSuccessful) throw Exception("搜索 HTTP ${resp.code}: ${body.take(300)}")
                body
            }
            val hits = parseBing(text)
            if (hits.isEmpty()) {
                // HTTP 200 但解析 0 条：风控验证页/页面结构变化/移动网络出口差异都会走到这，留证据别静默
                Log.w(TAG, "bing 0 hits, body head: ${text.replace(Regex("\\s+"), " ").take(300)}")
            }
            hits
        }

        private val TAG_RE: Regex = Regex("<[^>]+>")
        private val BING_BLOCK_RE: Regex = Regex(
            "<li class=\"b_algo\"[\\s\\S]*?<h2[^>]*><a[^>]*href=\"([^\"]+)\"[^>]*>([\\s\\S]*?)</a>[\\s\\S]*?</li>",
            RegexOption.IGNORE_CASE,
        )
        private val BING_SNIP_RE: Regex = Regex("<p[^>]*>([\\s\\S]*?)</p>", RegexOption.IGNORE_CASE)

        // 实体解码：命名实体 + 数字实体（顺序与鸿蒙版一致）
        fun decodeEntities(s: String): String {
            if (s.isEmpty()) return ""
            var t = if (s.indexOf('<') >= 0) TAG_RE.replace(s, "") else s
            if (t.indexOf('&') >= 0) {
                t = decodeEntitiesSinglePass(t)
            }
            return collapseWsTrim(t)
        }

        private fun decodeEntitiesSinglePass(s: String): String {
            val n = s.length
            val sb = StringBuilder(n)
            var i = 0
            while (i < n) {
                val c = s[i]
                if (c == '&') {
                    val rem = n - i
                    when {
                        rem >= 6 && s.startsWith("&ensp;", i) -> { sb.append(' '); i += 6 }
                        rem >= 6 && s.startsWith("&emsp;", i) -> { sb.append(' '); i += 6 }
                        rem >= 6 && s.startsWith("&nbsp;", i) -> { sb.append(' '); i += 6 }
                        rem >= 5 && s.startsWith("&amp;", i) -> { sb.append('&'); i += 5 }
                        rem >= 4 && s.startsWith("&lt;", i) -> { sb.append('<'); i += 4 }
                        rem >= 4 && s.startsWith("&gt;", i) -> { sb.append('>'); i += 4 }
                        rem >= 6 && s.startsWith("&quot;", i) -> { sb.append('"'); i += 6 }
                        rem >= 5 && s.startsWith("&#39;", i) -> { sb.append('\''); i += 5 }
                        rem >= 8 && s.startsWith("&middot;", i) -> { sb.append('·'); i += 8 }
                        rem >= 7 && s.startsWith("&#0183;", i) -> { sb.append('·'); i += 7 }
                        rem >= 6 && s.startsWith("&#160;", i) -> { sb.append(' '); i += 6 }
                        rem >= 6 && s.startsWith("&#183;", i) -> { sb.append('·'); i += 6 }
                        rem >= 4 && s[i + 1] == '#' -> {
                            var j = i + 2
                            var code = 0
                            var overflow = false
                            while (j < n && s[j] in '0'..'9') {
                                if (!overflow) {
                                    val next = code * 10L + (s[j] - '0')
                                    if (next > 0xFFFFL) overflow = true else code = next.toInt()
                                }
                                j++
                            }
                            if (!overflow && j > i + 2 && j < n && s[j] == ';') {
                                sb.append(code.toChar())
                                i = j + 1
                            } else {
                                sb.append('&')
                                i++
                            }
                        }
                        else -> { sb.append('&'); i++ }
                    }
                } else {
                    sb.append(c)
                    i++
                }
            }
            return sb.toString()
        }

        private fun collapseWsTrim(s: String): String {
            val n = s.length
            val sb = StringBuilder(n)
            var needSpace = false
            for (i in 0 until n) {
                val c = s[i]
                if (c.isWhitespace()) {
                    if (sb.isNotEmpty()) needSpace = true
                } else {
                    if (needSpace) {
                        sb.append(' ')
                        needSpace = false
                    }
                    sb.append(c)
                }
            }
            return sb.toString()
        }

        // 纯函数：必应结果页 HTML → SearchHit[]（前 5 条）
        fun parseBing(html: String): List<SearchHit> {
            val out = mutableListOf<SearchHit>()
            for (m in BING_BLOCK_RE.findAll(html)) {
                if (out.size >= 5) break
                val url = m.groupValues[1]
                val title = decodeEntities(m.groupValues[2])
                var snippet = ""
                val snipMatch = BING_SNIP_RE.find(m.value)
                if (snipMatch != null) snippet = decodeEntities(snipMatch.groupValues[1])
                if (title.isNotEmpty() && url.isNotEmpty()) {
                    out.add(SearchHit(title = title, url = url, snippet = truncate(snippet)))
                }
            }
            return out
        }

        // 纯函数：DeepSeek 响应 → SearchHit[]（优先长摘要并放宽至 800 字）
        fun parseDeepSeek(jsonStr: String): List<SearchHit> {
            val obj = jsonAdaptive.parseToJsonElement(jsonStr) as? JsonObject ?: return emptyList()
            val results = obj["results"] as? JsonArray ?: return emptyList()
            val out = mutableListOf<SearchHit>()
            for (item in results) {
                val it = item as? JsonObject ?: continue
                val summary = (it["summary"] as? JsonPrimitive)?.takeIf { p -> p.isString }?.content ?: ""
                val snippetRaw = (it["snippet"] as? JsonPrimitive)?.takeIf { p -> p.isString }?.content ?: ""
                val raw = if (summary.isNotEmpty()) summary else snippetRaw
                val title = (it["title"] as? JsonPrimitive)?.takeIf { p -> p.isString }?.content ?: ""
                val url = (it["url"] as? JsonPrimitive)?.takeIf { p -> p.isString }?.content ?: ""
                if (title.isNotEmpty() && url.isNotEmpty()) {
                    out.add(SearchHit(
                        title = title,
                        url = url,
                        snippet = truncate(raw, 800),
                    ))
                }
            }
            return out
        }

        private val jsonAdaptive = Json { ignoreUnknownKeys = true; isLenient = true }

        @kotlinx.serialization.Serializable
        private data class DeepSeekSearchReq(val query: String, val count: Int = 5)
    }
}
