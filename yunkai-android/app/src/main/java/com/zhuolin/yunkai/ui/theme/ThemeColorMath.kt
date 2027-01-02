package com.zhuolin.yunkai.ui.theme

import androidx.compose.ui.graphics.Color
import kotlin.math.max
import kotlin.math.min
import kotlin.math.pow
import kotlin.math.roundToInt

// Pure Kotlin WCAG 2.1 luminance, contrast, and hex utilities (JVM unit-test safe).

/** Parses `#RGB`, `#RRGGBB`, or `#AARRGGBB` into a Compose [Color]; null on malformed input. */
fun parseHexColor(raw: String): Color? {
    val hex = raw.trim().removePrefix("#")
    val expanded = when (hex.length) {
        3 -> buildString {
            append("FF")
            for (ch in hex) {
                append(ch)
                append(ch)
            }
        }
        6 -> "FF$hex"
        8 -> hex
        else -> return null
    }
    val argb = expanded.toLongOrNull(16) ?: return null
    val a = ((argb shr 24) and 0xFF).toInt() / 255f
    val r = ((argb shr 16) and 0xFF).toInt() / 255f
    val g = ((argb shr 8) and 0xFF).toInt() / 255f
    val b = (argb and 0xFF).toInt() / 255f
    return Color(r, g, b, a)
}

fun toHexString(color: Color, includeAlpha: Boolean = false): String {
    val a = (color.alpha.coerceIn(0f, 1f) * 255f).roundToInt()
    val r = (color.red.coerceIn(0f, 1f) * 255f).roundToInt()
    val g = (color.green.coerceIn(0f, 1f) * 255f).roundToInt()
    val b = (color.blue.coerceIn(0f, 1f) * 255f).roundToInt()
    return if (includeAlpha) "#%02X%02X%02X%02X".format(a, r, g, b) else "#%02X%02X%02X".format(r, g, b)
}

private fun linearizeChannel(v: Float): Double {
    val c = v.toDouble().coerceIn(0.0, 1.0)
    return if (c <= 0.04045) c / 12.92 else ((c + 0.055) / 1.055).pow(2.4)
}

fun relativeLuminance(color: Color): Double =
    0.2126 * linearizeChannel(color.red) +
        0.7152 * linearizeChannel(color.green) +
        0.0722 * linearizeChannel(color.blue)

fun contrastRatio(a: Color, b: Color): Double {
    val la = relativeLuminance(a)
    val lb = relativeLuminance(b)
    return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
}

fun mixColor(base: Color, overlay: Color, fraction: Float): Color {
    val t = fraction.coerceIn(0f, 1f)
    return Color(
        red = base.red + (overlay.red - base.red) * t,
        green = base.green + (overlay.green - base.green) * t,
        blue = base.blue + (overlay.blue - base.blue) * t,
        alpha = base.alpha + (overlay.alpha - base.alpha) * t,
    )
}

internal fun flattenOver(fg: Color, bg: Color): Color {
    val a = fg.alpha.coerceIn(0f, 1f)
    return Color(
        red = fg.red * a + bg.red * (1f - a),
        green = fg.green * a + bg.green * (1f - a),
        blue = fg.blue * a + bg.blue * (1f - a),
        alpha = 1f,
    )
}

/** 16-step binary-search blend toward pure ink/paper until contrast >= [minRatio]. */
fun ensureContrast(
    fg: Color,
    bg: Color,
    minRatio: Double,
    preferLight: Boolean,
): Pair<Color, Boolean> {
    val flatBg = flattenOver(bg, Color.Black)
    val flatFg = flattenOver(fg, flatBg)
    if (contrastRatio(flatFg, flatBg) >= minRatio) return flatFg to false
    val lightTarget = Color(0xFFFAFAFA)
    val darkTarget = Color(0xFF09090B)
    val primaryTarget = if (preferLight) lightTarget else darkTarget
    val fallbackTarget = if (preferLight) darkTarget else lightTarget
    val chosen = if (contrastRatio(primaryTarget, flatBg) >= contrastRatio(fallbackTarget, flatBg)) {
        primaryTarget
    } else {
        fallbackTarget
    }
    var lo = 0f
    var hi = 1f
    for (step in 0 until 16) {
        val mid = (lo + hi) * 0.5f
        val candidate = mixColor(flatFg, chosen, mid)
        if (contrastRatio(candidate, flatBg) >= minRatio) hi = mid else lo = mid
    }
    return mixColor(flatFg, chosen, hi) to true
}
