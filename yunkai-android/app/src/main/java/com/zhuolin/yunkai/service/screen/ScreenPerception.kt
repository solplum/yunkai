package com.zhuolin.yunkai.service.screen

import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import kotlin.math.abs

// Pure-JVM perception helpers: lightweight luma grid, black-frame check, and OCR/A11y spatial merging.
internal object FrameGrid {
    const val GRID_W = 12
    const val GRID_H = 24
    private const val CELL_SAMPLES = 4
    private const val CELL_DELTA = 16
    private const val MIN_CELLS = 3
    private const val PAGE_SHARE = 0.25
    private const val BLACK_SAMPLES = 24
    private const val BLACK_LEVEL = 24

    fun lumaGrid(width: Int, height: Int, pixel: (Int, Int) -> Int): IntArray {
        val out = IntArray(GRID_W * GRID_H)
        val cw = width / GRID_W
        val ch = height / GRID_H
        if (cw <= 0 || ch <= 0) return out
        for (gy in 0 until GRID_H) {
            for (gx in 0 until GRID_W) {
                var sum = 0L
                for (sy in 0 until CELL_SAMPLES) {
                    for (sx in 0 until CELL_SAMPLES) {
                        val px = gx * cw + sx * cw / CELL_SAMPLES
                        val py = gy * ch + sy * ch / CELL_SAMPLES
                        sum += luma(pixel(px, py))
                    }
                }
                out[gy * GRID_W + gx] = (sum / (CELL_SAMPLES * CELL_SAMPLES)).toInt()
            }
        }
        return out
    }

    fun differs(a: IntArray?, b: IntArray?): Boolean {
        if (a == null || b == null || a.size != b.size) return false
        return a.indices.count { abs(a[it] - b[it]) > CELL_DELTA } >= MIN_CELLS
    }

    fun pageChanged(a: IntArray?, b: IntArray?): Boolean {
        if (a == null || b == null || a.size != b.size) return false
        return a.indices.count { abs(a[it] - b[it]) > CELL_DELTA } >= a.size * PAGE_SHARE
    }

    fun isMostlyBlack(width: Int, height: Int, pixel: (Int, Int) -> Int): Boolean =
        isMostlyBlack(width, height, null, pixel)

    fun isMostlyBlack(
        width: Int,
        height: Int,
        ignoreRect: IntArray?,
        pixel: (Int, Int) -> Int,
    ): Boolean {
        if (width <= 1 || height <= 1) return false
        val minX = (width / 20).coerceIn(0, width - 1)
        val maxX = (width - 1 - minX).coerceAtLeast(minX)
        val minY = (height * 8 / 100).coerceIn(0, height - 1)
        val maxY = (height * 92 / 100).coerceIn(minY, height - 1)
        val hasIgnore = ignoreRect != null && ignoreRect.size == 4
        var dark = 0
        var checked = 0
        for (gy in 0 until BLACK_SAMPLES) {
            for (gx in 0 until BLACK_SAMPLES) {
                val x = minX + gx * (maxX - minX) / (BLACK_SAMPLES - 1)
                val y = minY + gy * (maxY - minY) / (BLACK_SAMPLES - 1)
                if (hasIgnore && x in ignoreRect[0]..ignoreRect[2] && y in ignoreRect[1]..ignoreRect[3]) {
                    continue
                }
                checked++
                val p = pixel(x, y)
                val r = p shr 16 and 0xff
                val g = p shr 8 and 0xff
                val b = p and 0xff
                if (r <= BLACK_LEVEL && g <= BLACK_LEVEL && b <= BLACK_LEVEL) dark++
            }
        }
        return checked > 0 && dark * 1000 >= checked * 990
    }

    private fun luma(p: Int): Int =
        ((p shr 16 and 0xff) * 3 + (p shr 8 and 0xff) * 6 + (p and 0xff)) / 10
}

internal data class OcrTextLine(
    val text: String,
    val left: Int,
    val top: Int,
    val right: Int,
    val bottom: Int,
    val confidence: Float? = null,
) {
    val cx: Int get() = (left + right) / 2
    val cy: Int get() = (top + bottom) / 2
    val width: Int get() = (right - left).coerceAtLeast(0)
    val height: Int get() = (bottom - top).coerceAtLeast(0)
    val area: Long get() = width.toLong() * height.toLong()
}

internal object OcrSpatialMerger {
    private const val CONTAINER_MAX_SHARE = 0.65
    private const val OVERLAP_IOU = 0.55

    fun dedupeOcrLines(lines: List<OcrTextLine>): List<OcrTextLine> {
        val sorted = lines
            .mapNotNull { line ->
                val clean = line.text.trim()
                if (clean.isEmpty() || line.width <= 0 || line.height <= 0) null
                else line.copy(text = clean)
            }
            .sortedWith(compareBy<OcrTextLine>({ it.top }, { it.left }))
        val kept = mutableListOf<OcrTextLine>()
        for (cand in sorted) {
            val dupIdx = kept.indexOfFirst { existing ->
                val sameRegion = iou(existing, cand) >= OVERLAP_IOU ||
                    (containsCenter(existing, cand) && containsCenter(cand, existing))
                sameRegion && textSimilar(existing.text, cand.text)
            }
            if (dupIdx < 0) {
                kept.add(cand)
            } else if (preferCandidate(kept[dupIdx], cand)) {
                kept[dupIdx] = cand
            }
        }
        return kept
    }

    fun mergeWithContainers(
        a11yNodes: List<ScreenNode>,
        ocrLines: List<OcrTextLine>,
        screenW: Int,
        screenH: Int,
    ): List<ScreenNode> {
        val merged = a11yNodes.toMutableList()
        val deduped = dedupeOcrLines(ocrLines)
        val screenArea = if (screenW > 0 && screenH > 0) screenW.toLong() * screenH.toLong() else Long.MAX_VALUE
        val maxContainerArea = if (screenArea == Long.MAX_VALUE) Long.MAX_VALUE else (screenArea * CONTAINER_MAX_SHARE).toLong()

        val synthetic = mutableListOf<ScreenNode>()
        for (line in deduped) {
            if (insidePasswordNode(line, a11yNodes)) continue
            if (overlapsReadableA11y(line, merged)) continue
            val containerIdx = findBestContainerIndex(line, merged, maxContainerArea)
            if (containerIdx >= 0) {
                val c = merged[containerIdx]
                merged[containerIdx] = c.copy(text = appendUniqueText(c.text, line.text))
            } else {
                synthetic.add(
                    ScreenNode(
                        text = line.text.take(80),
                        cls = "OcrText",
                        cx = line.cx,
                        cy = line.cy,
                        clickable = true,
                        isPassword = false,
                        left = line.left,
                        top = line.top,
                        right = line.right,
                        bottom = line.bottom,
                    ),
                )
            }
        }
        return (merged + synthetic).sortedWith(compareBy<ScreenNode>({ it.cy }, { it.cx }))
    }

    fun needsOcrFallback(nodes: List<ScreenNode>, screenH: Int = 0): Boolean {
        val textCount = nodes.count { it.text.isNotEmpty() }
        val blindInteractive = nodes.count { c ->
            (c.clickable || c.editable) &&
                c.text.isEmpty() &&
                !c.isPassword &&
                nodes.none { child ->
                    child !== c &&
                        child.text.isNotEmpty() &&
                        child.cx in c.left..c.right &&
                        child.cy in c.top..c.bottom
                }
        }
        if (textCount < ScreenFormat.MIN_TEXT_NODES || blindInteractive >= 3) return true
        val effectiveH = if (screenH > 0) screenH else (nodes.maxOfOrNull { it.bottom } ?: 0)
        if (effectiveH >= 600) {
            val bandTop = effectiveH / 4
            val bandBottom = (effectiveH * 4) / 5
            val contentBandTexts = nodes.count {
                it.text.isNotEmpty() &&
                    !it.isPassword &&
                    it.cy in bandTop..bandBottom &&
                    nodeHeight(it) < effectiveH / 2
            }
            if (contentBandTexts < 2) return true
        }
        return false
    }

    fun ocrSummarySufficient(
        merged: List<ScreenNode>,
        ocrLines: List<OcrTextLine> = emptyList(),
        screenH: Int = 0,
    ): Boolean {
        if (ocrLines.isEmpty() || merged.count { it.text.isNotEmpty() } < 3) return false
        if (screenH >= 600) {
            val bandTop = screenH / 4
            val bandBottom = (screenH * 4) / 5
            val contentTexts = merged.count {
                it.text.isNotEmpty() &&
                    !it.isPassword &&
                    it.cy in bandTop..bandBottom &&
                    nodeHeight(it) < screenH / 2
            }
            if (contentTexts < 2) return false
        }
        return true
    }

    fun secureScreenJson(pkg: String, reason: String): String = buildJsonObject {
        put("error", "页面受防截屏保护 (FLAG_SECURE)，请用户在手机上亲自查看与操作")
        put("secure_screen", true)
        put("requires_human_takeover", true)
        put("pkg", pkg)
        put("reason", reason)
    }.toString()

    private fun insidePasswordNode(line: OcrTextLine, nodes: List<ScreenNode>): Boolean =
        nodes.any { node ->
            node.isPassword &&
                nodeWidth(node) > 0 &&
                nodeHeight(node) > 0 &&
                line.left < node.right &&
                line.right > node.left &&
                line.top < node.bottom &&
                line.bottom > node.top
        }

    private fun overlapsReadableA11y(line: OcrTextLine, nodes: List<ScreenNode>): Boolean =
        nodes.any { node ->
            if (node.isPassword || node.text.isEmpty()) return@any false
            val insideNode = line.cx in node.left..node.right && line.cy in node.top..node.bottom
            val smallBox = nodeWidth(node) > 0 && nodeHeight(node) > 0 &&
                iouRect(node.left, node.top, node.right, node.bottom, line.left, line.top, line.right, line.bottom) >= 0.45
            (insideNode || smallBox) && textSimilar(node.text, line.text)
        }

    private fun findBestContainerIndex(
        line: OcrTextLine,
        nodes: List<ScreenNode>,
        maxContainerArea: Long,
    ): Int {
        var bestIdx = -1
        var bestArea = Long.MAX_VALUE
        for (i in nodes.indices) {
            val node = nodes[i]
            if (node.isPassword || !(node.clickable || node.editable)) continue
            val w = nodeWidth(node)
            val h = nodeHeight(node)
            if (w <= 0 || h <= 0) continue
            val area = w.toLong() * h.toLong()
            if (area > maxContainerArea) continue
            if (line.cx in node.left..node.right && line.cy in node.top..node.bottom && area < bestArea) {
                bestArea = area
                bestIdx = i
            }
        }
        return bestIdx
    }

    private fun appendUniqueText(existing: String, addition: String): String {
        val cleanAdd = addition.trim()
        if (cleanAdd.isEmpty()) return existing
        if (existing.isEmpty()) return cleanAdd.take(80)
        if (textSimilar(existing, cleanAdd)) return existing
        return "$existing $cleanAdd".take(80)
    }

    private fun nodeWidth(n: ScreenNode): Int = (n.right - n.left).coerceAtLeast(0)
    private fun nodeHeight(n: ScreenNode): Int = (n.bottom - n.top).coerceAtLeast(0)

    private fun preferCandidate(cur: OcrTextLine, cand: OcrTextLine): Boolean {
        val curCjk = hasCjk(cur.text)
        val candCjk = hasCjk(cand.text)
        if (candCjk != curCjk) return candCjk
        val curScore = (cur.confidence ?: 0f) + cur.text.length * 0.01f
        val candScore = (cand.confidence ?: 0f) + cand.text.length * 0.01f
        return candScore > curScore
    }

    private fun hasCjk(text: String): Boolean = text.any { it.code in 0x4E00..0x9FFF }

    private fun containsCenter(outer: OcrTextLine, inner: OcrTextLine): Boolean =
        inner.cx in outer.left..outer.right && inner.cy in outer.top..outer.bottom

    private fun textSimilar(a: String, b: String): Boolean {
        val na = normalize(a)
        val nb = normalize(b)
        if (na.isEmpty() || nb.isEmpty()) return false
        return na == nb || na.contains(nb) || nb.contains(na)
    }

    private fun normalize(s: String): String =
        s.lowercase().filter { !it.isWhitespace() && it != '·' && it != '|' }

    private fun iou(a: OcrTextLine, b: OcrTextLine): Double =
        iouRect(a.left, a.top, a.right, a.bottom, b.left, b.top, b.right, b.bottom)

    internal fun iouRect(
        al: Int, at: Int, ar: Int, ab: Int,
        bl: Int, bt: Int, br: Int, bb: Int,
    ): Double {
        if (ar <= al || ab <= at || br <= bl || bb <= bt || ar <= bl || br <= al || ab <= bt || bb <= at) return 0.0
        val il = maxOf(al, bl)
        val it = maxOf(at, bt)
        val ir = minOf(ar, br)
        val ib = minOf(ab, bb)
        val inter = (ir.toDouble() - il.toDouble()) * (ib.toDouble() - it.toDouble())
        val areaA = (ar.toDouble() - al.toDouble()) * (ab.toDouble() - at.toDouble())
        val areaB = (br.toDouble() - bl.toDouble()) * (bb.toDouble() - bt.toDouble())
        val union = areaA + areaB - inter
        return if (union <= 0.0) 0.0 else inter / union
    }
}
