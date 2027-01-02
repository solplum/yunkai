package com.zhuolin.yunkai.ui.theme

import androidx.compose.animation.core.CubicBezierEasing
import androidx.compose.animation.core.spring
import androidx.compose.runtime.Immutable
import androidx.compose.runtime.compositionLocalOf
import androidx.compose.ui.graphics.Color
import kotlin.math.abs

// Architectural monochrome matte color tokens + optional declarative background layer
@Immutable
data class GlassScheme(
    val id: String = DEFAULT_THEME_ID,
    val isDark: Boolean,
    val paperBase: Color,
    val glassBg: Color,
    val glassBgStrong: Color,
    val glassRail: Color,
    val glassBorder: Color,
    val glassBorderTop: Color,
    val glassBorderSubtle: Color,
    val textHi: Color,
    val textMid: Color,
    val textLow: Color,
    val accent: Color,
    val onAccent: Color,
    val accentSoft: Color,
    val bubbleUserTop: Color,
    val bubbleUser: Color,
    val onBubbleUser: Color,
    val codeBg: Color,
    val codeText: Color,
    val inlineCodeText: Color,
    val okAccent: Color,
    val warnAccent: Color,
    val errorAccent: Color,
    val bgLayerKind: String = BG_LAYER_SOLID,
    val bgLayerSecondary: Color = Color.Transparent,
    val bgLayerOpacity: Float = 0f,
)

const val DEFAULT_THEME_ID = "default"
const val BG_LAYER_SOLID = "solid"
const val BG_LAYER_SUBTLE_GRADIENT = "subtle_gradient"
const val BG_LAYER_AMBIENT_GLOW = "ambient_glow"

// Built-in architectural Light base ("高级白")
val LightGlass = GlassScheme(
    id = DEFAULT_THEME_ID,
    isDark = false,
    paperBase = Color(0xFFFAFAFA),
    glassBg = Color(0xFFFFFFFF),
    glassBgStrong = Color(0xFFFFFFFF),
    glassRail = Color(0x1718181B),
    glassBorder = Color(0x1718181B),
    glassBorderTop = Color(0x2418181B),
    glassBorderSubtle = Color(0x0F18181B),
    textHi = Color(0xFF18181B),
    textMid = Color(0xFF52525B),
    textLow = Color(0xFF71717A),
    accent = Color(0xFF18181B),
    onAccent = Color(0xFFFAFAFA),
    accentSoft = Color(0x1218181B),
    bubbleUserTop = Color(0xFFF1F1F4),
    bubbleUser = Color(0xFFF1F1F4),
    onBubbleUser = Color(0xFF18181B),
    codeBg = Color(0xFF141417),
    codeText = Color(0xFFF4F4F6),
    inlineCodeText = Color(0xFF18181B),
    okAccent = Color(0xFF15803D),
    warnAccent = Color(0xFFB45309),
    errorAccent = Color(0xFFDC2626),
)

// Built-in architectural Dark base ("高级黑")
val DarkGlass = GlassScheme(
    id = DEFAULT_THEME_ID,
    isDark = true,
    paperBase = Color(0xFF0B0B0D),
    glassBg = Color(0xFF151518),
    glassBgStrong = Color(0xFF1E1E22),
    glassRail = Color(0x1FFAFAFA),
    glassBorder = Color(0x1AFAFAFA),
    glassBorderTop = Color(0x29FAFAFA),
    glassBorderSubtle = Color(0x12FAFAFA),
    textHi = Color(0xFFFAFAFA),
    textMid = Color(0xFFA1A1AA),
    textLow = Color(0xFF8B8B94),
    accent = Color(0xFFFAFAFA),
    onAccent = Color(0xFF0B0B0D),
    accentSoft = Color(0x17FAFAFA),
    bubbleUserTop = Color(0xFF1C1C21),
    bubbleUser = Color(0xFF1C1C21),
    onBubbleUser = Color(0xFFFAFAFA),
    codeBg = Color(0xFF111114),
    codeText = Color(0xFFF4F4F6),
    inlineCodeText = Color(0xFFE4E4E7),
    okAccent = Color(0xFF34D399),
    warnAccent = Color(0xFFFBBF24),
    errorAccent = Color(0xFFF87171),
)

fun panelScrimAlpha(level: String): Float = when (level) {
    "solid" -> 0.94f
    "soft" -> 0.72f
    else -> 0f
}

fun resolveGlassScheme(
    isDark: Boolean,
    activeThemeId: String = DEFAULT_THEME_ID,
    customThemes: List<ThemeSpec> = emptyList(),
): GlassScheme {
    if (activeThemeId != DEFAULT_THEME_ID) {
        val custom = customThemes.firstOrNull { it.id == activeThemeId }
        if (custom != null) return deriveGlassScheme(custom).scheme
    }
    return if (isDark) DarkGlass else LightGlass
}

val LocalGlassScheme = compositionLocalOf { LightGlass }

// Pure rubber-band over-drag resistance shared with HarmonyOS ThemeTokens.ets
fun rubberBand(value: Float, min: Float, max: Float, limit: Float = 28f): Float {
    if (value in min..max) return value
    val edge = if (value < min) min else max
    val excess = (value - edge) * 0.35f
    return edge + excess / (1f + abs(excess) / limit)
}

object GlassTokens {
    const val BLUR_CARD_DP = 24
    const val BLUR_DOCK_DP = 28
    const val R_CARD = 20
    const val R_BUBBLE = 20
    const val R_TIGHT = 5
    const val BORDER_W = 0.75f
    const val RISE_MS = 640

    const val MS_PRESS = 50
    const val MS_RETURN = 140
    const val MS_SUBTLE = 140
    const val MS_STD = 210
    const val MS_EMPH = 260
    const val MS_SPRING = 360

    val EASE = CubicBezierEasing(0.16f, 1f, 0.3f, 1f)
    val EASE_PRESS = CubicBezierEasing(0.2f, 0.8f, 0.2f, 1f)
    val EASE_SPRING = CubicBezierEasing(0.3f, 1.45f, 0.5f, 1f)

    fun <T> crystalSpring() = spring<T>(dampingRatio = 0.78f, stiffness = 460f)
    fun <T> fluidSpring() = spring<T>(dampingRatio = 0.74f, stiffness = 340f)
}
