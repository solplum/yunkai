package com.zhuolin.yunkai.store

import android.content.Context
import androidx.datastore.preferences.core.booleanPreferencesKey
import androidx.datastore.preferences.core.edit
import androidx.datastore.preferences.core.intPreferencesKey
import androidx.datastore.preferences.core.stringPreferencesKey
import androidx.datastore.preferences.core.stringSetPreferencesKey
import androidx.datastore.preferences.preferencesDataStore
import com.zhuolin.yunkai.model.AppConfig
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.withContext

// 配置存取：DataStore preferences 'yunkai_cfg'，键与 AppConfig 字段同名。
// searchMode 是鸿蒙版保留字段（UI 三选已下线），Android 全新安装无存量 schema 负担，
// 不落盘、load 恒回默认 'auto'，语义与鸿蒙版键缺失路径一致。
private val Context.dataStore by preferencesDataStore(name = "yunkai_cfg")

class ConfigStore(
    private val ctx: Context,
    private val cipher: SecretCipher = AndroidKeyStoreSecrets.cipher,
) {
    // 所有写入统一走这里：NonCancellable 保证即使调用方协程被取消（如设置页即时写入挂在
    // rememberCoroutineScope 上，退出页面即取消 scope），写入也完整落盘——
    // 即时写入被静默丢弃是实测过的真 bug（拨开关后立刻退出=设置回退）
    private suspend fun editStore(transform: (androidx.datastore.preferences.core.MutablePreferences) -> Unit) {
        withContext(NonCancellable) { ctx.dataStore.edit(transform) }
    }

    suspend fun load(): AppConfig {
        val p = ctx.dataStore.data.first()
        val (apiKey, migrateApi) = decodeStoredSecret(p[K_API_KEY], cipher)
        val (searchKey, migrateSearch) = decodeStoredSecret(p[K_SEARCH_KEY], cipher)
        if (migrateApi || migrateSearch) {
            runCatching {
                editStore { m ->
                    val curApi = m[K_API_KEY]
                    if (!curApi.isNullOrEmpty() && !cipher.isEncrypted(curApi)) {
                        m[K_API_KEY] = cipher.encrypt(curApi)
                    }
                    val curSearch = m[K_SEARCH_KEY]
                    if (!curSearch.isNullOrEmpty() && !cipher.isEncrypted(curSearch)) {
                        m[K_SEARCH_KEY] = cipher.encrypt(curSearch)
                    }
                }
            }
        }
        return AppConfig(
            baseUrl = p[K_BASE_URL] ?: "",
            apiKey = apiKey,
            model = p[K_MODEL] ?: "",
            longModel = p[K_LONG_MODEL] ?: "glm-4.7",
            autoRoute = p[K_AUTO_ROUTE] ?: true,
            searchProvider = sanitizeSearchProvider(p[K_SEARCH_PROVIDER]),
            searchApiKey = searchKey,
            // 忆枢隐私挡位（协议 §2 PRIVACY_GEAR_DEFAULT）：默认 strict，未匹配值由
            // PrivacyGate.Gear.fromWire 在使用点回退 strict，这里原样存取（M1c 进设置 UI）
            memoryGear = p[K_MEMORY_GEAR] ?: PRIVACY_GEAR_DEFAULT,
            // 忆枢任务步数（M3 设置页三选）：非法值收敛回默认 25
            maxSteps = sanitizeMaxSteps(p[K_MAX_STEPS]),
            apiProtocol = com.zhuolin.yunkai.service.llm.ModelProtocol.sanitize(p[K_API_PROTOCOL]),
            visionModel = p[K_VISION_MODEL] ?: "",
            lightModel = p[K_LIGHT_MODEL] ?: "",
        )
    }

    suspend fun save(cfg: AppConfig) {
        editStore { p ->
            p[K_BASE_URL] = cfg.baseUrl
            p[K_API_KEY] = if (cfg.apiKey.isEmpty()) "" else cipher.encrypt(cfg.apiKey)
            p[K_MODEL] = cfg.model
            p[K_LONG_MODEL] = cfg.longModel
            p[K_AUTO_ROUTE] = cfg.autoRoute
            p[K_SEARCH_PROVIDER] = cfg.searchProvider
            p[K_SEARCH_KEY] = if (cfg.searchApiKey.isEmpty()) "" else cipher.encrypt(cfg.searchApiKey)
            p[K_MEMORY_GEAR] = cfg.memoryGear
            p[K_MAX_STEPS] = cfg.maxSteps
            p[K_API_PROTOCOL] = com.zhuolin.yunkai.service.llm.ModelProtocol.sanitize(cfg.apiProtocol)
            p[K_VISION_MODEL] = cfg.visionModel
            p[K_LIGHT_MODEL] = cfg.lightModel
        }
    }

    // 主题模式：system（跟随系统，默认）/ light / dark。与壁纸同理独立于 AppConfig，
    // 设置页写入即生效（MainActivity 订阅本 Flow 重新决定明暗，不必过「保存」）
    val themeModeFlow: Flow<String> = ctx.dataStore.data.map { it[K_THEME_MODE] ?: THEME_SYSTEM }

    suspend fun getThemeMode(): String = ctx.dataStore.data.first()[K_THEME_MODE] ?: THEME_SYSTEM

    suspend fun setThemeMode(mode: String) {
        editStore { p -> p[K_THEME_MODE] = mode }
    }

    val activeThemeIdFlow: Flow<String> = ctx.dataStore.data.map {
        it[K_ACTIVE_THEME_ID]?.takeIf { id -> id.isNotBlank() } ?: com.zhuolin.yunkai.ui.theme.DEFAULT_THEME_ID
    }

    suspend fun getActiveThemeId(): String =
        ctx.dataStore.data.first()[K_ACTIVE_THEME_ID]?.takeIf { it.isNotBlank() }
            ?: com.zhuolin.yunkai.ui.theme.DEFAULT_THEME_ID

    suspend fun setActiveThemeId(id: String) {
        val next = id.trim().ifEmpty { com.zhuolin.yunkai.ui.theme.DEFAULT_THEME_ID }
        editStore { p -> p[K_ACTIVE_THEME_ID] = next }
    }

    val customThemesJsonFlow: Flow<String> = ctx.dataStore.data.map { it[K_CUSTOM_THEMES_JSON] ?: "[]" }

    val customThemesFlow: Flow<List<com.zhuolin.yunkai.ui.theme.ThemeSpec>> =
        customThemesJsonFlow.map { com.zhuolin.yunkai.ui.theme.parseCustomThemesJson(it) }

    suspend fun getCustomThemes(): List<com.zhuolin.yunkai.ui.theme.ThemeSpec> =
        com.zhuolin.yunkai.ui.theme.parseCustomThemesJson(ctx.dataStore.data.first()[K_CUSTOM_THEMES_JSON] ?: "[]")

    suspend fun setCustomThemes(themes: List<com.zhuolin.yunkai.ui.theme.ThemeSpec>) {
        val encoded = com.zhuolin.yunkai.ui.theme.encodeCustomThemesJson(
            themes.take(com.zhuolin.yunkai.ui.theme.MAX_CUSTOM_THEMES),
        )
        editStore { p -> p[K_CUSTOM_THEMES_JSON] = encoded }
    }

    suspend fun updateCustomThemes(
        transform: (List<com.zhuolin.yunkai.ui.theme.ThemeSpec>) -> List<com.zhuolin.yunkai.ui.theme.ThemeSpec>,
    ): List<com.zhuolin.yunkai.ui.theme.ThemeSpec> {
        var result: List<com.zhuolin.yunkai.ui.theme.ThemeSpec> = emptyList()
        editStore { p ->
            val current = com.zhuolin.yunkai.ui.theme.parseCustomThemesJson(p[K_CUSTOM_THEMES_JSON] ?: "[]")
            val updated = transform(current).take(com.zhuolin.yunkai.ui.theme.MAX_CUSTOM_THEMES)
            p[K_CUSTOM_THEMES_JSON] = com.zhuolin.yunkai.ui.theme.encodeCustomThemesJson(updated)
            result = updated
        }
        return result
    }

    suspend fun deleteCustomThemeAndFallback(id: String): Boolean {
        var resetToDefault = false
        editStore { p ->
            val current = com.zhuolin.yunkai.ui.theme.parseCustomThemesJson(p[K_CUSTOM_THEMES_JSON] ?: "[]")
            val remaining = current.filterNot { it.id == id }
            if (remaining.size != current.size) {
                p[K_CUSTOM_THEMES_JSON] = com.zhuolin.yunkai.ui.theme.encodeCustomThemesJson(remaining)
                val active = p[K_ACTIVE_THEME_ID]?.takeIf { it.isNotBlank() }
                    ?: com.zhuolin.yunkai.ui.theme.DEFAULT_THEME_ID
                if (active == id) {
                    p[K_ACTIVE_THEME_ID] = com.zhuolin.yunkai.ui.theme.DEFAULT_THEME_ID
                    resetToDefault = true
                }
            }
        }
        return resetToDefault
    }

    val reduceMotionFlow: Flow<String> = ctx.dataStore.data.map { sanitizeReduceMotion(it[K_REDUCE_MOTION]) }

    suspend fun getReduceMotion(): String = sanitizeReduceMotion(ctx.dataStore.data.first()[K_REDUCE_MOTION])

    suspend fun setReduceMotion(pref: String) {
        editStore { p -> p[K_REDUCE_MOTION] = sanitizeReduceMotion(pref) }
    }

    // 面板底色（悬浮面板可读性）：三档 clear / soft（默认）/ solid，写入即生效
    val panelOpacityFlow: Flow<String> = ctx.dataStore.data.map { sanitizePanelOpacity(it[K_PANEL_OPACITY]) }

    suspend fun getPanelOpacity(): String = sanitizePanelOpacity(ctx.dataStore.data.first()[K_PANEL_OPACITY])

    suspend fun setPanelOpacity(opacity: String) {
        editStore { p -> p[K_PANEL_OPACITY] = sanitizePanelOpacity(opacity) }
    }

    // 忆枢隐私挡位（M1c 设置页三选）：与 themeMode 同理独立于「保存」按钮，选中即生效
    // （AgentLoop 每轮工具执行时经 load()/getMemoryGear() 读取，写入立即影响下一轮闸门判定）
    suspend fun getMemoryGear(): String =
        ctx.dataStore.data.first()[K_MEMORY_GEAR] ?: PRIVACY_GEAR_DEFAULT

    suspend fun setMemoryGear(gear: String) {
        editStore { p -> p[K_MEMORY_GEAR] = gear }
    }

    // 忆枢任务步数三选（M3 设置页）：10 省流 / 25 标准（默认）/ 50 深度。与隐私挡位同理
    // 独立于「保存」按钮选中即写（下一轮 send 生效）
    suspend fun getMaxSteps(): Int =
        sanitizeMaxSteps(ctx.dataStore.data.first()[K_MAX_STEPS])

    suspend fun setMaxSteps(steps: Int) {
        editStore { p -> p[K_MAX_STEPS] = sanitizeMaxSteps(steps) }
    }

    // ── 屏幕感知（豆包对齐 M1，设计简报 §五）：总开关默认关=彻底不接线；
    // 视觉路线运行时学习集（read_screen 贫瘠的 app 自动补入，下次直走视觉）；
    // 用户黑名单增补集（内置名单在 ScreenBlacklist，这里是用户自加的拒绝读屏 app）──
    val screenSenseFlow: Flow<Boolean> = ctx.dataStore.data.map { it[K_SCREEN_SENSE] ?: false }

    suspend fun getScreenSense(): Boolean = ctx.dataStore.data.first()[K_SCREEN_SENSE] ?: false

    suspend fun setScreenSense(on: Boolean) {
        editStore { p -> p[K_SCREEN_SENSE] = on }
    }

    suspend fun getClipboardInputFallback(): Boolean =
        ctx.dataStore.data.first()[K_CLIPBOARD_INPUT_FALLBACK] ?: true

    suspend fun setClipboardInputFallback(on: Boolean) {
        editStore { p -> p[K_CLIPBOARD_INPUT_FALLBACK] = on }
    }

    suspend fun getExecutionTrack(): String =
        sanitizeExecutionTrack(ctx.dataStore.data.first()[K_EXECUTION_TRACK])

    suspend fun setExecutionTrack(track: String) {
        editStore { p -> p[K_EXECUTION_TRACK] = sanitizeExecutionTrack(track) }
    }

    // ── 悬浮球长期开关（2026-10-02）：与「拖底删除圈」的单次隐藏（sessionHidden，内存态）
    // 分层——这里管"球存不存在"（持久），那边管"本次要不要看到"。默认开（存量用户不丢球）──
    val ballEnabledFlow: Flow<Boolean> = ctx.dataStore.data.map { it[K_BALL_ENABLED] ?: true }

    suspend fun getBallEnabled(): Boolean = ctx.dataStore.data.first()[K_BALL_ENABLED] ?: true

    suspend fun setBallEnabled(on: Boolean) {
        editStore { p -> p[K_BALL_ENABLED] = on }
    }

    // ── 执行确认模式（2026-10-02 计划确认分级，与 themeMode 同理选中即写，下一轮 propose_plan 生效）：
    // full 完全访问（全自动不询问）| smart AI 自审（默认：模型标记+敏感底线）| strict 事事过问（除低危都问）。
    // 无 Flow 暴露：消费方（PlanTool）按次读取即可，无响应式订阅场景（审查 W4 收口）──
    suspend fun getConfirmMode(): String = sanitizeConfirmMode(ctx.dataStore.data.first()[K_CONFIRM_MODE])

    suspend fun setConfirmMode(mode: String) {
        editStore { p -> p[K_CONFIRM_MODE] = sanitizeConfirmMode(mode) }
    }

    suspend fun getVisionLearned(): Set<String> =
        ctx.dataStore.data.first()[K_VISION_LEARNED] ?: emptySet()

    suspend fun addVisionLearnedPkg(pkg: String) {
        if (pkg.isEmpty()) return
        editStore { p ->
            p[K_VISION_LEARNED] = (p[K_VISION_LEARNED] ?: emptySet()) + pkg
        }
    }

    // 门0 W-A3：单项移除——splash 页误记会永久退化纯视觉路线，此前只能整清
    suspend fun removeVisionLearnedPkg(pkg: String) {
        if (pkg.isEmpty()) return
        editStore { p ->
            p[K_VISION_LEARNED] = (p[K_VISION_LEARNED] ?: emptySet()) - pkg
        }
    }

    suspend fun clearVisionLearned() {
        editStore { p -> p.remove(K_VISION_LEARNED) }
    }

    suspend fun getUserBlacklist(): Set<String> =
        ctx.dataStore.data.first()[K_SCREEN_BLACKLIST] ?: emptySet()

    suspend fun addUserBlacklist(pkg: String) {
        if (pkg.isEmpty()) return
        editStore { p ->
            p[K_SCREEN_BLACKLIST] = (p[K_SCREEN_BLACKLIST] ?: emptySet()) + pkg
        }
    }

    suspend fun removeUserBlacklist(pkg: String) {
        editStore { p ->
            p[K_SCREEN_BLACKLIST] = (p[K_SCREEN_BLACKLIST] ?: emptySet()) - pkg
        }
    }

    companion object {
        const val THEME_SYSTEM = "system"
        const val THEME_LIGHT = "light"
        const val THEME_DARK = "dark"

        const val REDUCE_MOTION_SYSTEM = "system"
        const val REDUCE_MOTION_FULL = "full"
        const val REDUCE_MOTION_REDUCED = "reduced"

        fun sanitizeReduceMotion(raw: String?): String = when (raw) {
            REDUCE_MOTION_FULL, REDUCE_MOTION_REDUCED -> raw
            else -> REDUCE_MOTION_SYSTEM
        }

        /** 忆枢隐私挡位默认值（默认 free 避免偏好误脱敏）。 */
        const val PRIVACY_GEAR_DEFAULT = "free"

        /** 任务步数默认档与合法档位（默认 50 支持长链路自主探索）。 */
        const val MAX_STEPS_DEFAULT = 50
        val MAX_STEPS_OPTIONS = intArrayOf(10, 25, 50, 100)

        /** 面板底色档位：clear 通透（现状玻璃）/ soft 适中（默认，加半层实底）/ solid 实底（近不透明） */
        const val PANEL_OPACITY_CLEAR = "clear"
        const val PANEL_OPACITY_SOFT = "soft"
        const val PANEL_OPACITY_SOLID = "solid"
        const val PANEL_OPACITY_DEFAULT = PANEL_OPACITY_SOFT

        /** 执行确认档位：full 完全访问（默认全自动不询问）/ smart AI 自审 / strict 事事过问 */
        const val CONFIRM_FULL = "full"
        const val CONFIRM_SMART = "smart"
        const val CONFIRM_STRICT = "strict"
        const val CONFIRM_MODE_DEFAULT = CONFIRM_FULL

        const val EXECUTION_TRACK_A11Y = "a11y"
        const val EXECUTION_TRACK_VIRTUAL = "virtual_display"

        fun sanitizeExecutionTrack(raw: String?): String =
            if (raw == EXECUTION_TRACK_VIRTUAL) EXECUTION_TRACK_VIRTUAL else EXECUTION_TRACK_A11Y

        fun sanitizeConfirmMode(raw: String?): String =
            if (raw == CONFIRM_FULL || raw == CONFIRM_SMART || raw == CONFIRM_STRICT) raw
            else CONFIRM_MODE_DEFAULT

        fun sanitizePanelOpacity(raw: String?): String =
            if (raw == PANEL_OPACITY_CLEAR || raw == PANEL_OPACITY_SOFT || raw == PANEL_OPACITY_SOLID) raw
            else PANEL_OPACITY_DEFAULT

        fun sanitizeSearchProvider(raw: String?): String =
            if (raw == "deepseek") "deepseek" else "bing"

        fun sanitizeMaxSteps(raw: Int?): Int {
            return if (raw != null && MAX_STEPS_OPTIONS.contains(raw)) raw else MAX_STEPS_DEFAULT
        }

        private val K_BASE_URL = stringPreferencesKey("baseUrl")
        private val K_API_KEY = stringPreferencesKey("apiKey")
        private val K_MODEL = stringPreferencesKey("model")
        private val K_LONG_MODEL = stringPreferencesKey("longModel")
        private val K_AUTO_ROUTE = booleanPreferencesKey("autoRoute")
        private val K_SEARCH_PROVIDER = stringPreferencesKey("searchProvider")
        private val K_SEARCH_KEY = stringPreferencesKey("searchApiKey")
        private val K_THEME_MODE = stringPreferencesKey("themeMode")
        private val K_ACTIVE_THEME_ID = stringPreferencesKey("activeThemeId")
        private val K_CUSTOM_THEMES_JSON = stringPreferencesKey("customThemesJson")
        private val K_REDUCE_MOTION = stringPreferencesKey("reduceMotion")
        private val K_MEMORY_GEAR = stringPreferencesKey("memoryGear")
        private val K_MAX_STEPS = intPreferencesKey("maxSteps")
        private val K_SCREEN_SENSE = booleanPreferencesKey("screenSense")
        private val K_BALL_ENABLED = booleanPreferencesKey("ballEnabled")
        private val K_VISION_LEARNED = stringSetPreferencesKey("visionLearnedPkgs")
        private val K_SCREEN_BLACKLIST = stringSetPreferencesKey("screenBlacklistUser")
        private val K_PANEL_OPACITY = stringPreferencesKey("panelOpacity")
        private val K_CONFIRM_MODE = stringPreferencesKey("confirmMode")
        private val K_CLIPBOARD_INPUT_FALLBACK = booleanPreferencesKey("clipboardInputFallback")
        private val K_API_PROTOCOL = stringPreferencesKey("apiProtocol")
        private val K_VISION_MODEL = stringPreferencesKey("visionModel")
        private val K_LIGHT_MODEL = stringPreferencesKey("lightModel")
        private val K_EXECUTION_TRACK = stringPreferencesKey("executionTrack")
    }
}
