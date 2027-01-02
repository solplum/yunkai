package com.zhuolin.yunkai.ui.theme

import androidx.compose.ui.graphics.Color
import kotlinx.serialization.Serializable
import kotlinx.serialization.builtins.ListSerializer
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.doubleOrNull
import kotlinx.serialization.json.jsonObject
import kotlin.math.min
import kotlin.math.roundToInt

// Pure Kotlin declarative theme schema, JSONC stripper, and WCAG 2.1 auto-repair engine.
// Avoids android.graphics.Color and org.json so all logic runs natively under JVM unit tests.

const val MAX_CUSTOM_THEMES = 32
const val MAX_GRADIENT_OPACITY = 0.35f
const val MAX_GLOW_OPACITY = 0.22f

private val SLUG_REGEX = Regex("^[a-z0-9][a-z0-9_-]{0,47}$")
private val RESERVED_LABELS = setOf(
    "default",
    "默认",
    "极简基座",
    "高级白",
    "高级黑",
    "default light",
    "default dark",
)

private val themeJson = Json {
    ignoreUnknownKeys = true
    encodeDefaults = true
}

@Serializable
data class ThemeSeeds(
    val background: String = "",
    val foreground: String = "",
    val primary: String = "",
    val primaryForeground: String = "",
    val codeForeground: String = "",
)

@Serializable
data class ThemeOverrides(
    val card: String = "",
    val sidebar: String = "",
    val border: String = "",
    val cardBorder: String = "",
    val success: String = "",
    val warning: String = "",
    val error: String = "",
)

@Serializable
data class BackgroundLayer(
    val kind: String = BG_LAYER_SOLID,
    val secondaryColor: String = "",
    val opacity: Float = 0f,
)

@Serializable
data class ThemeSpec(
    val id: String,
    val label: String,
    val mode: String = "dark",
    val seeds: ThemeSeeds = ThemeSeeds(),
    val overrides: ThemeOverrides = ThemeOverrides(),
    val backgroundLayer: BackgroundLayer = BackgroundLayer(),
)

data class DerivedThemeResult(
    val scheme: GlassScheme,
    val contrastBody: Double,
    val contrastPrimary: Double,
    val adjustments: List<String>,
)

/** Strips `//`, `/* */` comments and trailing commas outside string literals. */
fun stripJsonc(raw: String): String {
    val noComments = StringBuilder(raw.length)
    var i = 0
    var inString = false
    var escaped = false
    while (i < raw.length) {
        val c = raw[i]
        if (inString) {
            noComments.append(c)
            if (escaped) {
                escaped = false
            } else if (c == '\\') {
                escaped = true
            } else if (c == '"') {
                inString = false
            }
            i++
            continue
        }
        if (c == '"') {
            inString = true
            noComments.append(c)
            i++
            continue
        }
        if (c == '/' && i + 1 < raw.length && raw[i + 1] == '/') {
            i += 2
            while (i < raw.length && raw[i] != '\n') i++
            continue
        }
        if (c == '/' && i + 1 < raw.length && raw[i + 1] == '*') {
            i += 2
            while (i + 1 < raw.length && !(raw[i] == '*' && raw[i + 1] == '/')) i++
            i = (i + 2).coerceAtMost(raw.length)
            continue
        }
        noComments.append(c)
        i++
    }
    val cleaned = noComments.toString()
    val out = StringBuilder(cleaned.length)
    inString = false
    escaped = false
    var j = 0
    while (j < cleaned.length) {
        val c = cleaned[j]
        if (inString) {
            out.append(c)
            if (escaped) escaped = false
            else if (c == '\\') escaped = true
            else if (c == '"') inString = false
            j++
            continue
        }
        if (c == '"') {
            inString = true
            out.append(c)
            j++
            continue
        }
        if (c == ',') {
            var k = j + 1
            while (k < cleaned.length && cleaned[k].isWhitespace()) k++
            if (k < cleaned.length && (cleaned[k] == '}' || cleaned[k] == ']')) {
                j++
                continue
            }
        }
        out.append(c)
        j++
    }
    return out.toString().trim()
}

fun normalizeThemeId(raw: String): String =
    raw.trim().lowercase()
        .replace(Regex("[\\s_]+"), "-")
        .replace(Regex("[^a-z0-9_-]"), "")
        .trim('-', '_')

fun clampBackgroundLayer(layer: BackgroundLayer): BackgroundLayer {
    val kind = when (layer.kind.trim().lowercase()) {
        BG_LAYER_SUBTLE_GRADIENT -> BG_LAYER_SUBTLE_GRADIENT
        BG_LAYER_AMBIENT_GLOW -> BG_LAYER_AMBIENT_GLOW
        else -> BG_LAYER_SOLID
    }
    val opacity = when (kind) {
        BG_LAYER_SUBTLE_GRADIENT -> layer.opacity.coerceIn(0f, MAX_GRADIENT_OPACITY)
        BG_LAYER_AMBIENT_GLOW -> layer.opacity.coerceIn(0f, MAX_GLOW_OPACITY)
        else -> 0f
    }
    val secondary = layer.secondaryColor.trim().takeIf { parseHexColor(it) != null }.orEmpty()
    return BackgroundLayer(kind = kind, secondaryColor = secondary, opacity = opacity)
}

fun validateAndNormalizeTheme(spec: ThemeSpec): Result<ThemeSpec> {
    val id = normalizeThemeId(spec.id)
    if (id.isEmpty() || !SLUG_REGEX.matches(id)) {
        return Result.failure(IllegalArgumentException("主题 id 须为小写字母/数字/_/-，以字母或数字开头，长度 1-48"))
    }
    if (id == DEFAULT_THEME_ID) {
        return Result.failure(IllegalArgumentException("主题 id 不能使用保留值 default"))
    }
    val label = spec.label.trim().take(40)
    if (label.isEmpty()) {
        return Result.failure(IllegalArgumentException("主题名称不能为空"))
    }
    if (label.lowercase() in RESERVED_LABELS) {
        return Result.failure(IllegalArgumentException("主题名称不能使用内置保留名：$label"))
    }
    val mode = if (spec.mode.trim().lowercase() == "light") "light" else "dark"
    val cleanLayer = clampBackgroundLayer(spec.backgroundLayer)
    return Result.success(
        spec.copy(
            id = id,
            label = label,
            mode = mode,
            backgroundLayer = cleanLayer,
        ),
    )
}

private fun JsonObject.str(key: String): String =
    (this[key] as? JsonPrimitive)?.contentOrNull?.trim().orEmpty()

private fun JsonObject.flt(key: String): Float =
    (this[key] as? JsonPrimitive)?.doubleOrNull?.toFloat() ?: 0f

/** Parses JSON/JSONC theme spec, ignoring unknown keys and accepting override keys inside `seeds`. */
fun parseThemeSpecJson(raw: String): Result<ThemeSpec> = runCatching {
    val stripped = stripJsonc(raw)
    require(stripped.isNotEmpty()) { "主题 JSON 不能为空" }
    val root = themeJson.parseToJsonElement(stripped).jsonObject
    val seedsObj = (root["seeds"] as? JsonObject) ?: JsonObject(emptyMap())
    val ovObj = (root["overrides"] as? JsonObject) ?: JsonObject(emptyMap())
    val layerObj = (root["backgroundLayer"] as? JsonObject) ?: JsonObject(emptyMap())

    fun pickOv(key: String): String = ovObj.str(key).ifEmpty { seedsObj.str(key) }

    val spec = ThemeSpec(
        id = root.str("id"),
        label = root.str("label"),
        mode = root.str("mode").ifEmpty { "dark" },
        seeds = ThemeSeeds(
            background = seedsObj.str("background"),
            foreground = seedsObj.str("foreground"),
            primary = seedsObj.str("primary"),
            primaryForeground = seedsObj.str("primaryForeground"),
            codeForeground = seedsObj.str("codeForeground"),
        ),
        overrides = ThemeOverrides(
            card = pickOv("card"),
            sidebar = pickOv("sidebar"),
            border = pickOv("border"),
            cardBorder = pickOv("cardBorder"),
            success = pickOv("success"),
            warning = pickOv("warning"),
            error = pickOv("error"),
        ),
        backgroundLayer = BackgroundLayer(
            kind = layerObj.str("kind").ifEmpty { BG_LAYER_SOLID },
            secondaryColor = layerObj.str("secondaryColor"),
            opacity = layerObj.flt("opacity"),
        ),
    )
    validateAndNormalizeTheme(spec).getOrThrow()
}

fun parseCustomThemesJson(raw: String): List<ThemeSpec> {
    if (raw.isBlank()) return emptyList()
    return runCatching {
        val list = themeJson.decodeFromString(ListSerializer(ThemeSpec.serializer()), stripJsonc(raw))
        val seen = HashSet<String>()
        buildList {
            for (item in list) {
                val ok = validateAndNormalizeTheme(item).getOrNull() ?: continue
                if (seen.add(ok.id)) add(ok)
                if (size >= MAX_CUSTOM_THEMES) break
            }
        }
    }.getOrDefault(emptyList())
}

fun encodeCustomThemesJson(themes: List<ThemeSpec>): String =
    themeJson.encodeToString(ListSerializer(ThemeSpec.serializer()), themes.take(MAX_CUSTOM_THEMES))

/** Derives a matte [GlassScheme] with WCAG 2.1 luminance polarity & contrast auto-repair. */
fun deriveGlassScheme(spec: ThemeSpec): DerivedThemeResult {
    val isDark = spec.mode.lowercase() != "light"
    val base = if (isDark) DarkGlass else LightGlass
    val notes = mutableListOf<String>()

    fun seedColor(raw: String, fallback: Color, fieldName: String): Color {
        if (raw.isBlank()) return fallback
        val parsed = parseHexColor(raw)
        if (parsed == null) {
            notes.add("$fieldName 色值无效，已回退默认")
            return fallback
        }
        return flattenOver(parsed, base.paperBase)
    }

    var bg = seedColor(spec.seeds.background, base.paperBase, "background")
    val bgLum = relativeLuminance(bg)
    if (!isDark && bgLum < 0.35) {
        val target = Color(0xFFFAFAFA)
        var t = 0f
        while (t < 1f && relativeLuminance(bg) < 0.55) {
            t += 0.08f
            bg = mixColor(bg, target, 0.25f)
        }
        notes.add("light 模式背景过暗，已自动提亮至安全明度")
    } else if (isDark && bgLum > 0.35) {
        val target = Color(0xFF0B0B0D)
        var t = 0f
        while (t < 1f && relativeLuminance(bg) > 0.16) {
            t += 0.08f
            bg = mixColor(bg, target, 0.28f)
        }
        notes.add("dark 模式背景过亮，已自动压暗至安全明度")
    }

    val defaultCard = if (isDark) mixColor(bg, Color.White, 0.055f) else mixColor(bg, Color.White, 0.85f)
    var card = seedColor(spec.overrides.card, defaultCard, "card")
    if (!isDark && relativeLuminance(card) < 0.45) {
        card = mixColor(card, Color.White, 0.6f)
        notes.add("card 表面过暗，已修正")
    } else if (isDark && relativeLuminance(card) > 0.25) {
        card = mixColor(card, bg, 0.7f)
        notes.add("card 表面过亮，已修正")
    }
    val cardStrong = if (isDark) mixColor(card, Color.White, 0.045f) else mixColor(card, Color.White, 0.4f)
    val railBase = seedColor(spec.overrides.sidebar, if (isDark) Color(0x1FFAFAFA) else Color(0x1718181B), "sidebar")
    val glassRail = if (spec.overrides.sidebar.isBlank()) base.glassRail else railBase.copy(alpha = 0.14f)

    val rawBorder = spec.overrides.cardBorder.ifBlank { spec.overrides.border }
    val borderColor = if (rawBorder.isNotBlank()) {
        val parsed = parseHexColor(rawBorder)
        if (parsed != null) parsed.copy(alpha = parsed.alpha.coerceAtMost(0.32f)) else {
            notes.add("border 色值无效，已回退默认")
            base.glassBorder
        }
    } else base.glassBorder
    val borderTop = borderColor.copy(alpha = (borderColor.alpha * 1.45f).coerceAtMost(0.42f))
    val borderSubtle = borderColor.copy(alpha = (borderColor.alpha * 0.65f).coerceAtLeast(0.05f))

    val rawFg = seedColor(spec.seeds.foreground, base.textHi, "foreground")
    val (fgAfterBg, adjFgBg) = ensureContrast(rawFg, bg, 4.55, preferLight = isDark)
    val (fg, adjFgCard) = ensureContrast(fgAfterBg, card, 4.55, preferLight = isDark)
    if (adjFgBg || adjFgCard) notes.add("foreground 对比度不足 4.55，已自动调整")

    val rawMid = mixColor(fg, card, 0.34f)
    val (textMid, adjMid) = ensureContrast(rawMid, card, 4.55, preferLight = isDark)
    if (adjMid) notes.add("次要文字对比度不足 4.55，已自动调整")

    val rawLow = mixColor(fg, card, 0.48f)
    val (textLow, adjLow) = ensureContrast(rawLow, card, 3.5, preferLight = isDark)
    if (adjLow) notes.add("辅助文字对比度不足 3.5，已自动调整")

    val rawPrimary = seedColor(spec.seeds.primary, base.accent, "primary")
    val (p1, adjPBg) = ensureContrast(rawPrimary, bg, 3.05, preferLight = isDark)
    val (primary, adjPCard) = ensureContrast(p1, card, 3.05, preferLight = isDark)
    if (adjPBg || adjPCard) notes.add("primary 与背景对比度不足 3.05，已自动调整")

    val rawOnPrimary = if (spec.seeds.primaryForeground.isNotBlank()) {
        seedColor(spec.seeds.primaryForeground, base.onAccent, "primaryForeground")
    } else {
        val lightOn = contrastRatio(Color(0xFFFAFAFA), primary)
        val darkOn = contrastRatio(Color(0xFF09090B), primary)
        if (lightOn >= darkOn) Color(0xFFFAFAFA) else Color(0xFF09090B)
    }
    val (onPrimary, adjOnP) = ensureContrast(rawOnPrimary, primary, 4.55, preferLight = relativeLuminance(primary) < 0.45)
    if (adjOnP) notes.add("primaryForeground 对比度不足 4.55，已自动调整")

    val codeBg = if (isDark) mixColor(bg, Color.Black, 0.25f) else Color(0xFF141417)
    val rawCodeFg = seedColor(spec.seeds.codeForeground, if (isDark) Color(0xFFE4E4E7) else Color(0xFF18181B), "codeForeground")
    val (inlineCodeText, adjInlineCode) = ensureContrast(rawCodeFg, card, 4.55, preferLight = isDark)
    val (codeText, adjBlockCode) = ensureContrast(
        if (spec.seeds.codeForeground.isBlank()) Color(0xFFF4F4F6) else rawCodeFg,
        codeBg,
        4.55,
        preferLight = true,
    )
    if (adjInlineCode || adjBlockCode) notes.add("codeForeground 对比度不足 4.55，已自动调整")

    val (okAccent, adjOk) = ensureContrast(seedColor(spec.overrides.success, base.okAccent, "success"), card, 3.05, preferLight = isDark)
    val (warnAccent, adjWarn) = ensureContrast(seedColor(spec.overrides.warning, base.warnAccent, "warning"), card, 3.05, preferLight = isDark)
    val (errorAccent, adjErr) = ensureContrast(seedColor(spec.overrides.error, base.errorAccent, "error"), card, 3.05, preferLight = isDark)
    if (adjOk || adjWarn || adjErr) notes.add("状态色对比度不足 3.05，已自动调整")

    val bubbleUser = mixColor(card, primary, 0.14f)
    val bubbleUserTop = mixColor(card, primary, 0.18f)
    val (onBubbleUser, adjBubble) = ensureContrast(fg, bubbleUser, 4.55, preferLight = relativeLuminance(bubbleUser) < 0.45)
    if (adjBubble) notes.add("用户气泡文字对比度不足 4.55，已自动调整")

    val clampedLayer = clampBackgroundLayer(spec.backgroundLayer)
    val layerSecondary = parseHexColor(clampedLayer.secondaryColor)
        ?.let { flattenOver(it, bg) }
        ?: primary

    val scheme = GlassScheme(
        id = spec.id,
        isDark = isDark,
        paperBase = bg,
        glassBg = card,
        glassBgStrong = cardStrong,
        glassRail = glassRail,
        glassBorder = borderColor,
        glassBorderTop = borderTop,
        glassBorderSubtle = borderSubtle,
        textHi = fg,
        textMid = textMid,
        textLow = textLow,
        accent = primary,
        onAccent = onPrimary,
        accentSoft = primary.copy(alpha = if (isDark) 0.16f else 0.11f),
        bubbleUserTop = bubbleUserTop,
        bubbleUser = bubbleUser,
        onBubbleUser = onBubbleUser,
        codeBg = codeBg,
        codeText = codeText,
        inlineCodeText = inlineCodeText,
        okAccent = okAccent,
        warnAccent = warnAccent,
        errorAccent = errorAccent,
        bgLayerKind = clampedLayer.kind,
        bgLayerSecondary = layerSecondary,
        bgLayerOpacity = clampedLayer.opacity,
    )

    val bodyContrast = min(contrastRatio(fg, bg), contrastRatio(fg, card))
    val primaryContrast = contrastRatio(onPrimary, primary)
    return DerivedThemeResult(
        scheme = scheme,
        contrastBody = (bodyContrast * 100.0).roundToInt() / 100.0,
        contrastPrimary = (primaryContrast * 100.0).roundToInt() / 100.0,
        adjustments = notes,
    )
}

fun buildThemeSpecDiffSummary(result: DerivedThemeResult): String = buildString {
    append("正文对比度 ${result.contrastBody}:1，主按钮对比度 ${result.contrastPrimary}:1")
    if (result.adjustments.isNotEmpty()) {
        append("；自动修正 ${result.adjustments.size} 项")
    }
}
