package com.zhuolin.yunkai.theme

import com.zhuolin.yunkai.memory.InMemoryMemoryStore
import com.zhuolin.yunkai.memory.createMemoryTools
import com.zhuolin.yunkai.model.AppConfig
import com.zhuolin.yunkai.model.AgentSkill
import com.zhuolin.yunkai.service.AgentLoop
import com.zhuolin.yunkai.service.OpenAiMessage
import com.zhuolin.yunkai.service.SkillImporter
import com.zhuolin.yunkai.service.tools.ThemeStoreAdapter
import com.zhuolin.yunkai.service.tools.createThemeTools
import com.zhuolin.yunkai.store.ConfigStore
import com.zhuolin.yunkai.store.SkillSource
import com.zhuolin.yunkai.ui.theme.BG_LAYER_AMBIENT_GLOW
import com.zhuolin.yunkai.ui.theme.BG_LAYER_SOLID
import com.zhuolin.yunkai.ui.theme.BG_LAYER_SUBTLE_GRADIENT
import com.zhuolin.yunkai.ui.theme.DarkGlass
import com.zhuolin.yunkai.ui.theme.DEFAULT_THEME_ID
import com.zhuolin.yunkai.ui.theme.LightGlass
import com.zhuolin.yunkai.ui.theme.MAX_CUSTOM_THEMES
import com.zhuolin.yunkai.ui.theme.MAX_GLOW_OPACITY
import com.zhuolin.yunkai.ui.theme.MAX_GRADIENT_OPACITY
import com.zhuolin.yunkai.ui.theme.MAX_THEME_JSON_BYTES
import com.zhuolin.yunkai.ui.theme.ThemeSeeds
import com.zhuolin.yunkai.ui.theme.ThemeSpec
import com.zhuolin.yunkai.ui.theme.contrastRatio
import com.zhuolin.yunkai.ui.theme.deriveGlassScheme
import com.zhuolin.yunkai.ui.theme.encodeCustomThemesJson
import com.zhuolin.yunkai.ui.theme.parseCustomThemesJson
import com.zhuolin.yunkai.ui.theme.parseHexColor
import com.zhuolin.yunkai.ui.theme.parseThemeSpecJson
import com.zhuolin.yunkai.ui.theme.resolveReducedMotion
import com.zhuolin.yunkai.ui.theme.stripJsonc
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

class ThemeSystemTest {

    @Test
    fun `built-in monochrome themes meet WCAG AA contrast`() {
        for (scheme in listOf(LightGlass, DarkGlass)) {
            assertTrue("${scheme.isDark} textHi/paperBase", contrastRatio(scheme.textHi, scheme.paperBase) >= 4.5)
            assertTrue("${scheme.isDark} textHi/glassBg", contrastRatio(scheme.textHi, scheme.glassBg) >= 4.5)
            assertTrue("${scheme.isDark} textMid/glassBg", contrastRatio(scheme.textMid, scheme.glassBg) >= 4.5)
            assertTrue("${scheme.isDark} textLow/glassBg", contrastRatio(scheme.textLow, scheme.glassBg) >= 4.5)
            assertTrue("${scheme.isDark} onAccent/accent", contrastRatio(scheme.onAccent, scheme.accent) >= 4.5)
            assertTrue("${scheme.isDark} onBubbleUser/bubbleUser", contrastRatio(scheme.onBubbleUser, scheme.bubbleUser) >= 4.5)
            assertTrue("${scheme.isDark} codeText/codeBg", contrastRatio(scheme.codeText, scheme.codeBg) >= 4.5)
            assertTrue("${scheme.isDark} inlineCodeText/glassBg", contrastRatio(scheme.inlineCodeText, scheme.glassBg) >= 4.5)
        }
    }

    @Test
    fun `jsonc stripper removes comments and trailing commas without corrupting strings`() {
        val raw = """
            {
              // line comment
              "id": "slate-ink", /* block comment */
              "note": "keep // inside string",
              "nested": {
                "a": 1,
              },
            }
        """.trimIndent()
        val stripped = stripJsonc(raw)
        assertFalse(stripped.contains("// line comment"))
        assertFalse(stripped.contains("block comment"))
        assertTrue(stripped.contains("keep // inside string"))
        assertFalse(stripped.contains(",}"))
    }

    @Test
    fun `parseThemeSpecJson accepts Antigravity extra override keys inside seeds`() {
        val raw = """
            {
              // custom theme spec
              "id": "nord-slate",
              "label": "Nord Slate",
              "mode": "dark",
              "unknownField": 42,
              "seeds": {
                "background": "#12151C",
                "foreground": "#E5E9F0",
                "primary": "#88C0D0",
                "card": "#1A1E28",
                "sidebar": "#161922",
                "success": "#A3BE8C",
                "warning": "#EBCB8B",
                "error": "#BF616A",
              },
              "backgroundLayer": {
                "kind": "subtle_gradient",
                "secondaryColor": "#2E3440",
                "opacity": 0.9,
              },
            }
        """.trimIndent()
        val spec = parseThemeSpecJson(raw).getOrThrow()
        assertEquals("nord-slate", spec.id)
        assertEquals("#1A1E28", spec.overrides.card)
        assertEquals("#161922", spec.overrides.sidebar)
        assertEquals("#A3BE8C", spec.overrides.success)
        assertEquals(BG_LAYER_SUBTLE_GRADIENT, spec.backgroundLayer.kind)
        assertEquals(MAX_GRADIENT_OPACITY, spec.backgroundLayer.opacity, 0.0001f)
    }

    @Test
    fun `reserved ids and labels are rejected`() {
        val badId = parseThemeSpecJson("""{"id":"default","label":"Custom"}""")
        assertTrue(badId.isFailure)
        for (label in listOf("default", "默认", "极简基座", "高级白", "高级黑", "Default Light", "default dark")) {
            val res = parseThemeSpecJson("""{"id":"my-theme","label":"$label"}""")
            assertTrue("Expected rejection for label=$label", res.isFailure)
        }
    }

    @Test
    fun `hex parser handles rgb rrggbb aarrggbb and invalid fallback`() {
        val c3 = parseHexColor("#0F8")!!
        assertEquals(1f, c3.alpha, 0.004f)
        assertEquals(0f, c3.red, 0.004f)
        assertEquals(1f, c3.green, 0.004f)
        assertEquals(0x88 / 255f, c3.blue, 0.004f)

        val c6 = parseHexColor("#18181B")!!
        assertEquals(1f, c6.alpha, 0.004f)
        assertEquals(0x18 / 255f, c6.red, 0.004f)
        assertEquals(0x18 / 255f, c6.green, 0.004f)
        assertEquals(0x1B / 255f, c6.blue, 0.004f)

        val c8 = parseHexColor("#80183048")!!
        assertEquals(0x80 / 255f, c8.alpha, 0.004f)
        assertEquals(0x18 / 255f, c8.red, 0.004f)
        assertEquals(0x30 / 255f, c8.green, 0.004f)
        assertEquals(0x48 / 255f, c8.blue, 0.004f)

        assertNull(parseHexColor("not-a-color"))
        assertNull(parseHexColor("-1234567"))
        assertNull(parseHexColor("#-1234567"))
        assertNull(parseHexColor("18181B"))
        assertNull(parseHexColor("+123456"))

        val derived = deriveGlassScheme(
            ThemeSpec(
                id = "bad-hex",
                label = "Fallback Test",
                mode = "light",
                seeds = ThemeSeeds(background = "oops", foreground = "#zz1122", primary = "bad"),
            ),
        )
        assertTrue(derived.adjustments.isNotEmpty())
        assertTrue(derived.contrastBody >= 4.5)
    }

    @Test
    fun `backgroundLayer opacity clamps per kind and guards NaN and oversized json`() {
        val glow = parseThemeSpecJson(
            """{"id":"glow","label":"Glow","backgroundLayer":{"kind":"ambient_glow","secondaryColor":"#445566","opacity":0.85}}""",
        ).getOrThrow()
        assertEquals(BG_LAYER_AMBIENT_GLOW, glow.backgroundLayer.kind)
        assertEquals(MAX_GLOW_OPACITY, glow.backgroundLayer.opacity, 0.0001f)

        val solid = parseThemeSpecJson(
            """{"id":"solid","label":"Solid","backgroundLayer":{"kind":"solid","opacity":0.5}}""",
        ).getOrThrow()
        assertEquals(BG_LAYER_SOLID, solid.backgroundLayer.kind)
        assertEquals(0f, solid.backgroundLayer.opacity, 0.0001f)

        val nanLayer = com.zhuolin.yunkai.ui.theme.clampBackgroundLayer(
            com.zhuolin.yunkai.ui.theme.BackgroundLayer(kind = BG_LAYER_SUBTLE_GRADIENT, opacity = Float.NaN),
        )
        assertEquals(0f, nanLayer.opacity, 0.0001f)

        val huge = """{"id":"huge","label":"${"a".repeat(MAX_THEME_JSON_BYTES + 10)}"}"""
        assertTrue(parseThemeSpecJson(huge).isFailure)
    }

    @Test
    fun `low contrast and inverted polarity trigger auto repair`() {
        val derived = deriveGlassScheme(
            ThemeSpec(
                id = "low-c",
                label = "Low Contrast",
                mode = "dark",
                seeds = ThemeSeeds(
                    background = "#EAEAEA", // inverted polarity for dark mode
                    foreground = "#222222",
                    primary = "#111111",
                    primaryForeground = "#161616",
                    codeForeground = "#181818",
                ),
            ),
        )
        assertTrue(derived.adjustments.isNotEmpty())
        assertTrue("body contrast=${derived.contrastBody}", derived.contrastBody >= 4.5)
        assertTrue("primary contrast=${derived.contrastPrimary}", derived.contrastPrimary >= 4.5)
        assertTrue(contrastRatio(derived.scheme.textHi, derived.scheme.paperBase) >= 4.5)
        assertTrue(contrastRatio(derived.scheme.onAccent, derived.scheme.accent) >= 4.5)
        assertTrue(contrastRatio(derived.scheme.codeText, derived.scheme.codeBg) >= 4.5)
        assertTrue(contrastRatio(derived.scheme.inlineCodeText, derived.scheme.glassBg) >= 4.5)
    }

    @Test
    fun `custom themes json enforces 32-item cap and drops reserved entries`() {
        val reserved = """[{"id":"$DEFAULT_THEME_ID","label":"Reserved Id"},{"id":"bad-label","label":"高级白"},"""
        val valid = (1..36).joinToString(",") { i ->
            """{"id":"t-$i","label":"Theme $i","mode":"${if (i % 2 == 0) "dark" else "light"}"}"""
        }
        val decoded = parseCustomThemesJson("$reserved$valid]")
        assertEquals(MAX_CUSTOM_THEMES, decoded.size)
        assertFalse(decoded.any { it.id == DEFAULT_THEME_ID })
        assertFalse(decoded.any { it.id == "bad-label" })
        assertEquals("t-1", decoded.first().id)

        val encoded = encodeCustomThemesJson(
            (1..40).map { i -> ThemeSpec(id = "e-$i", label = "Encoded $i") },
        )
        assertEquals(MAX_CUSTOM_THEMES, parseCustomThemesJson(encoded).size)
    }

    @Test
    fun `skill_theme md parses cleanly, is not canvas skill, and preserves tools and memory`() = runTest {
        val file = File("src/main/res/raw/skill_theme.md")
        val raw = file.readText(Charsets.UTF_8)
        assertFalse(raw.lowercase().contains("<!doctype html"))
        assertFalse(raw.lowercase().contains("<html"))

        val skill = SkillImporter.parse(raw)
        assertNotNull(skill)
        assertEquals("theme", skill!!.name)
        assertFalse(AgentLoop.isCanvasSkill(skill))

        val fakeSkills = object : SkillSource {
            override suspend fun list(): List<AgentSkill> = listOf(skill)
            override suspend fun getByName(name: String): AgentSkill? = if (name == "theme") skill else null
        }
        val mem = InMemoryMemoryStore()
        mem.putCoreBlock("human", "偏好极简哑光深色")
        val themeStore = object : ThemeStoreAdapter {
            override suspend fun getActiveThemeId() = DEFAULT_THEME_ID
            override suspend fun setActiveThemeId(id: String) {}
            override suspend fun getCustomThemes() = emptyList<ThemeSpec>()
            override suspend fun updateCustomThemes(transform: (List<ThemeSpec>) -> List<ThemeSpec>) = transform(emptyList())
        }

        var seenToolNames: List<String> = emptyList()
        var seenSystemPrompt = ""
        AgentLoop.run(
            cfg = AppConfig(baseUrl = "https://example.com/v1", apiKey = "k", model = "m"),
            skillRepo = fakeSkills,
            history = emptyList(),
            question = "帮我做个低饱和主题",
            forcedSkill = skill,
            onEvent = {},
            memory = mem,
            extraTools = createThemeTools(themeStore) + createMemoryTools(mem) { "free" },
            fakeChat = { msgs, defs, _ ->
                seenSystemPrompt = msgs.firstOrNull { it.role == "system" }?.content.orEmpty()
                seenToolNames = defs.orEmpty().mapNotNull { it.function?.name }
                OpenAiMessage(content = "ok")
            },
        )
        assertTrue(seenToolNames.contains("core_memory_append"))
        assertTrue(seenToolNames.contains("archival_memory_search"))
        assertTrue(seenToolNames.contains("save_theme"))
        assertTrue(seenToolNames.contains("list_themes"))
        assertTrue(seenSystemPrompt.contains("偏好极简哑光深色"))
    }

    @Test
    fun `resolveReducedMotion honors system full and reduced modes`() {
        assertFalse(resolveReducedMotion(ConfigStore.REDUCE_MOTION_SYSTEM, animatorsEnabled = true))
        assertTrue(resolveReducedMotion(ConfigStore.REDUCE_MOTION_SYSTEM, animatorsEnabled = false))
        assertFalse(resolveReducedMotion(ConfigStore.REDUCE_MOTION_FULL, animatorsEnabled = false))
        assertTrue(resolveReducedMotion(ConfigStore.REDUCE_MOTION_REDUCED, animatorsEnabled = true))
    }
}
