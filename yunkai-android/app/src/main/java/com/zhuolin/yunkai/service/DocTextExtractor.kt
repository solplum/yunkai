package com.zhuolin.yunkai.service

import java.io.ByteArrayInputStream
import java.util.TreeMap
import java.util.zip.ZipInputStream

// 二期文档文本抽取（纯端上）：
// docx/xlsx 走单遍 zip 解压 + 线性 XML 标签扫描（零回溯正则、零重复解压）；
// PDF（文字型）走 PdfBox-Android（仅 Android）。
object DocTextExtractor {

    fun extract(fileName: String, bytes: ByteArray): String {
        val lower = fileName.lowercase()
        return when {
            lower.endsWith(".docx") -> extractDocx(bytes)
            lower.endsWith(".xlsx") -> extractXlsx(bytes)
            lower.endsWith(".pdf") -> extractPdf(bytes)
            else -> String(bytes, Charsets.UTF_8)
        }
    }

    private fun readZipEntry(bytes: ByteArray, entryName: String): String? {
        ZipInputStream(ByteArrayInputStream(bytes)).use { zin ->
            var e = zin.nextEntry
            while (e != null) {
                if (e.name == entryName) return zin.readBytes().toString(Charsets.UTF_8)
                e = zin.nextEntry
            }
        }
        return null
    }

    private fun unescape(s: String): String {
        val ampIdx = s.indexOf('&')
        if (ampIdx < 0) return s
        val n = s.length
        val sb = StringBuilder(n)
        sb.append(s, 0, ampIdx)
        var i = ampIdx
        while (i < n) {
            val c = s[i]
            if (c == '&') {
                val rem = n - i
                when {
                    rem >= 4 && s.startsWith("&lt;", i) -> { sb.append('<'); i += 4 }
                    rem >= 4 && s.startsWith("&gt;", i) -> { sb.append('>'); i += 4 }
                    rem >= 6 && s.startsWith("&quot;", i) -> { sb.append('"'); i += 6 }
                    rem >= 6 && s.startsWith("&apos;", i) -> { sb.append('\''); i += 6 }
                    rem >= 5 && s.startsWith("&amp;", i) -> { sb.append('&'); i += 5 }
                    else -> { sb.append('&'); i++ }
                }
            } else {
                sb.append(c)
                i++
            }
        }
        return sb.toString()
    }

    // Iterates <tag ...>...</tag> blocks inside xml[rangeStart, rangeEnd) without backtracking regex.
    // Self-closing <tag .../> elements are skipped cleanly.
    private inline fun forEachTagBlock(
        xml: String,
        rangeStart: Int,
        rangeEnd: Int,
        tagName: String,
        action: (attrStart: Int, attrEnd: Int, bodyStart: Int, bodyEnd: Int) -> Unit,
    ) {
        val openNeedle = "<$tagName"
        val closeNeedle = "</$tagName>"
        val openLen = openNeedle.length
        var pos = rangeStart
        while (pos < rangeEnd) {
            val start = xml.indexOf(openNeedle, pos)
            if (start < 0 || start >= rangeEnd) break
            val afterIdx = start + openLen
            if (afterIdx >= rangeEnd) break
            val after = xml[afterIdx]
            if (after != '>' && after != '/' && !after.isWhitespace()) {
                pos = afterIdx
                continue
            }
            val gt = xml.indexOf('>', afterIdx)
            if (gt < 0 || gt >= rangeEnd) break
            if (xml[gt - 1] == '/') {
                pos = gt + 1
                continue
            }
            val closeStart = xml.indexOf(closeNeedle, gt + 1)
            if (closeStart < 0 || closeStart > rangeEnd) break
            action(afterIdx, gt, gt + 1, closeStart)
            pos = closeStart + closeNeedle.length
        }
    }

    private fun extractTypeAttr(xml: String, attrStart: Int, attrEnd: Int): String {
        val key = "t=\""
        var pos = attrStart
        while (pos < attrEnd) {
            val idx = xml.indexOf(key, pos)
            if (idx < 0 || idx >= attrEnd) return ""
            if (idx == attrStart || xml[idx - 1].isWhitespace()) {
                val valStart = idx + key.length
                val valEnd = xml.indexOf('"', valStart)
                return if (valEnd in valStart..attrEnd) xml.substring(valStart, valEnd) else ""
            }
            pos = idx + key.length
        }
        return ""
    }

    private fun appendInnerTagsText(xml: String, bodyStart: Int, bodyEnd: Int, tagName: String, out: StringBuilder) {
        forEachTagBlock(xml, bodyStart, bodyEnd, tagName) { _, _, tStart, tEnd ->
            if (tEnd > tStart) {
                val slice = xml.substring(tStart, tEnd)
                out.append(unescape(slice))
            }
        }
    }

    // ── docx：word/document.xml 里按段落 <w:p> 切，抽段内全部 <w:t> 文本 ──
    fun extractDocx(bytes: ByteArray): String {
        val xml = readZipEntry(bytes, "word/document.xml")
            ?: throw Exception("docx 结构异常：缺少 word/document.xml")
        val sb = StringBuilder(minOf(xml.length, 65_536))
        forEachTagBlock(xml, 0, xml.length, "w:p") { _, _, bodyStart, bodyEnd ->
            appendInnerTagsText(xml, bodyStart, bodyEnd, "w:t", sb)
            sb.append('\n')
        }
        return sb.toString().trim()
    }

    // ── xlsx：单遍 ZIP 解压读 sharedStrings + 全部 sheet，线性 XML 扫描按行拼 ──
    fun extractXlsx(bytes: ByteArray): String {
        var ssXml: String? = null
        val sheets = TreeMap<String, String>()
        ZipInputStream(ByteArrayInputStream(bytes)).use { zin ->
            var e = zin.nextEntry
            while (e != null) {
                val name = e.name
                if (name == "xl/sharedStrings.xml") {
                    ssXml = zin.readBytes().toString(Charsets.UTF_8)
                } else if (name.startsWith("xl/worksheets/sheet") && name.endsWith(".xml")) {
                    sheets[name] = zin.readBytes().toString(Charsets.UTF_8)
                }
                e = zin.nextEntry
            }
        }
        if (sheets.isEmpty()) throw Exception("xlsx 结构异常：缺少工作表")

        val shared = ArrayList<String>()
        val ss = ssXml
        if (ss != null) {
            val cellBuf = StringBuilder()
            forEachTagBlock(ss, 0, ss.length, "si") { _, _, siStart, siEnd ->
                cellBuf.setLength(0)
                appendInnerTagsText(ss, siStart, siEnd, "t", cellBuf)
                shared.add(cellBuf.toString())
            }
        }

        val sb = StringBuilder()
        val cellBuf = StringBuilder()
        var sheetIdx = 0
        for ((_, sheetXml) in sheets) {
            sheetIdx++
            sb.append("【工作表").append(sheetIdx).append("】\n")
            forEachTagBlock(sheetXml, 0, sheetXml.length, "row") { _, _, rowStart, rowEnd ->
                var colCount = 0
                forEachTagBlock(sheetXml, rowStart, rowEnd, "c") { attrStart, attrEnd, cStart, cEnd ->
                    val t = extractTypeAttr(sheetXml, attrStart, attrEnd)
                    cellBuf.setLength(0)
                    when (t) {
                        "s" -> {
                            forEachTagBlock(sheetXml, cStart, cEnd, "v") { _, _, vStart, vEnd ->
                                val idx = sheetXml.substring(vStart, vEnd).trim().toIntOrNull()
                                if (idx != null && idx in shared.indices) cellBuf.append(shared[idx])
                            }
                        }
                        "inlineStr" -> {
                            var foundIs = false
                            forEachTagBlock(sheetXml, cStart, cEnd, "is") { _, _, isStart, isEnd ->
                                foundIs = true
                                appendInnerTagsText(sheetXml, isStart, isEnd, "t", cellBuf)
                            }
                            if (!foundIs) appendInnerTagsText(sheetXml, cStart, cEnd, "t", cellBuf)
                        }
                        else -> {
                            forEachTagBlock(sheetXml, cStart, cEnd, "v") { _, _, vStart, vEnd ->
                                val raw = sheetXml.substring(vStart, vEnd).trim()
                                if (raw.isNotEmpty()) cellBuf.append(unescape(raw))
                            }
                        }
                    }
                    if (cellBuf.isNotEmpty()) {
                        if (colCount > 0) sb.append('\t')
                        sb.append(cellBuf)
                        colCount++
                    }
                }
                if (colCount > 0) sb.append('\n')
            }
            sb.append('\n')
        }
        return sb.toString().trim()
    }

    // ── PDF（文字型）：PdfBox-Android 抽文本；扫描件无文字层时返回空 → 调用方提示 ──
    fun extractPdf(bytes: ByteArray): String {
        val doc = com.tom_roush.pdfbox.pdmodel.PDDocument.load(bytes)
        try {
            val stripper = com.tom_roush.pdfbox.text.PDFTextStripper()
            return stripper.getText(doc).trim()
        } finally {
            doc.close()
        }
    }
}
