package com.zhuolin.yunkai.service.screen

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlin.math.abs
import kotlin.math.hypot

// Pure-JVM visual grounding parser, OCR snap re-verification, and red-box crop math.
internal data class GroundedElement(
    val type: String,
    val text: String,
    val x: Int,
    val y: Int,
    val w: Int = 0,
    val h: Int = 0,
    val verified: Boolean = false,
)

internal data class GroundedPage(val pageSummary: String, val items: List<GroundedElement>)

private val lenientJson = Json { ignoreUnknownKeys = true; isLenient = true }

internal fun extractElements(
    raw: String,
    scaledW: Int,
    scaledH: Int,
    physicalW: Int,
    physicalH: Int,
): GroundedPage? {
    if (scaledW <= 0 || scaledH <= 0 || physicalW <= 0 || physicalH <= 0) return null
    val arrStart = raw.indexOf('[')
    if (arrStart < 0) return null
    val arrEnd = raw.lastIndexOf(']')
    if (arrEnd <= arrStart) return null
    val arr = try {
        lenientJson.parseToJsonElement(raw.substring(arrStart, arrEnd + 1)) as? JsonArray ?: return null
    } catch (_: Exception) {
        return null
    }
    fun prim(v: JsonElement?): String? = (v as? JsonPrimitive)?.content
    fun num(v: JsonElement?): Double? = (v as? JsonPrimitive)?.content?.toDoubleOrNull()
    val items = arr.mapNotNull { el ->
        val o = el as? JsonObject ?: return@mapNotNull null
        val cx = num(o["x"]) ?: return@mapNotNull null
        val cy = num(o["y"]) ?: return@mapNotNull null
        if (!cx.isFinite() || !cy.isFinite() || cx < 0 || cy < 0 || cx >= scaledW || cy >= scaledH) {
            return@mapNotNull null
        }
        val sw = num(o["w"])?.takeIf { it.isFinite() && it > 0 } ?: 0.0
        val sh = num(o["h"])?.takeIf { it.isFinite() && it > 0 } ?: 0.0
        GroundedElement(
            type = prim(o["type"]) ?: "元素",
            text = (prim(o["text"]) ?: "").take(40),
            x = (cx * physicalW / scaledW).toInt(),
            y = (cy * physicalH / scaledH).toInt(),
            w = (sw * physicalW / scaledW).toInt(),
            h = (sh * physicalH / scaledH).toInt(),
        )
    }
    if (items.isEmpty()) return null
    return GroundedPage(raw.substringBefore('[').trim().take(150), items)
}

internal fun reverifyCandidatesWithOcr(
    items: List<GroundedElement>,
    ocrLines: List<OcrTextLine>,
    physicalW: Int,
    physicalH: Int,
): List<GroundedElement> {
    if (items.isEmpty() || ocrLines.isEmpty()) return items
    val maxDist = maxOf(120, physicalW / 6).toDouble()
    return items.map { item ->
        val needle = item.text.trim().lowercase().filter { !it.isWhitespace() }
        if (needle.isEmpty()) return@map item
        val match = ocrLines
            .filter { line ->
                val hay = line.text.trim().lowercase().filter { !it.isWhitespace() }
                hay.isNotEmpty() && (hay == needle || hay.contains(needle) || needle.contains(hay))
            }
            .minByOrNull { line -> hypot((line.cx - item.x).toDouble(), (line.cy - item.y).toDouble()) }
            ?: return@map item
        val dist = hypot((match.cx - item.x).toDouble(), (match.cy - item.y).toDouble())
        if (dist <= maxDist) {
            item.copy(
                x = match.cx.coerceIn(0, physicalW - 1),
                y = match.cy.coerceIn(0, physicalH - 1),
                w = if (item.w > 0) item.w else match.width,
                h = if (item.h > 0) item.h else match.height,
                verified = true,
            )
        } else {
            item
        }
    }
}

internal fun computeCropWindow(
    cx: Int,
    cy: Int,
    w: Int,
    h: Int,
    imgW: Int,
    imgH: Int,
): IntArray {
    val halfW = maxOf(180, w)
    val halfH = maxOf(140, h)
    val left = (cx - halfW).coerceIn(0, (imgW - 2).coerceAtLeast(0))
    val top = (cy - halfH).coerceIn(0, (imgH - 2).coerceAtLeast(0))
    val right = (cx + halfW).coerceIn(left + 1, imgW)
    val bottom = (cy + halfH).coerceIn(top + 1, imgH)
    return intArrayOf(left, top, right, bottom)
}

internal fun parseVerifyResponse(
    raw: String,
    cropLeft: Int,
    cropTop: Int,
    cropW: Int,
    cropH: Int,
    imgW: Int,
    imgH: Int,
    origX: Int = cropLeft + cropW / 2,
    origY: Int = cropTop + cropH / 2,
): Pair<Int, Int>? {
    if (cropW <= 0 || cropH <= 0 || imgW <= 0 || imgH <= 0) return null
    val start = raw.indexOf('{')
    val end = raw.lastIndexOf('}')
    if (start < 0 || end <= start) return null
    val obj = try {
        lenientJson.parseToJsonElement(raw.substring(start, end + 1)) as? JsonObject ?: return null
    } catch (_: Exception) {
        return null
    }
    val confirmed = (obj["confirmed"] as? JsonPrimitive)?.content?.toBooleanStrictOrNull()
    val rx = (obj["x"] as? JsonPrimitive)?.content?.toDoubleOrNull()
    val ry = (obj["y"] as? JsonPrimitive)?.content?.toDoubleOrNull()
    if (rx != null && ry != null && rx.isFinite() && ry.isFinite() && rx in 0.0..cropW.toDouble() && ry in 0.0..cropH.toDouble()) {
        val px = (cropLeft + rx).toInt().coerceIn(0, imgW - 1)
        val py = (cropTop + ry).toInt().coerceIn(0, imgH - 1)
        return px to py
    }
    if (confirmed == true) {
        return origX.coerceIn(0, imgW - 1) to origY.coerceIn(0, imgH - 1)
    }
    return null
}

internal fun pickCandidateForHint(items: List<GroundedElement>, hint: String): Int {
    val clean = hint.trim().lowercase().filter { !it.isWhitespace() }
    if (clean.isEmpty()) return -1
    var bestIdx = -1
    var bestScore = -1
    for (i in items.indices) {
        val item = items[i]
        val label = item.text.trim().lowercase().filter { !it.isWhitespace() }
        val score = when {
            label == clean -> 3
            label.isNotEmpty() && (label.contains(clean) || clean.contains(label)) -> 2
            abs(label.length - clean.length) <= 4 && label.any { it in clean } -> 1
            else -> 0
        }
        if (score > bestScore) {
            bestScore = score
            bestIdx = i
        }
    }
    return if (bestScore > 0) bestIdx else -1
}
