package com.zhuolin.yunkai.ui.settings

// 屏幕感知卡片（自 SettingsScreen 拆出，门0 W-B4 单文件 500 行收口）：
// 总开关 + 无障碍状态行（1.5s 轮询）+ 屏蔽应用管理入口 + 悬浮球长期开关。
// 写入全部挂 appScope（W-B3 同族：页面退出不丢写入）。
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.zhuolin.yunkai.YunkaiApp
import com.zhuolin.yunkai.service.screen.ScreenSenseService
import com.zhuolin.yunkai.service.screen.virtual.ExecutionTrack
import com.zhuolin.yunkai.service.screen.virtual.ShellTransport
import com.zhuolin.yunkai.store.ConfigStore
import com.zhuolin.yunkai.ui.components.InkSwitch
import com.zhuolin.yunkai.ui.components.VectorChevronIcon
import com.zhuolin.yunkai.ui.theme.LocalGlassScheme
import com.zhuolin.yunkai.ui.theme.TextFaint
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

@Composable
internal fun ScreenSenseCard() {
    val app = LocalContext.current.applicationContext as YunkaiApp
    val context = LocalContext.current
    val glass = LocalGlassScheme.current
    var screenSense by remember { mutableStateOf(false) }
    var a11yReady by remember { mutableStateOf(false) }
    var privacyOpen by remember { mutableStateOf(false) } // 屏蔽应用管理弹窗（M2b 收尾）
    LaunchedEffect(Unit) {
        screenSense = app.configStore.getScreenSense()
        // 轻量轮询：从系统设置授权回来后状态自动跟上（页面存活时 1.5s 一次，成本可忽略）
        while (true) {
            a11yReady = ScreenSenseService.ready
            delay(1500)
        }
    }
    GlassCard {
        Row(
            verticalAlignment = Alignment.CenterVertically,
            modifier = Modifier.heightIn(min = 48.dp),
        ) {
            Text("屏幕感知", fontSize = 15.sp, modifier = Modifier.weight(1f))
            InkSwitch(checked = screenSense, onCheckedChange = { on ->
                screenSense = on
                // 写入挂 appScope（app 级存活）：rememberCoroutineScope 随页面退出取消，
                // 未落盘的写入会静默丢失（真 bug：拨开关后立刻退出=设置回退）
                app.appScope.launch { app.configStore.setScreenSense(on) }
                if (on) {
                    // 悬浮球随总开关出现（主战场入口，M2b）；点按唤起闪问面板（T9b：拉起透明 FlashActivity）
                    // 显式重开 = 用户要球回来：清掉「拖底删除圈」的单次隐藏标记（2026-10-02）
                    com.zhuolin.yunkai.service.screen.FloatingBall.clearSessionHidden()
                    com.zhuolin.yunkai.service.screen.FloatingBall.show(context) {
                        com.zhuolin.yunkai.ui.flash.FlashPanelLauncher.launch(context)
                    }
                } else {
                    // 开关关闭即移除悬浮球（原 ProjectionService.stop 联动已随该服务下线，此处只留悬浮球）
                    com.zhuolin.yunkai.service.screen.FloatingBall.remove()
                }
            })
        }
        Text("开启后 agent 可列出/打开应用并读取屏幕：文字走无障碍节点树，图片与自绘应用走截图视觉", fontSize = 12.sp, color = TextFaint)
        Text("隐私：银行/支付类默认不读；密码框内容永不上传；截屏随无障碍自动可用", fontSize = 12.sp, color = TextFaint)
        Row(
            verticalAlignment = Alignment.CenterVertically,
            modifier = Modifier.fillMaxWidth().clickable { privacyOpen = true },
        ) {
            Text("屏蔽应用管理", fontSize = 14.sp, color = glass.textHi, modifier = Modifier.weight(1f))
            VectorChevronIcon(color = glass.textLow, size = 14.dp, rotationDeg = 180f)
        }
        Row(
            verticalAlignment = Alignment.CenterVertically,
            modifier = Modifier.heightIn(min = 48.dp),
        ) {
            Text(
                "无障碍读屏", fontSize = 14.sp, modifier = Modifier.weight(1f),
                color = if (a11yReady) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.onSurface,
            )
            Text(if (a11yReady) "已开启" else "未开启", fontSize = 12.sp, color = TextFaint)
            if (!a11yReady) {
                TextButton(onClick = {
                    context.startActivity(
                        android.content.Intent(android.provider.Settings.ACTION_ACCESSIBILITY_SETTINGS)
                            .addFlags(android.content.Intent.FLAG_ACTIVITY_NEW_TASK),
                    )
                }) { Text("去开启", color = glass.accent) }
            }
        }
        // ── 悬浮球长期开关（2026-10-02）：持久化 DataStore，与拖底删除圈的"单次隐藏"分层——
        // 这里管"球存不存在"（重启仍在），拖底关闭管"本次先不见"（重启回来）。
        // 前置：屏幕感知总开关关闭时球无从谈起（行隐藏）。
        if (screenSense) {
            var ballEnabled by remember { mutableStateOf(true) }
            LaunchedEffect(Unit) { ballEnabled = app.configStore.getBallEnabled() }
            Row(
                verticalAlignment = Alignment.CenterVertically,
                modifier = Modifier.padding(top = 4.dp),
            ) {
                Text("悬浮球", fontSize = 14.sp, modifier = Modifier.weight(1f))
                InkSwitch(
                    checked = ballEnabled,
                    onCheckedChange = { on ->
                        ballEnabled = on
                        // 写入挂 appScope：NonCancellable（ConfigStore.editStore）保落盘
                        app.appScope.launch { app.configStore.setBallEnabled(on) }
                        if (on) {
                            // 显式开 = 用户要球：清单次隐藏标记
                            com.zhuolin.yunkai.service.screen.FloatingBall.clearSessionHidden()
                            com.zhuolin.yunkai.service.screen.FloatingBall.show(context) {
                                com.zhuolin.yunkai.ui.flash.FlashPanelLauncher.launch(context)
                            }
                        } else {
                            com.zhuolin.yunkai.service.screen.FloatingBall.remove()
                        }
                    },
                )
            }
            var clipboardFallback by remember { mutableStateOf(true) }
            LaunchedEffect(Unit) { clipboardFallback = app.configStore.getClipboardInputFallback() }
            Row(
                verticalAlignment = Alignment.CenterVertically,
                modifier = Modifier.padding(top = 4.dp),
            ) {
                Text("自绘/网页输入框剪贴板回退", fontSize = 14.sp, modifier = Modifier.weight(1f))
                InkSwitch(
                    checked = clipboardFallback,
                    onCheckedChange = { on ->
                        clipboardFallback = on
                        app.appScope.launch { app.configStore.setClipboardInputFallback(on) }
                    },
                )
            }
            Text(
                "默认开启；常规输入失败时自动暂借剪贴板粘贴中文并尝试还原原内容",
                fontSize = 12.sp,
                color = TextFaint,
            )

            var virtualStatus by remember { mutableStateOf(app.virtualDisplayController.status()) }
            var virtualEnabled by remember { mutableStateOf(false) }
            LaunchedEffect(Unit) {
                virtualEnabled = app.configStore.getExecutionTrack() == ConfigStore.EXECUTION_TRACK_VIRTUAL
                virtualStatus = app.virtualDisplayController.status()
            }
            DisposableEffect(Unit) {
                val listener = { virtualStatus = app.virtualDisplayController.status() }
                app.virtualDisplayController.addStatusListener(listener)
                onDispose { app.virtualDisplayController.removeStatusListener(listener) }
            }
            Row(
                verticalAlignment = Alignment.CenterVertically,
                modifier = Modifier.padding(top = 6.dp),
            ) {
                Text("后台独立屏增强模式（API 34+）", fontSize = 14.sp, modifier = Modifier.weight(1f))
                InkSwitch(
                    checked = virtualEnabled,
                    enabled = virtualStatus.apiSupported,
                    onCheckedChange = { on ->
                        virtualEnabled = on
                        val track = if (on) ExecutionTrack.BACKGROUND_VIRTUAL else ExecutionTrack.MAIN_A11Y
                        app.virtualDisplayController.onTrackUpdated(track)
                        app.appScope.launch { app.configStore.setExecutionTrack(track.wire) }
                    },
                )
            }
            val transportLabel = when {
                !virtualStatus.apiSupported -> "当前系统低于 Android 14，仅支持无障碍主屏"
                virtualStatus.transport == ShellTransport.SHIZUKU ->
                    "Shizuku 已连接" + if (virtualStatus.displayId > 0) "（屏 #${virtualStatus.displayId}）" else ""
                virtualStatus.transport == ShellTransport.ADB_HELPER ->
                    "ADB 助手已连接" + if (virtualStatus.displayId > 0) "（屏 #${virtualStatus.displayId}）" else ""
                else -> "未连接（请授权 Shizuku / 启动 ADB 助手，或关闭以使用主屏）"
            }
            Text("执行通道：$transportLabel", fontSize = 12.sp, color = TextFaint)
            if (virtualEnabled && virtualStatus.apiSupported) {
                Row(
                    modifier = Modifier.fillMaxWidth().padding(top = 2.dp),
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    OutlinedButton(
                        onClick = {
                            val ok = app.virtualDisplayController.requestShizukuPermission()
                            val msg = if (ok) "已检查/请求 Shizuku 授权" else "未检测到 Shizuku 服务运行"
                            android.widget.Toast.makeText(context, msg, android.widget.Toast.LENGTH_SHORT).show()
                        },
                        border = BorderStroke(1.dp, glass.glassBorder),
                        colors = ButtonDefaults.outlinedButtonColors(contentColor = glass.textHi),
                    ) { Text("授权 Shizuku", fontSize = 12.sp) }
                    OutlinedButton(
                        onClick = {
                            app.virtualDisplayController.copyAdbCommand()
                            android.widget.Toast.makeText(context, "已复制无线 ADB 助手启动命令", android.widget.Toast.LENGTH_SHORT).show()
                        },
                        border = BorderStroke(1.dp, glass.glassBorder),
                        colors = ButtonDefaults.outlinedButtonColors(contentColor = glass.textHi),
                    ) { Text("复制无线 ADB 命令", fontSize = 12.sp) }
                }
                if (virtualStatus.displayId > 0) {
                    TextButton(onClick = { app.virtualDisplayController.releaseSession() }) {
                        Text("释放后台虚拟屏", color = glass.accent, fontSize = 12.sp)
                    }
                }
            }
        }
    }

    if (privacyOpen) ScreenPrivacyDialog(glass = glass, onClose = { privacyOpen = false })
}
