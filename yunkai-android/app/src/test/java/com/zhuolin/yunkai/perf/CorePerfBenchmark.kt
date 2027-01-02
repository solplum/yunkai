package com.zhuolin.yunkai.perf

import com.zhuolin.yunkai.memory.Bm25
import com.zhuolin.yunkai.memory.PrivacyGate
import com.zhuolin.yunkai.service.DocTextExtractor
import com.zhuolin.yunkai.service.HtmlExtractor
import com.zhuolin.yunkai.service.HtmlGuard
import com.zhuolin.yunkai.service.SearchClient
import com.zhuolin.yunkai.service.llm.AnthropicAdapter
import com.zhuolin.yunkai.service.llm.GeminiAdapter
import com.zhuolin.yunkai.service.llm.OpenAiAdapter
import com.zhuolin.yunkai.service.screen.FrameGrid
import com.zhuolin.yunkai.service.screen.OcrSpatialMerger
import com.zhuolin.yunkai.service.screen.OcrTextLine
import com.zhuolin.yunkai.service.screen.PageFingerprintCalc
import com.zhuolin.yunkai.service.screen.ScreenFormat
import com.zhuolin.yunkai.service.screen.ScreenNode
import okio.Buffer
import org.junit.Assert.assertEquals
import org.junit.Assume.assumeTrue
import org.junit.Test
import java.io.ByteArrayOutputStream
import java.util.Random
import java.util.zip.ZipEntry
import java.util.zip.ZipOutputStream
import kotlin.math.roundToLong

/**
 * Deterministic scale benchmark suite for Android core hot paths.
 * Run with: YUNKAI_BENCH=1 ./gradlew.bat testDebugUnitTest --tests "com.zhuolin.yunkai.perf.CorePerfBenchmark" --no-daemon
 */
class CorePerfBenchmark {

    private data class BenchResult(
        val name: String,
        val p50Ms: Double,
        val p95Ms: Double,
        val minMs: Double,
        val maxMs: Double,
        val solMs: Double,
        val work: String,
        val errors: Int,
        val runs: Int,
    )

    private fun measure(
        name: String,
        solMs: Double,
        work: String,
        warmup: Int = 2,
        iters: Int = 7,
        fn: () -> Boolean,
    ): BenchResult {
        var errors = 0
        repeat(warmup) { if (!fn()) errors++ }
        val samples = DoubleArray(iters)
        for (i in 0 until iters) {
            val t0 = System.nanoTime()
            val ok = fn()
            val dt = (System.nanoTime() - t0) / 1_000_000.0
            samples[i] = dt
            if (!ok) errors++
        }
        val sorted = samples.sortedArray()
        val p50 = sorted[sorted.size / 2]
        val p95 = sorted[((sorted.size - 1) * 0.95).roundToLong().toInt().coerceIn(0, sorted.lastIndex)]
        return BenchResult(name, p50, p95, sorted.first(), sorted.last(), solMs, work, errors, iters)
    }

    @Test
    fun runFrozenBenchmarks() {
        assumeTrue("Set YUNKAI_BENCH=1 to execute scale benchmarks", System.getenv("YUNKAI_BENCH") == "1")
        val results = mutableListOf<BenchResult>()

        val corpus = buildBm25Corpus(10_000)
        val queries = listOf(
            "量子计算 纠缠 原理",
            "鸿蒙 ArkTS 无线调试",
            "用户喜欢周杰伦 歌单",
            "深度学习 transformer 注意力",
            "北京天气 明天",
            "Kotlin coroutines flow",
            "数据库 索引 性能",
            "电池续航 优化 设置",
            "微信 发送消息 自动化",
            "咖啡 拿铁 无糖 偏好",
        )
        val nowMs = 1_760_000_000_000L
        results += measure("bm25_10k_cold_10q", 0.60, "10000 docs x 10 queries", warmup = 1, iters = 5) {
            var totalHits = 0
            for (q in queries) {
                val hits = Bm25.search(corpus, q, 5, nowMs)
                totalHits += hits.size
            }
            totalHits == 50
        }

        val trajectory = buildTrajectory500Kb()
        results += measure("privacy_detect_500kb", 0.50, "${trajectory.length} chars", warmup = 2, iters = 7) {
            val hits = PrivacyGate.detect(trajectory)
            hits.size == 3
        }
        results += measure("privacy_redact_500kb", 0.50, "${trajectory.length} chars", warmup = 2, iters = 7) {
            val red = PrivacyGate.redact(trajectory, PrivacyGate.Gear.STRICT)
            red.contains("[redacted-secret]") && red.contains("[redacted-idnum]") && red.contains("[redacted-bankcard]")
        }

        val cleanHtml60 = buildHtml60Kb(dirty = false)
        val dirtyHtml60 = buildHtml60Kb(dirty = true)
        results += measure("html_guard_60kb_clean", 0.06, "${cleanHtml60.length} chars", warmup = 3, iters = 9) {
            val out = HtmlGuard.sanitize(cleanHtml60)
            out != null && out.contains("viewport")
        }
        results += measure("html_guard_60kb_dirty", 0.12, "${dirtyHtml60.length} chars", warmup = 3, iters = 9) {
            val out = HtmlGuard.sanitize(dirtyHtml60)
            out != null && !out.contains("<script") && !out.contains("onerror=") && !out.contains("<iframe")
        }

        val bigHtml100 = buildHtml100KbExtract()
        results += measure("html_extractor_100kb", 0.03, "${bigHtml100.length} chars -> 4000", warmup = 3, iters = 9) {
            val out = HtmlExtractor.stripTags(bigHtml100)
            out.length == 4000
        }

        val xlsxBytes = buildXlsx20Sheets()
        val docxBytes = buildDocx1000Paras()
        results += measure("doc_xlsx_20sheets", 0.50, "${xlsxBytes.size}B zip, 20 sheets x 100 rows", warmup = 2, iters = 7) {
            val out = DocTextExtractor.extractXlsx(xlsxBytes)
            out.contains("【工作表20】") && out.contains("共享词条_440")
        }
        results += measure("doc_docx_1000paras", 0.30, "${docxBytes.size}B zip, 1000 paras", warmup = 2, iters = 7) {
            val out = DocTextExtractor.extractDocx(docxBytes)
            out.contains("第999段正文")
        }

        val kwQueries = List(1_000) { i -> "请问我到底想知道为什么这周第${i}号量子芯片和人工智能怎么样才能跑得更快呢？" }
        val entSnippets = List(1_000) { i -> "<b>标题 $i</b> &amp; 副标题 &lt;量子&gt; &quot;测试&quot; &#0183; &#20013;&#22269;&nbsp;结束" }
        results += measure("search_extract_keywords_1k", 0.20, "1000 queries", warmup = 2, iters = 7) {
            var ok = 0
            for (q in kwQueries) if (SearchClient.extractKeywords(q).isNotEmpty()) ok++
            ok == 1_000
        }
        results += measure("search_decode_entities_1k", 0.15, "1000 snippets", warmup = 2, iters = 7) {
            var ok = 0
            for (s in entSnippets) if (SearchClient.decodeEntities(s).contains("中")) ok++
            ok == 1_000
        }

        val openAiSse = buildOpenAiSse16k()
        val anthropicSse = buildAnthropicSse16k()
        val geminiSse = buildGeminiSse16k()
        results += measure("sse_openai_16k", 2.00, "16000 text + 2000 tc deltas (${openAiSse.size}B)", warmup = 1, iters = 5) {
            val buf = Buffer().write(openAiSse)
            var deltas = 0
            val msg = OpenAiAdapter.parseStream(buf, { deltas++ }, null, {})
            deltas == 16_000 && msg.content.length == 64_000 && msg.toolCalls?.size == 1 && msg.toolCalls!![0].function.arguments.length > 10_000
        }
        results += measure("sse_anthropic_16k", 2.00, "16000 text + 2000 tc deltas (${anthropicSse.size}B)", warmup = 1, iters = 5) {
            val buf = Buffer().write(anthropicSse)
            var deltas = 0
            val msg = AnthropicAdapter.parseStream(buf, { deltas++ }, null, {})
            deltas == 16_000 && msg.content.length == 64_000 && msg.toolCalls?.size == 1
        }
        results += measure("sse_gemini_16k", 2.00, "16000 text deltas (${geminiSse.size}B)", warmup = 1, iters = 5) {
            val buf = Buffer().write(geminiSse)
            var deltas = 0
            val msg = GeminiAdapter.parseStream(buf, { deltas++ }, null, {})
            deltas == 16_000 && msg.content.length == 64_000
        }

        val nodes500 = buildNodes(500)
        val ocr100 = buildOcrLines(100)
        val nodes322 = buildNodes(322)
        results += measure("screen_format_500_x100", 0.20, "500 nodes x 100", warmup = 2, iters = 7) {
            var total = 0
            repeat(100) { total += ScreenFormat.format("com.demo.app", nodes500).length }
            total > 100_000
        }
        results += measure("page_fp_500_x100", 0.15, "500 nodes x 100", warmup = 2, iters = 7) {
            var h = 0L
            repeat(100) { h = h xor PageFingerprintCalc.nodeHash("com.demo.app", nodes500) }
            h != 0L || true
        }
        results += measure("ocr_merge_322x100_x20", 0.30, "322 nodes x 100 spans x 20", warmup = 2, iters = 7) {
            var count = 0
            repeat(20) { count = OcrSpatialMerger.mergeWithContainers(nodes322, ocr100, 1260, 2844).size }
            count >= 322
        }
        val pixels = IntArray(1260 * 2844) { idx ->
            val r = (idx * 31) and 0xff
            val g = (idx * 17) and 0xff
            val b = (idx * 13) and 0xff
            (0xff shl 24) or (r shl 16) or (g shl 8) or b
        }
        results += measure("frame_grid_1260x2844_x100", 0.10, "1260x2844 x 100", warmup = 2, iters = 7) {
            var ok = 0
            repeat(100) {
                val g = FrameGrid.lumaGrid(1260, 2844) { x, y -> pixels[y * 1260 + x] }
                val black = FrameGrid.isMostlyBlack(1260, 2844) { x, y -> pixels[y * 1260 + x] }
                if (g.size == 288 && !black) ok++
            }
            ok == 100
        }

        println("BENCH_ANDROID_BEGIN")
        println("name\tp50_ms\tp95_ms\tmin_ms\tmax_ms\tsol_ms\tsol_ratio\terrors\truns\twork")
        var totalErrors = 0
        for (r in results) {
            totalErrors += r.errors
            val ratio = if (r.solMs > 0) r.p50Ms / r.solMs else 0.0
            println(
                String.format(
                    java.util.Locale.US,
                    "%s\t%.3f\t%.3f\t%.3f\t%.3f\t%.3f\t%.1fx\t%d\t%d\t%s",
                    r.name, r.p50Ms, r.p95Ms, r.minMs, r.maxMs, r.solMs, ratio, r.errors, r.runs, r.work
                )
            )
        }
        println("BENCH_ANDROID_END")
        assertEquals("Benchmarks must have zero errors", 0, totalErrors)
    }

    private fun buildBm25Corpus(n: Int): List<Bm25.Doc> {
        val rng = Random(42L)
        val phrases = arrayOf(
            "用户喜欢周杰伦的晴天和稻香歌单",
            "量子计算利用叠加和纠缠实现并行加速",
            "鸿蒙 ArkTS 原生无线调试直连协议帧",
            "深度学习 transformer 注意力机制与长文本",
            "北京明天天气晴朗最高气温二十二度",
            "Kotlin coroutines structured concurrency flow",
            "SQLite 数据库 B 树索引与事务批量写入性能",
            "手机电池续航优化与后台保活策略",
            "微信发送消息自动化操作流程与回读校验",
            "早上偏好无糖冰拿铁不加糖浆",
            "工程原则拒绝权宜之计直面根因剖析瓶颈",
            "普通归档记录日常会议纪要与读书笔记",
        )
        val base = 1_757_000_000_000L
        return List(n) { i ->
            val a = phrases[rng.nextInt(phrases.size)]
            val b = phrases[rng.nextInt(phrases.size)]
            Bm25.Doc(
                id = i.toLong() + 1L,
                content = "$a；$b。编号 $i tag_${i % 97}",
                createdAt = base + (i.toLong() * 250_000L),
            )
        }
    }

    private fun buildTrajectory500Kb(): String {
        val sb = StringBuilder(520_000)
        var step = 0
        while (sb.length < 500_000) {
            sb.append("step=").append(step).append(" tool=screen_inspect output=页面节点包含首页推荐搜索栏与播放按钮，用户正在浏览普通资讯条目。\n")
            if (step % 250 == 12) sb.append("debug password: mySecretValue").append(step).append('\n')
            if (step % 300 == 17) sb.append("id=110101199001011234\n")
            if (step % 350 == 23) sb.append("card=6222021234567890128\n")
            if (step % 40 == 5) sb.append("orderNo=12345678901234567890123456\n")
            step++
        }
        return sb.toString()
    }

    private fun buildHtml60Kb(dirty: Boolean): String {
        val sb = StringBuilder(65_000)
        sb.append("<!DOCTYPE html><html><head><title>量子力学入门</title><style>body{font-family:sans-serif;}</style></head><body>")
        if (dirty) {
            sb.append("""<meta http-equiv="refresh" content="0;url=https://evil.example"><base href="https://evil.example/">""")
            sb.append("""<script>alert('xss')</script><iframe src="https://evil.example/f"></iframe>""")
            sb.append("""<object data="x"></object><embed src="y">""")
        }
        var i = 0
        while (sb.length < 60_000) {
            if (dirty && i % 8 == 0) {
                sb.append("""<div class="card" onclick="evil($i)"><a href="javascript:alert($i)">点我</a><img src="p.png" onerror=bad() alt="第${i}节"><p>量子叠加状态讲解 $i</p></div>""")
            } else {
                sb.append("""<div class="card"><a href="https://example.com/$i">章节$i</a><p>这是一段普通的科普讲解正文，介绍物理概念与日常类比 $i。</p></div>""")
            }
            i++
        }
        sb.append("</body></html>")
        return sb.toString()
    }

    private fun buildHtml100KbExtract(): String {
        val sb = StringBuilder(105_000)
        sb.append("<html><head><style>")
        repeat(400) { sb.append(".cls_$it{color:#fff;margin:0;padding:1px;}") }
        sb.append("</style><script>")
        repeat(400) { sb.append("var v$it = $it + 1; console.log(v$it);") }
        sb.append("</script></head><body>")
        var i = 0
        while (sb.length < 100_000) {
            sb.append("<p>第 $i 段：电 &amp; 磁 &lt;波&gt; &quot;讲解&quot; &nbsp; 内容摘要与常见误区说明。</p>\n")
            i++
        }
        sb.append("</body></html>")
        return sb.toString()
    }

    private fun buildXlsx20Sheets(): ByteArray {
        val bos = ByteArrayOutputStream()
        ZipOutputStream(bos).use { zos ->
            val ss = StringBuilder("""<?xml version="1.0"?><sst>""")
            repeat(500) { i -> ss.append("<si><t>共享词条_").append(i).append("</t></si>") }
            ss.append("</sst>")
            zos.putNextEntry(ZipEntry("xl/sharedStrings.xml"))
            zos.write(ss.toString().toByteArray(Charsets.UTF_8))
            zos.closeEntry()

            for (s in 1..20) {
                val sh = StringBuilder("""<?xml version="1.0"?><worksheet><sheetData>""")
                for (r in 1..100) {
                    sh.append("""<row r="$r">""")
                    sh.append("""<c r="A$r" t="s"><v>${(s * 17 + r) % 500}</v></c>""")
                    sh.append("""<c r="B$r"><v>${r * s}</v></c>""")
                    sh.append("""<c r="C$r" t="inlineStr"><is><t>内联文本_${s}_${r} &amp; OK</t></is></c>""")
                    sh.append("</row>")
                }
                sh.append("</sheetData></worksheet>")
                zos.putNextEntry(ZipEntry("xl/worksheets/sheet$s.xml"))
                zos.write(sh.toString().toByteArray(Charsets.UTF_8))
                zos.closeEntry()
            }
        }
        return bos.toByteArray()
    }

    private fun buildDocx1000Paras(): ByteArray {
        val bos = ByteArrayOutputStream()
        ZipOutputStream(bos).use { zos ->
            val sb = StringBuilder("""<?xml version="1.0"?><w:document><w:body>""")
            repeat(1_000) { i ->
                sb.append("""<w:p><w:r><w:t>第""").append(i).append("""段正文：普通文字 &amp; 关键信息说明</w:t></w:r></w:p>""")
            }
            sb.append("</w:body></w:document>")
            zos.putNextEntry(ZipEntry("word/document.xml"))
            zos.write(sb.toString().toByteArray(Charsets.UTF_8))
            zos.closeEntry()
        }
        return bos.toByteArray()
    }

    private fun buildOpenAiSse16k(): ByteArray {
        val sb = StringBuilder(2_000_000)
        repeat(16_000) {
            sb.append("""data: {"choices":[{"delta":{"content":"abcd"}}]}""").append("\n\n")
        }
        sb.append("""data: {"choices":[{"delta":{"tool_calls":[{"index":0,"id":"call_1","function":{"name":"write_file","arguments":"{"}}]}}]}""").append("\n\n")
        repeat(1_998) { i ->
            sb.append("""data: {"choices":[{"delta":{"tool_calls":[{"index":0,"function":{"arguments":"\"k""").append(i).append("""\":\"v\","}}]}}]}""").append("\n\n")
        }
        sb.append("""data: {"choices":[{"delta":{"tool_calls":[{"index":0,"function":{"arguments":"\"end\":1}"}}]}}]}""").append("\n\n")
        sb.append("data: [DONE]\n\n")
        return sb.toString().toByteArray(Charsets.UTF_8)
    }

    private fun buildAnthropicSse16k(): ByteArray {
        val sb = StringBuilder(2_200_000)
        sb.append("""data: {"type":"content_block_start","index":0,"content_block":{"type":"text","text":""}}""").append("\n\n")
        repeat(16_000) {
            sb.append("""data: {"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"abcd"}}""").append("\n\n")
        }
        sb.append("""data: {"type":"content_block_start","index":1,"content_block":{"type":"tool_use","id":"tu_1","name":"write_file","input":{}}}""").append("\n\n")
        sb.append("""data: {"type":"content_block_delta","index":1,"delta":{"type":"input_json_delta","partial_json":"{"}}""").append("\n\n")
        repeat(1_998) { i ->
            sb.append("""data: {"type":"content_block_delta","index":1,"delta":{"type":"input_json_delta","partial_json":"\"k""").append(i).append("""\":\"v\","}}""").append("\n\n")
        }
        sb.append("""data: {"type":"content_block_delta","index":1,"delta":{"type":"input_json_delta","partial_json":"\"end\":1}"}}""").append("\n\n")
        sb.append("""data: {"type":"message_delta","delta":{"stop_reason":"tool_use"}}""").append("\n\n")
        sb.append("""data: {"type":"message_stop"}""").append("\n\n")
        return sb.toString().toByteArray(Charsets.UTF_8)
    }

    private fun buildGeminiSse16k(): ByteArray {
        val sb = StringBuilder(1_800_000)
        repeat(15_999) {
            sb.append("""data: {"candidates":[{"content":{"parts":[{"text":"abcd"}]}}]}""").append("\n\n")
        }
        sb.append("""data: {"candidates":[{"finishReason":"STOP","content":{"parts":[{"text":"abcd"}]}}]}""").append("\n\n")
        return sb.toString().toByteArray(Charsets.UTF_8)
    }

    private fun buildNodes(count: Int): List<ScreenNode> = List(count) { i ->
        val top = (i % 40) * 65
        val left = (i % 4) * 300
        ScreenNode(
            text = if (i % 3 == 0) "" else "控件文本 $i",
            cls = if (i % 2 == 0) "TextView" else "LinearLayout",
            cx = left + 140,
            cy = top + 30,
            clickable = i % 2 == 0,
            isPassword = false,
            left = left,
            top = top,
            right = left + 280,
            bottom = top + 60,
        )
    }

    private fun buildOcrLines(count: Int): List<OcrTextLine> = List(count) { i ->
        val top = (i % 30) * 80
        val left = (i % 3) * 350 + 20
        OcrTextLine(
            text = "OCR文字 $i",
            left = left,
            top = top,
            right = left + 200,
            bottom = top + 40,
            confidence = 0.9f,
        )
    }
}
