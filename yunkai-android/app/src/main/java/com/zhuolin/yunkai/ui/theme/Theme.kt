package com.zhuolin.yunkai.ui.theme

import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.material3.LocalContentColor
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Typography
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.remember
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.Font
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.sp
import com.zhuolin.yunkai.R
import com.zhuolin.yunkai.store.ConfigStore

// Legacy token bridge mapped to LocalGlassScheme.current so all screens hot-switch cleanly
val PaperBg: Color @Composable get() = LocalGlassScheme.current.paperBase
val WarmOrange: Color @Composable get() = LocalGlassScheme.current.accent
val WarmOrangeDeep: Color @Composable get() = LocalGlassScheme.current.accent
val TextDark: Color @Composable get() = LocalGlassScheme.current.textHi
val TextMuted: Color @Composable get() = LocalGlassScheme.current.textMid
val TextFaint: Color @Composable get() = LocalGlassScheme.current.textLow
val CardGlass: Color @Composable get() = LocalGlassScheme.current.glassBg
val CardBorder: Color @Composable get() = LocalGlassScheme.current.glassBorder
val TopBarGlass: Color @Composable get() = LocalGlassScheme.current.glassBgStrong
val UserBubble: Color @Composable get() = LocalGlassScheme.current.bubbleUser
val ErrorRed: Color @Composable get() = LocalGlassScheme.current.errorAccent

val SoraFontFamily = FontFamily(
    Font(R.font.sora, FontWeight.Light),
    Font(R.font.sora, FontWeight.Normal),
    Font(R.font.sora, FontWeight.Medium),
    Font(R.font.sora, FontWeight.Bold),
)

@Composable
fun YunkaiTheme(
    darkTheme: Boolean = isSystemInDarkTheme(),
    activeThemeId: String = DEFAULT_THEME_ID,
    customThemes: List<ThemeSpec> = emptyList(),
    reduceMotion: String = ConfigStore.REDUCE_MOTION_SYSTEM,
    content: @Composable () -> Unit,
) {
    val glass = remember(darkTheme, activeThemeId, customThemes) {
        resolveGlassScheme(darkTheme, activeThemeId, customThemes)
    }
    val reducedMotion = rememberReducedMotion(reduceMotion)
    // Key MaterialTheme schemes on resolved glass so custom theme edits immediately recompose
    val colors = remember(glass) {
        val base = if (glass.isDark) darkColorScheme() else lightColorScheme()
        base.copy(
            primary = glass.accent,
            onPrimary = glass.onAccent,
            secondary = glass.accent,
            onSecondary = glass.onAccent,
            background = glass.paperBase,
            onBackground = glass.textHi,
            surface = glass.paperBase,
            onSurface = glass.textHi,
            surfaceVariant = glass.glassBg,
            onSurfaceVariant = glass.textMid,
            outline = glass.glassBorder,
            outlineVariant = glass.glassBorderSubtle,
            error = glass.errorAccent,
        )
    }
    // Leave TextStyle color unspecified so Material 3 LocalContentColor governs Buttons, TextButtons, and placeholders
    val typography = remember(glass) {
        Typography(
            titleLarge = TextStyle(
                fontFamily = SoraFontFamily,
                fontSize = 24.sp,
                fontWeight = FontWeight.Bold,
                letterSpacing = (-0.5).sp,
            ),
            titleMedium = TextStyle(
                fontFamily = SoraFontFamily,
                fontSize = 19.sp,
                fontWeight = FontWeight.Medium,
                letterSpacing = (-0.3).sp,
            ),
            bodyLarge = TextStyle(
                fontFamily = SoraFontFamily,
                fontSize = 15.sp,
            ),
            bodyMedium = TextStyle(
                fontFamily = SoraFontFamily,
                fontSize = 14.sp,
            ),
            bodySmall = TextStyle(
                fontFamily = SoraFontFamily,
                fontSize = 12.sp,
                fontFeatureSettings = "tnum",
            ),
            labelSmall = TextStyle(
                fontFamily = SoraFontFamily,
                fontSize = 11.sp,
                fontFeatureSettings = "tnum",
            ),
        )
    }
    CompositionLocalProvider(
        LocalGlassScheme provides glass,
        LocalReducedMotion provides reducedMotion,
    ) {
        MaterialTheme(colorScheme = colors, typography = typography) {
            CompositionLocalProvider(LocalContentColor provides glass.textHi, content = content)
        }
    }
}
