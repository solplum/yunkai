package com.zhuolin.yunkai.ui.settings

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.zhuolin.yunkai.store.ConfigStore
import com.zhuolin.yunkai.ui.components.LeafTabOption
import com.zhuolin.yunkai.ui.components.LeafTabs
import com.zhuolin.yunkai.ui.components.PlanPicker
import com.zhuolin.yunkai.ui.components.PlanPickerOption
import com.zhuolin.yunkai.ui.components.VectorTrashIcon
import com.zhuolin.yunkai.ui.theme.DEFAULT_THEME_ID
import com.zhuolin.yunkai.ui.theme.DarkGlass
import com.zhuolin.yunkai.ui.theme.GlassTokens
import com.zhuolin.yunkai.ui.theme.LightGlass
import com.zhuolin.yunkai.ui.theme.LocalGlassScheme
import com.zhuolin.yunkai.ui.theme.ThemeSpec
import com.zhuolin.yunkai.ui.theme.deriveGlassScheme

@Composable
internal fun AppearanceThemeCard(
    themeMode: String,
    activeThemeId: String,
    customThemes: List<ThemeSpec>,
    reduceMotion: String,
    panelOpacity: String,
    effectiveDark: Boolean,
    onPickThemeMode: (String) -> Unit,
    onApplyTheme: (String) -> Unit,
    onDeleteTheme: (ThemeSpec) -> Unit,
    onResetDefault: () -> Unit,
    onPickReduceMotion: (String) -> Unit,
    onPickPanelOpacity: (String) -> Unit,
) {
    val glass = LocalGlassScheme.current
    val baseScheme = if (effectiveDark) DarkGlass else LightGlass
    val options = remember(customThemes, effectiveDark) {
        buildList {
            add(
                PlanPickerOption(
                    value = DEFAULT_THEME_ID,
                    title = "极简基座",
                    subtitle = if (effectiveDark) "高级黑 · 哑光单色" else "高级白 · 哑光单色",
                    swatchBg = baseScheme.paperBase,
                    swatchCard = baseScheme.glassBg,
                    swatchAccent = baseScheme.accent,
                    swatchText = baseScheme.textHi,
                ),
            )
            for (spec in customThemes) {
                val derived = deriveGlassScheme(spec).scheme
                add(
                    PlanPickerOption(
                        value = spec.id,
                        title = spec.label,
                        subtitle = "${if (derived.isDark) "深色" else "浅色"} · ${spec.id}",
                        swatchBg = derived.paperBase,
                        swatchCard = derived.glassBg,
                        swatchAccent = derived.accent,
                        swatchText = derived.textHi,
                    ),
                )
            }
        }
    }

    GlassCard {
        Text("外观与动效", fontSize = 16.sp, fontWeight = FontWeight.Medium, color = glass.textHi)

        FieldLabel("明暗模式")
        LeafTabs(
            options = listOf(
                LeafTabOption(ConfigStore.THEME_SYSTEM, "跟随系统"),
                LeafTabOption(ConfigStore.THEME_LIGHT, "高级白"),
                LeafTabOption(ConfigStore.THEME_DARK, "高级黑"),
            ),
            selected = themeMode,
            onSelect = onPickThemeMode,
        )

        Row(modifier = Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
            FieldLabel("主题方案")
            androidx.compose.foundation.layout.Spacer(Modifier.weight(1f))
            if (activeThemeId != DEFAULT_THEME_ID) {
                Text(
                    "重置默认",
                    fontSize = 12.sp,
                    color = glass.accent,
                    modifier = Modifier
                        .clip(RoundedCornerShape(8.dp))
                        .clickable(onClick = onResetDefault)
                        .padding(horizontal = 6.dp, vertical = 3.dp),
                )
            }
        }
        PlanPicker(
            options = options,
            selected = activeThemeId,
            onSelect = onApplyTheme,
        )

        if (customThemes.isNotEmpty()) {
            val activeCustom = customThemes.firstOrNull { it.id == activeThemeId }
            Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                customThemes.forEach { spec ->
                    val isCurrent = spec.id == activeCustom?.id
                    Row(
                        modifier = Modifier.fillMaxWidth().padding(vertical = 2.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                    ) {
                        Text(
                            spec.label,
                            fontSize = 12.5.sp,
                            color = if (isCurrent) glass.textHi else glass.textMid,
                            fontWeight = if (isCurrent) FontWeight.Medium else FontWeight.Normal,
                            modifier = Modifier.weight(1f),
                        )
                        if (!isCurrent) {
                            Text(
                                "应用",
                                fontSize = 12.sp,
                                color = glass.accent,
                                modifier = Modifier
                                    .clip(RoundedCornerShape(6.dp))
                                    .clickable { onApplyTheme(spec.id) }
                                    .padding(horizontal = 6.dp, vertical = 3.dp),
                            )
                        }
                        BoxDeleteAction { onDeleteTheme(spec) }
                    }
                }
            }
        }

        Text(
            "在对话中发送 @theme 即可创建或修改自定义主题，自动执行 WCAG 对比度校验",
            fontSize = 11.sp,
            color = glass.textLow,
        )

        HorizontalDivider(thickness = GlassTokens.BORDER_W.dp, color = glass.glassBorderSubtle)

        FieldLabel("动态效果")
        LeafTabs(
            options = listOf(
                LeafTabOption(ConfigStore.REDUCE_MOTION_SYSTEM, "跟随系统"),
                LeafTabOption(ConfigStore.REDUCE_MOTION_FULL, "完整"),
                LeafTabOption(ConfigStore.REDUCE_MOTION_REDUCED, "减弱"),
            ),
            selected = reduceMotion,
            onSelect = onPickReduceMotion,
        )

        FieldLabel("面板底色")
        LeafTabs(
            options = listOf(
                LeafTabOption(ConfigStore.PANEL_OPACITY_CLEAR, "通透"),
                LeafTabOption(ConfigStore.PANEL_OPACITY_SOFT, "柔和"),
                LeafTabOption(ConfigStore.PANEL_OPACITY_SOLID, "实底"),
            ),
            selected = panelOpacity,
            onSelect = onPickPanelOpacity,
        )
        Text("悬浮面板叠加在其它应用上时的底色浓度，默认「柔和」", fontSize = 11.sp, color = glass.textLow)
    }
}

@Composable
private fun BoxDeleteAction(onClick: () -> Unit) {
    val glass = LocalGlassScheme.current
    androidx.compose.foundation.layout.Box(
        modifier = Modifier
            .clip(RoundedCornerShape(6.dp))
            .clickable(onClick = onClick)
            .padding(5.dp),
        contentAlignment = Alignment.Center,
    ) {
        VectorTrashIcon(color = glass.errorAccent, size = 14.dp)
    }
}
