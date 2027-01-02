package com.zhuolin.yunkai.service.tools

import com.zhuolin.yunkai.store.ConfigStore
import com.zhuolin.yunkai.ui.theme.BG_LAYER_SOLID
import com.zhuolin.yunkai.ui.theme.BackgroundLayer
import com.zhuolin.yunkai.ui.theme.DEFAULT_THEME_ID
import com.zhuolin.yunkai.ui.theme.MAX_CUSTOM_THEMES
import com.zhuolin.yunkai.ui.theme.ThemeOverrides
import com.zhuolin.yunkai.ui.theme.ThemeSeeds
import com.zhuolin.yunkai.ui.theme.ThemeSpec
import com.zhuolin.yunkai.ui.theme.deriveGlassScheme
import com.zhuolin.yunkai.ui.theme.parseThemeSpecJson
import com.zhuolin.yunkai.ui.theme.validateAndNormalizeTheme
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.buildJsonArray
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.doubleOrNull
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.put

// Thin storage contract so theme tools can be exercised in pure JVM contract tests.
interface ThemeStoreAdapter {
    suspend fun getActiveThemeId(): String
    suspend fun setActiveThemeId(id: String)
    suspend fun getCustomThemes(): List<ThemeSpec>
    suspend fun setCustomThemes(themes: List<ThemeSpec>)
}

private class ConfigStoreThemeAdapter(private val store: ConfigStore) : ThemeStoreAdapter {
    override suspend fun getActiveThemeId(): String = store.getActiveThemeId()
    override suspend fun setActiveThemeId(id: String) = store.setActiveThemeId(id)
    override suspend fun getCustomThemes(): List<ThemeSpec> = store.getCustomThemes()
    override suspend fun setCustomThemes(themes: List<ThemeSpec>) = store.setCustomThemes(themes)
}

private val toolJson = Json { ignoreUnknownKeys = true }

private fun JsonObject.str(key: String): String =
    (this[key] as? JsonPrimitive)?.contentOrNull?.trim().orEmpty()

private fun JsonObject.bool(key: String, default: Boolean = false): Boolean =
    (this[key] as? JsonPrimitive)?.booleanOrNull ?: default

private fun JsonObject.flt(key: String): Float =
    (this[key] as? JsonPrimitive)?.doubleOrNull?.toFloat() ?: 0f

private fun errJson(msg: String): String = buildJsonObject { put("error", msg) }.toString()

fun createThemeTools(store: ConfigStore): List<AgentTool> =
    createThemeTools(ConfigStoreThemeAdapter(store))

fun createThemeTools(adapter: ThemeStoreAdapter): List<AgentTool> = listOf(
    ListThemesTool(adapter),
    SaveThemeTool(adapter),
    ApplyThemeTool(adapter),
    DeleteThemeTool(adapter),
    ResetThemeTool(adapter),
)

private class ListThemesTool(private val store: ThemeStoreAdapter) : AgentTool() {
    override val name = "list_themes"
    override val description = "列出当前生效的主题 ID、内置基座（default）以及已保存的自定义主题列表。"
    override val parametersJson = """{"type":"object","properties":{}}"""

    override suspend fun execute(argsJson: String): String = runCatching {
        val activeId = store.getActiveThemeId()
        val customs = store.getCustomThemes()
        buildJsonObject {
            put("activeThemeId", activeId)
            put("builtin", buildJsonObject {
                put("id", DEFAULT_THEME_ID)
                put("label", "极简基座（高级白 / 高级黑）")
            })
            put("customThemes", buildJsonArray {
                for (t in customs) {
                    val derived = deriveGlassScheme(t)
                    add(buildJsonObject {
                        put("id", t.id)
                        put("label", t.label)
                        put("mode", t.mode)
                        put("active", t.id == activeId)
                        put("contrastBody", derived.contrastBody)
                        put("contrastPrimary", derived.contrastPrimary)
                        put("backgroundLayer", t.backgroundLayer.kind)
                    })
                }
            })
        }.toString()
    }.getOrElse { errJson(it.message ?: "读取主题列表失败") }
}

private class SaveThemeTool(private val store: ThemeStoreAdapter) : AgentTool() {
    override val name = "save_theme"
    override val description =
        "校验并保存声明式自定义主题（ThemeSpec）。支持传入扁平字段（id/label/mode/seeds/overrides/backgroundLayer）或 theme_json；可选 apply=true 保存后立即生效。自动执行 WCAG 2.1 对比度护栏修正。"
    override val parametersJson = """{
        "type": "object",
        "properties": {
            "id": {"type": "string", "description": "小写字母/数字/_/-，禁止 default"},
            "label": {"type": "string", "description": "主题显示名称，禁止保留名"},
            "mode": {"type": "string", "enum": ["light", "dark"], "description": "明暗极性"},
            "seeds": {
                "type": "object",
                "properties": {
                    "background": {"type": "string"},
                    "foreground": {"type": "string"},
                    "primary": {"type": "string"},
                    "primaryForeground": {"type": "string"},
                    "codeForeground": {"type": "string"}
                }
            },
            "overrides": {
                "type": "object",
                "properties": {
                    "card": {"type": "string"},
                    "sidebar": {"type": "string"},
                    "border": {"type": "string"},
                    "cardBorder": {"type": "string"},
                    "success": {"type": "string"},
                    "warning": {"type": "string"},
                    "error": {"type": "string"}
                }
            },
            "backgroundLayer": {
                "type": "object",
                "properties": {
                    "kind": {"type": "string", "enum": ["solid", "subtle_gradient", "ambient_glow"]},
                    "secondaryColor": {"type": "string"},
                    "opacity": {"type": "number"}
                }
            },
            "theme_json": {"type": "string", "description": "备选：完整 ThemeSpec JSON/JSONC 字符串"},
            "apply": {"type": "boolean", "description": "保存后是否立即应用到当前界面"}
        }
    }"""

    override suspend fun execute(argsJson: String): String = runCatching {
        val obj = toolJson.parseToJsonElement(argsJson).jsonObject
        val apply = obj.bool("apply", default = false)
        val rawWrapper = obj.str("theme_json")
        val spec = if (rawWrapper.isNotEmpty()) {
            parseThemeSpecJson(rawWrapper).getOrThrow()
        } else {
            val seedsObj = (obj["seeds"] as? JsonObject) ?: JsonObject(emptyMap())
            val ovObj = (obj["overrides"] as? JsonObject) ?: JsonObject(emptyMap())
            val layerObj = (obj["backgroundLayer"] as? JsonObject) ?: JsonObject(emptyMap())
            fun pickOv(k: String) = ovObj.str(k).ifEmpty { seedsObj.str(k) }
            val candidate = ThemeSpec(
                id = obj.str("id"),
                label = obj.str("label"),
                mode = obj.str("mode").ifEmpty { "dark" },
                seeds = ThemeSeeds(
                    background = seedsObj.str("background").ifEmpty { obj.str("background") },
                    foreground = seedsObj.str("foreground").ifEmpty { obj.str("foreground") },
                    primary = seedsObj.str("primary").ifEmpty { obj.str("primary") },
                    primaryForeground = seedsObj.str("primaryForeground").ifEmpty { obj.str("primaryForeground") },
                    codeForeground = seedsObj.str("codeForeground").ifEmpty { obj.str("codeForeground") },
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
            validateAndNormalizeTheme(candidate).getOrThrow()
        }

        val current = store.getCustomThemes().toMutableList()
        val existingIdx = current.indexOfFirst { it.id == spec.id }
        if (existingIdx >= 0) {
            current[existingIdx] = spec
        } else {
            if (current.size >= MAX_CUSTOM_THEMES) {
                return@runCatching errJson("自定义主题数量已达上限（$MAX_CUSTOM_THEMES），请先删除不常用的主题")
            }
            current.add(spec)
        }
        store.setCustomThemes(current)

        val currentActive = store.getActiveThemeId()
        val applied = apply || currentActive == spec.id
        if (apply) {
            store.setActiveThemeId(spec.id)
        }
        val derived = deriveGlassScheme(spec)
        buildJsonObject {
            put("ok", true)
            put("id", spec.id)
            put("label", spec.label)
            put("mode", spec.mode)
            put("applied", applied)
            put("contrastBody", derived.contrastBody)
            put("contrastPrimary", derived.contrastPrimary)
            put("adjustments", JsonArray(derived.adjustments.map { JsonPrimitive(it) }))
        }.toString()
    }.getOrElse { errJson(it.message ?: "保存主题失败") }
}

private class ApplyThemeTool(private val store: ThemeStoreAdapter) : AgentTool() {
    override val name = "apply_theme"
    override val description = "切换当前生效的主题（传入已保存主题 id，或 default 恢复内置基座）。"
    override val parametersJson = """{
        "type": "object",
        "properties": {"id": {"type": "string", "description": "要应用的主题 id"}},
        "required": ["id"]
    }"""

    override suspend fun execute(argsJson: String): String = runCatching {
        val obj = toolJson.parseToJsonElement(argsJson).jsonObject
        val id = obj.str("id")
        if (id.isEmpty()) return@runCatching errJson("缺少 id 参数")
        if (id == DEFAULT_THEME_ID) {
            store.setActiveThemeId(DEFAULT_THEME_ID)
            return@runCatching buildJsonObject {
                put("ok", true)
                put("activeThemeId", DEFAULT_THEME_ID)
                put("label", "极简基座")
            }.toString()
        }
        val match = store.getCustomThemes().firstOrNull { it.id == id }
            ?: return@runCatching errJson("未找到主题：$id")
        store.setActiveThemeId(match.id)
        buildJsonObject {
            put("ok", true)
            put("activeThemeId", match.id)
            put("label", match.label)
            put("mode", match.mode)
        }.toString()
    }.getOrElse { errJson(it.message ?: "应用主题失败") }
}

private class DeleteThemeTool(private val store: ThemeStoreAdapter) : AgentTool() {
    override val name = "delete_theme"
    override val description = "删除指定的自定义主题；若该主题正在生效，自动回退至内置基座 default。"
    override val parametersJson = """{
        "type": "object",
        "properties": {"id": {"type": "string", "description": "要删除的自定义主题 id"}},
        "required": ["id"]
    }"""

    override suspend fun execute(argsJson: String): String = runCatching {
        val obj = toolJson.parseToJsonElement(argsJson).jsonObject
        val id = obj.str("id")
        if (id.isEmpty()) return@runCatching errJson("缺少 id 参数")
        if (id == DEFAULT_THEME_ID) return@runCatching errJson("内置基座 default 不可删除")
        val current = store.getCustomThemes()
        val remaining = current.filterNot { it.id == id }
        if (remaining.size == current.size) {
            return@runCatching errJson("未找到主题：$id")
        }
        store.setCustomThemes(remaining)
        val resetToDefault = store.getActiveThemeId() == id
        if (resetToDefault) {
            store.setActiveThemeId(DEFAULT_THEME_ID)
        }
        buildJsonObject {
            put("ok", true)
            put("deletedId", id)
            put("activeThemeId", if (resetToDefault) DEFAULT_THEME_ID else store.getActiveThemeId())
            put("resetToDefault", resetToDefault)
        }.toString()
    }.getOrElse { errJson(it.message ?: "删除主题失败") }
}

private class ResetThemeTool(private val store: ThemeStoreAdapter) : AgentTool() {
    override val name = "reset_theme"
    override val description = "一键恢复默认内置建筑级黑白基座（default）。"
    override val parametersJson = """{"type":"object","properties":{}}"""

    override suspend fun execute(argsJson: String): String = runCatching {
        store.setActiveThemeId(DEFAULT_THEME_ID)
        buildJsonObject {
            put("ok", true)
            put("activeThemeId", DEFAULT_THEME_ID)
        }.toString()
    }.getOrElse { errJson(it.message ?: "重置主题失败") }
}
