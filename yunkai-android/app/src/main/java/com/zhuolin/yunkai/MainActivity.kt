package com.zhuolin.yunkai

import android.graphics.Color
import android.os.Build
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.SystemBarStyle
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalView
import androidx.core.view.WindowCompat
import com.zhuolin.yunkai.store.ConfigStore
import com.zhuolin.yunkai.ui.NavRoot
import com.zhuolin.yunkai.ui.theme.DEFAULT_THEME_ID
import com.zhuolin.yunkai.ui.theme.WallpaperLayer
import com.zhuolin.yunkai.ui.theme.YunkaiTheme
import com.zhuolin.yunkai.ui.theme.resolveGlassScheme

class MainActivity : ComponentActivity() {
    companion object {
        // 前后台旗标（Q7）：后台时工具进度/结果走系统通知送达，前台不打扰
        @Volatile
        var activityForeground: Boolean = false
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        val store = ConfigStore(applicationContext)
        // POST_NOTIFICATIONS（API 33+）：屏幕感知后台进度/结果通知需要；拒绝则通知静默降级，不影响主流程
        if (Build.VERSION.SDK_INT >= 33) {
            requestPermissions(arrayOf(android.Manifest.permission.POST_NOTIFICATIONS), 41)
        }
        setContent {
            val mode by store.themeModeFlow.collectAsState(initial = ConfigStore.THEME_SYSTEM)
            val systemDark = isSystemInDarkTheme()
            val dark = when (mode) {
                ConfigStore.THEME_DARK -> true
                ConfigStore.THEME_LIGHT -> false
                else -> systemDark
            }
            val activeThemeId by store.activeThemeIdFlow.collectAsState(initial = DEFAULT_THEME_ID)
            val customThemes by store.customThemesFlow.collectAsState(initial = emptyList())
            val reduceMotion by store.reduceMotionFlow.collectAsState(initial = ConfigStore.REDUCE_MOTION_SYSTEM)
            val effectiveDark = resolveGlassScheme(dark, activeThemeId, customThemes).isDark
            val view = LocalView.current
            LaunchedEffect(effectiveDark) {
                val bar = if (effectiveDark) SystemBarStyle.dark(Color.TRANSPARENT)
                else SystemBarStyle.light(Color.TRANSPARENT, Color.TRANSPARENT)
                this@MainActivity.enableEdgeToEdge(statusBarStyle = bar, navigationBarStyle = bar)
            }
            SideEffect {
                WindowCompat.getInsetsController(window, view).apply {
                    isAppearanceLightStatusBars = !effectiveDark
                    isAppearanceLightNavigationBars = !effectiveDark
                }
            }
            YunkaiTheme(
                darkTheme = dark,
                activeThemeId = activeThemeId,
                customThemes = customThemes,
                reduceMotion = reduceMotion,
            ) {
                Box(Modifier.fillMaxSize()) {
                    WallpaperLayer()
                    NavRoot()
                }
            }
        }
    }

    override fun onResume() {
        super.onResume()
        activityForeground = true
        // 回前台即清后台进度通知（Q7：前台有完整时间线，通知残留是噪音）
        com.zhuolin.yunkai.service.screen.ScreenNotify.cancelProgress(applicationContext)
    }

    override fun onPause() {
        super.onPause()
        activityForeground = false
    }
}
