package com.zhuolin.yunkai.theme

import com.zhuolin.yunkai.service.tools.ThemeStoreAdapter
import com.zhuolin.yunkai.service.tools.createThemeTools
import com.zhuolin.yunkai.ui.theme.DEFAULT_THEME_ID
import com.zhuolin.yunkai.ui.theme.MAX_CUSTOM_THEMES
import com.zhuolin.yunkai.ui.theme.MAX_THEME_JSON_BYTES
import com.zhuolin.yunkai.ui.theme.ThemeSpec
import kotlinx.coroutines.test.runTest
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.boolean
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

private class FakeThemeStore : ThemeStoreAdapter {
    var activeId: String = DEFAULT_THEME_ID
    var themes: List<ThemeSpec> = emptyList()

    override suspend fun getActiveThemeId(): String = activeId
    override suspend fun setActiveThemeId(id: String) { activeId = id }
    override suspend fun getCustomThemes(): List<ThemeSpec> = themes
    override suspend fun updateCustomThemes(transform: (List<ThemeSpec>) -> List<ThemeSpec>): List<ThemeSpec> {
        themes = transform(themes)
        return themes
    }
}

class ThemeToolsContractTest {
    private val json = Json { ignoreUnknownKeys = true }

    @Test
    fun `save apply list delete reset full lifecycle`() = runTest {
        val store = FakeThemeStore()
        val tools = createThemeTools(store).associateBy { it.name }
        assertEquals(setOf("list_themes", "save_theme", "apply_theme", "delete_theme", "reset_theme"), tools.keys)

        val saveRes = json.parseToJsonElement(
            tools.getValue("save_theme").execute(
                """{
                    "id": "paper-stone",
                    "label": "宣纸石",
                    "mode": "light",
                    "seeds": {"background": "#F6F5F2", "foreground": "#1D1D1F", "primary": "#334155"},
                    "apply": true
                }""",
            ),
        ).jsonObject
        assertTrue(saveRes["ok"]!!.jsonPrimitive.boolean)
        assertTrue(saveRes["applied"]!!.jsonPrimitive.boolean)
        assertEquals("paper-stone", store.activeId)
        assertEquals(1, store.themes.size)

        val wrapRes = json.parseToJsonElement(
            tools.getValue("save_theme").execute(
                """{"theme_json":"{\"id\":\"ink-night\",\"label\":\"墨夜\",\"mode\":\"dark\",\"seeds\":{\"background\":\"#0E0F12\",\"foreground\":\"#EDEDED\",\"primary\":\"#A1A1AA\"}}","apply":false}""",
            ),
        ).jsonObject
        assertTrue(wrapRes["ok"]!!.jsonPrimitive.boolean)
        assertFalse(wrapRes["applied"]!!.jsonPrimitive.boolean)
        assertEquals(2, store.themes.size)

        val listRes = json.parseToJsonElement(tools.getValue("list_themes").execute("{}")).jsonObject
        assertEquals("paper-stone", listRes["activeThemeId"]!!.jsonPrimitive.content)
        assertEquals(2, listRes["customThemes"]!!.jsonArray.size)

        val applyRes = json.parseToJsonElement(tools.getValue("apply_theme").execute("""{"id":"ink-night"}""")).jsonObject
        assertTrue(applyRes["ok"]!!.jsonPrimitive.boolean)
        assertEquals("ink-night", store.activeId)

        val delActive = json.parseToJsonElement(tools.getValue("delete_theme").execute("""{"id":"ink-night"}""")).jsonObject
        assertTrue(delActive["ok"]!!.jsonPrimitive.boolean)
        assertTrue(delActive["resetToDefault"]!!.jsonPrimitive.boolean)
        assertEquals(DEFAULT_THEME_ID, store.activeId)
        assertEquals(1, store.themes.size)

        val applyAgain = json.parseToJsonElement(tools.getValue("apply_theme").execute("""{"id":"paper-stone"}""")).jsonObject
        assertTrue(applyAgain["ok"]!!.jsonPrimitive.boolean)
        val resetRes = json.parseToJsonElement(tools.getValue("reset_theme").execute("{}")).jsonObject
        assertTrue(resetRes["ok"]!!.jsonPrimitive.boolean)
        assertEquals(DEFAULT_THEME_ID, store.activeId)
    }

    @Test
    fun `invalid inputs and malformed json return error objects without throwing`() = runTest {
        val store = FakeThemeStore()
        val tools = createThemeTools(store).associateBy { it.name }

        for ((name, badArgs) in listOf(
            "save_theme" to "{bad-json",
            "save_theme" to """{"id":"default","label":"Bad"}""",
            "save_theme" to """{"id":"good-id","label":"高级黑"}""",
            "save_theme" to """{"theme_json":"{not-valid-json"}""",
            "save_theme" to """{"id":"huge","label":"${"x".repeat(MAX_THEME_JSON_BYTES)}"}""",
            "apply_theme" to """{"id":""}""",
            "apply_theme" to """{"id":"missing-id"}""",
            "delete_theme" to """{"id":""}""",
            "delete_theme" to """{"id":"default"}""",
            "delete_theme" to """{"id":"missing-id"}""",
        )) {
            val out = tools.getValue(name).execute(badArgs)
            val parsed = json.parseToJsonElement(out).jsonObject
            assertTrue("Expected error for $name($badArgs), got $out", parsed.containsKey("error"))
        }
    }

    @Test
    fun `save_theme enforces 32-theme cap`() = runTest {
        val store = FakeThemeStore()
        store.themes = (1..MAX_CUSTOM_THEMES).map { ThemeSpec(id = "t-$it", label = "T $it") }
        val saveTool = createThemeTools(store).first { it.name == "save_theme" }

        val overflow = json.parseToJsonElement(
            saveTool.execute("""{"id":"t-33","label":"Overflow"}"""),
        ).jsonObject
        assertTrue(overflow.containsKey("error"))

        val updateExisting = json.parseToJsonElement(
            saveTool.execute("""{"id":"t-1","label":"Updated 1"}"""),
        ).jsonObject
        assertTrue(updateExisting["ok"]!!.jsonPrimitive.boolean)
        assertEquals(MAX_CUSTOM_THEMES, store.themes.size)
    }
}
