package com.zhuolin.yunkai.ui.settings

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.Card
import androidx.compose.material3.CardDefaults
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.viewmodel.compose.viewModel
import androidx.lifecycle.viewmodel.initializer
import androidx.lifecycle.viewmodel.viewModelFactory
import com.zhuolin.yunkai.R
import com.zhuolin.yunkai.YunkaiApp
import com.zhuolin.yunkai.store.ConfigStore
import com.zhuolin.yunkai.ui.components.FluentToastHost
import com.zhuolin.yunkai.ui.components.FluentToastState
import com.zhuolin.yunkai.ui.components.InkSwitch
import com.zhuolin.yunkai.ui.components.LeafTabOption
import com.zhuolin.yunkai.ui.components.LeafTabs
import com.zhuolin.yunkai.ui.components.VectorChevronIcon
import com.zhuolin.yunkai.ui.components.opticalRim
import com.zhuolin.yunkai.ui.theme.DEFAULT_THEME_ID
import com.zhuolin.yunkai.ui.theme.GlassTokens
import com.zhuolin.yunkai.ui.theme.LocalGlassScheme
import com.zhuolin.yunkai.ui.theme.TextFaint
import com.zhuolin.yunkai.ui.theme.TextMuted
import kotlinx.coroutines.launch

@Composable
fun SettingsScreen(
    onOpenSkills: () -> Unit = {},
    onOpenMemory: () -> Unit = {},
    onOpenArchived: () -> Unit = {},
    onBack: () -> Unit = {},
) {
    val app = LocalContext.current.applicationContext as YunkaiApp
    val vm: SettingsViewModel = viewModel(factory = viewModelFactory { initializer { SettingsViewModel(app) } })
    val context = LocalContext.current
    val glass = LocalGlassScheme.current
    val toastState = remember { FluentToastState() }

    val themeMode by app.configStore.themeModeFlow.collectAsState(initial = ConfigStore.THEME_SYSTEM)
    val activeThemeId by app.configStore.activeThemeIdFlow.collectAsState(initial = DEFAULT_THEME_ID)
    val customThemes by app.configStore.customThemesFlow.collectAsState(initial = emptyList())
    val reduceMotion by app.configStore.reduceMotionFlow.collectAsState(initial = ConfigStore.REDUCE_MOTION_SYSTEM)
    val panelOpacity by app.configStore.panelOpacityFlow.collectAsState(initial = ConfigStore.PANEL_OPACITY_DEFAULT)

    val systemDark = isSystemInDarkTheme()
    val effectiveDark = when (themeMode) {
        ConfigStore.THEME_DARK -> true
        ConfigStore.THEME_LIGHT -> false
        else -> systemDark
    }

    var maxSteps by remember { mutableStateOf(ConfigStore.MAX_STEPS_DEFAULT) }
    var confirmMode by remember { mutableStateOf(ConfigStore.CONFIRM_MODE_DEFAULT) }
    LaunchedEffect(Unit) {
        maxSteps = app.configStore.getMaxSteps()
        confirmMode = app.configStore.getConfirmMode()
    }

    Box(modifier = Modifier.fillMaxSize()) {
        Column(
            modifier = Modifier
                .fillMaxSize()
                .statusBarsPadding()
                .padding(horizontal = 18.dp, vertical = 12.dp),
            verticalArrangement = Arrangement.spacedBy(16.dp),
        ) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                Box(
                    modifier = Modifier
                        .size(34.dp)
                        .clip(CircleShape)
                        .background(glass.glassBg)
                        .opticalRim(CircleShape)
                        .semantics { contentDescription = "返回" }
                        .clickable(onClick = onBack),
                    contentAlignment = Alignment.Center,
                ) {
                    Text("返回", fontSize = 1.sp, color = glass.textHi, modifier = Modifier.alpha(0.01f))
                    VectorChevronIcon(color = glass.textHi, size = 16.dp)
                }
                Text("设置", fontSize = 24.sp, fontWeight = FontWeight.Bold, color = glass.textHi)
            }

            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .verticalScroll(rememberScrollState()),
                verticalArrangement = Arrangement.spacedBy(16.dp),
            ) {
                PermissionHealthCard()

                AppearanceThemeCard(
                    themeMode = themeMode,
                    activeThemeId = activeThemeId,
                    customThemes = customThemes,
                    reduceMotion = reduceMotion,
                    panelOpacity = panelOpacity,
                    effectiveDark = effectiveDark,
                    onPickThemeMode = { mode -> app.appScope.launch { app.configStore.setThemeMode(mode) } },
                    onApplyTheme = { id ->
                        app.appScope.launch { app.configStore.setActiveThemeId(id) }
                        toastState.show(if (id == DEFAULT_THEME_ID) "已切回极简基座" else "已切换主题")
                    },
                    onDeleteTheme = { spec ->
                        app.appScope.launch {
                            val remaining = customThemes.filterNot { it.id == spec.id }
                            app.configStore.setCustomThemes(remaining)
                            if (activeThemeId == spec.id) app.configStore.setActiveThemeId(DEFAULT_THEME_ID)
                        }
                        toastState.show("已删除「${spec.label}」")
                    },
                    onResetDefault = {
                        app.appScope.launch { app.configStore.setActiveThemeId(DEFAULT_THEME_ID) }
                        toastState.show("已重置为默认主题")
                    },
                    onPickReduceMotion = { pref -> app.appScope.launch { app.configStore.setReduceMotion(pref) } },
                    onPickPanelOpacity = { v -> app.appScope.launch { app.configStore.setPanelOpacity(v) } },
                )

                GlassCard {
                    Row(
                        modifier = Modifier.fillMaxWidth().clickable(onClick = onOpenArchived),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Text("归档", fontSize = 15.sp, color = glass.textHi, modifier = Modifier.weight(1f))
                        VectorChevronIcon(color = glass.textLow, size = 14.dp, rotationDeg = 180f)
                    }
                }

                GlassCard {
                    Text("任务", fontSize = 16.sp, fontWeight = FontWeight.Medium, color = glass.textHi)
                    FieldLabel("任务步数")
                    LeafTabs(
                        options = listOf(
                            LeafTabOption("10", "省流 10"),
                            LeafTabOption("25", "标准 25"),
                            LeafTabOption("50", "深度 50"),
                            LeafTabOption("100", "探索 100"),
                        ),
                        selected = maxSteps.toString(),
                        onSelect = { v ->
                            val n = v.toInt()
                            maxSteps = n
                            app.appScope.launch { app.configStore.setMaxSteps(n) }
                        },
                    )
                }

                GlassCard {
                    Text("执行确认", fontSize = 16.sp, fontWeight = FontWeight.Medium, color = glass.textHi)
                    FieldLabel("确认模式")
                    LeafTabs(
                        options = listOf(
                            LeafTabOption(ConfigStore.CONFIRM_FULL, "完全访问"),
                            LeafTabOption(ConfigStore.CONFIRM_SMART, "AI 自审"),
                            LeafTabOption(ConfigStore.CONFIRM_STRICT, "事事过问"),
                        ),
                        selected = confirmMode,
                        onSelect = { v ->
                            confirmMode = v
                            app.appScope.launch { app.configStore.setConfirmMode(v) }
                        },
                    )
                    Text(
                        "写操作计划的询问频率：完全访问=全自动执行（默认）；AI 自审=仅标记动作确认；事事过问=除低危操作外均先确认",
                        fontSize = 11.sp,
                        color = TextFaint,
                    )
                }

                ModelConfigCard(vm)

                GlassCard {
                    Text("联网搜索", fontSize = 16.sp, fontWeight = FontWeight.Medium, color = glass.textHi)
                    FieldLabel("搜索源")
                    LeafTabs(
                        options = listOf(
                            LeafTabOption("bing", "必应（免 Key）"),
                            LeafTabOption("deepseek", "DeepSeek"),
                        ),
                        selected = vm.searchProvider.value,
                        onSelect = { vm.searchProvider.value = it },
                    )
                    FieldLabel("搜索密钥")
                    OutlinedTextField(
                        value = vm.searchApiKey.value,
                        onValueChange = { vm.searchApiKey.value = it },
                        placeholder = { Text("DeepSeek 搜索 key（可选）") },
                        modifier = Modifier.fillMaxWidth(),
                        singleLine = true,
                        shape = RoundedCornerShape(12.dp),
                        visualTransformation = PasswordVisualTransformation(),
                        keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Password),
                    )
                    Text(
                        "必应免密钥；DeepSeek 搜索留空且大模型为官方直连时自动复用大模型密钥",
                        fontSize = 11.5.sp,
                        color = TextFaint,
                    )
                }

                GlassCard {
                    Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.fillMaxWidth()) {
                        Text("技能自动路由", fontSize = 15.sp, color = glass.textHi, modifier = Modifier.weight(1f))
                        InkSwitch(checked = vm.autoRoute.value, onCheckedChange = { vm.autoRoute.value = it })
                    }
                    Text("关=仅 @名字 手动触发技能", fontSize = 12.sp, color = TextFaint)
                }

                ScreenSenseCard()

                GlassCard {
                    Text("记忆隐私", fontSize = 16.sp, fontWeight = FontWeight.Medium, color = glass.textHi)
                    LeafTabs(
                        options = listOf(
                            LeafTabOption("strict", "严格"),
                            LeafTabOption("standard", "标准"),
                            LeafTabOption("free", "自由"),
                        ),
                        selected = vm.memoryGear.value,
                        onSelect = { gear ->
                            vm.memoryGear.value = gear
                            app.appScope.launch { app.configStore.setMemoryGear(gear) }
                        },
                    )
                    Text(
                        when (vm.memoryGear.value) {
                            "strict" -> "严格：拒存密码、证件号、卡号"
                            "standard" -> "标准：拒存证件号、卡号"
                            else -> "自由：不拦截"
                        },
                        fontSize = 11.5.sp,
                        color = TextFaint,
                    )
                }

                GlassCard {
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        modifier = Modifier.fillMaxWidth().clickable(onClick = onOpenMemory),
                    ) {
                        Text("记忆", fontSize = 15.sp, color = glass.textHi, modifier = Modifier.weight(1f))
                        VectorChevronIcon(color = glass.textLow, size = 14.dp, rotationDeg = 180f)
                    }
                }

                GlassCard {
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        modifier = Modifier.fillMaxWidth().clickable(onClick = onOpenSkills),
                    ) {
                        Text("技能库", fontSize = 15.sp, color = glass.textHi, modifier = Modifier.weight(1f))
                        VectorChevronIcon(color = glass.textLow, size = 14.dp, rotationDeg = 180f)
                    }
                }

                Button(
                    onClick = { vm.save { err -> toastState.show(err ?: "已保存") } },
                    modifier = Modifier.fillMaxWidth().height(46.dp),
                    shape = RoundedCornerShape(14.dp),
                    colors = ButtonDefaults.buttonColors(containerColor = glass.accent, contentColor = glass.onAccent),
                ) { Text("保存", fontSize = 16.sp, fontWeight = FontWeight.Medium) }

                val versionName = remember {
                    runCatching {
                        context.packageManager.getPackageInfo(context.packageName, 0).versionName
                    }.getOrNull() ?: "0.2.0"
                }
                Column(
                    modifier = Modifier.fillMaxWidth().padding(16.dp),
                    horizontalAlignment = Alignment.CenterHorizontally,
                    verticalArrangement = Arrangement.spacedBy(5.dp),
                ) {
                    Text(stringResource(R.string.app_name), fontSize = 17.sp, fontWeight = FontWeight.Medium, color = glass.textHi)
                    Text("一个安静的 AI 对话空间", fontSize = 12.sp, color = TextMuted)
                    Text("版本 $versionName", fontSize = 10.5.sp, color = TextFaint)
                }

                Spacer(Modifier.height(24.dp))
            }
        }

        FluentToastHost(
            state = toastState,
            modifier = Modifier.align(Alignment.TopCenter).statusBarsPadding().padding(top = 56.dp),
        )
    }
}

@Composable
internal fun FieldLabel(text: String) {
    Text(text, fontSize = 13.5.sp, fontWeight = FontWeight.Medium, color = LocalGlassScheme.current.textMid)
}

@Composable
internal fun GlassCard(content: @Composable () -> Unit) {
    val glass = LocalGlassScheme.current
    Card(
        modifier = Modifier.fillMaxWidth(),
        shape = RoundedCornerShape(GlassTokens.R_CARD.dp),
        colors = CardDefaults.cardColors(containerColor = glass.glassBg),
        border = BorderStroke(GlassTokens.BORDER_W.dp, glass.glassBorder),
    ) {
        Column(
            modifier = Modifier.padding(16.dp).fillMaxWidth(),
            verticalArrangement = Arrangement.spacedBy(10.dp),
        ) { content() }
    }
}
