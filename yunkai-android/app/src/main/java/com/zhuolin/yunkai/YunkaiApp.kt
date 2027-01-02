package com.zhuolin.yunkai

import android.app.Application
import android.util.Log
import com.zhuolin.yunkai.memory.Migrator
import com.zhuolin.yunkai.memory.MemoryStore
import com.zhuolin.yunkai.memory.RoomMemoryStore
import com.zhuolin.yunkai.store.ConfigStore
import com.zhuolin.yunkai.store.ConversationRepo
import com.zhuolin.yunkai.store.MessageRepo
import com.zhuolin.yunkai.store.SkillRepo
import com.zhuolin.yunkai.store.YunkaiDb
import com.zhuolin.yunkai.service.screen.ActionOutcome
import com.zhuolin.yunkai.service.screen.TargetForeground
import com.zhuolin.yunkai.service.screen.TargetLaunch
import com.zhuolin.yunkai.service.screen.chooseTargetLaunch
import com.zhuolin.yunkai.service.screen.checkTargetForeground
import com.zhuolin.yunkai.ui.chat.ChatViewModel
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch
import java.io.File

// Application：Room/DataStore/Repo 单例持有 + 首启播种内置技能 + 忆枢旧记忆迁移
class YunkaiApp : Application() {
    val db: YunkaiDb by lazy { YunkaiDb.instance(this) }
    val configStore: ConfigStore by lazy { ConfigStore(this) }
    val skillRepo: SkillRepo by lazy { SkillRepo(db.skillDao()) }
    val conversationRepo: ConversationRepo by lazy { ConversationRepo(db.convDao()) }
    val messageRepo: MessageRepo by lazy { MessageRepo(db.msgDao()) }
    val memoryStore: MemoryStore by lazy { RoomMemoryStore(db) }
    val taskStateDao by lazy { db.taskStateDao() }   // M3 继续任务：到顶轨迹存取
    val chatViewModel: ChatViewModel by lazy { ChatViewModel(this) }   // 全局共享对话大脑（悬浮球面板与主界面同一实例）
    val virtualDisplayController by lazy { com.zhuolin.yunkai.service.screen.virtual.VirtualDisplayController(this) }
    private val layeredTextInput by lazy {
        com.zhuolin.yunkai.service.screen.AndroidLayeredTextInput(this, virtualDisplayController.directTextInjector)
    }

    val appScope = CoroutineScope(SupervisorJob() + Dispatchers.IO)

    // 写操作计划状态机单例（M2a）：UI（计划卡）与工具（propose_plan）共享同一实例，
    // 敏感检测与单动作执行在此注入真实实现（无障碍未开启一律 fail-closed 视为敏感/失败）。
    val writePlanExecutor: com.zhuolin.yunkai.service.screen.WritePlanExecutor by lazy {
        com.zhuolin.yunkai.service.screen.WritePlanExecutor(
            scope = appScope,
            journal = com.zhuolin.yunkai.service.screen.FileOperationJournal(
                File(filesDir, "screen-operation.pending")),
            targetReady = { target ->
                if (virtualDisplayController.isVirtualTrackSelected()) {
                    virtualDisplayController.isTargetReady(target)
                } else {
                    target.isNotBlank() && com.zhuolin.yunkai.service.screen.ScreenSenseService.instance
                        ?.activeActionPackage() == target
                }
            },
            postActionVerifier = com.zhuolin.yunkai.service.screen.AndroidPostActionVerifier(this),
            sensitiveChecker = sens@{ action ->
                virtualDisplayController.refreshTrack()
                val virtualTrack = virtualDisplayController.isVirtualTrackSelected()
                val svc = com.zhuolin.yunkai.service.screen.ScreenSenseService.instance
                    ?: return@sens "读不到当前页面（无障碍未开启），保守视为敏感"
                if (virtualTrack) {
                    if (action is com.zhuolin.yunkai.service.screen.WriteAction.OpenApp) {
                        return@sens null
                    }
                    val snap = virtualDisplayController.currentSession()
                        ?: return@sens "后台独立屏未就绪或连接已断开，保守拦截"
                    val fg = svc.readDisplay(snap.displayId)
                        ?: virtualDisplayController.topPackage(snap)?.let { it to emptyList() }
                    return@sens com.zhuolin.yunkai.service.screen.evaluateSensitiveAction(
                        action = action,
                        selfPkg = packageName,
                        foreground = fg,
                        panelTargetPkg = null,
                        userBlacklist = configStore.getUserBlacklist(),
                        panelOccluding = false,
                    )
                }
                val fg = svc.readForeground() ?: run {
                    kotlinx.coroutines.delay(150)
                    svc.readForeground()
                }
                com.zhuolin.yunkai.service.screen.evaluateSensitiveAction(
                    action = action,
                    selfPkg = packageName,
                    foreground = fg,
                    panelTargetPkg = svc.panelTargetPkg(),
                    userBlacklist = configStore.getUserBlacklist(),
                    panelOccluding = com.zhuolin.yunkai.ui.flash.FlashActivity.panelForeground,
                )
            },
            executor = exec@{ action ->
                virtualDisplayController.refreshTrack()
                if (virtualDisplayController.isVirtualTrackSelected()) {
                    return@exec virtualDisplayController.executeAction(
                        action,
                        writePlanExecutor.lastTargetPkg,
                        writePlanExecutor.resumedFromPause,
                    )
                }
                val svc = com.zhuolin.yunkai.service.screen.ScreenSenseService.instance
                    ?: return@exec ActionOutcome.TARGET_UNAVAILABLE
                if (checkTargetForeground(action, writePlanExecutor.lastTargetPkg, svc.activeActionPackage()) != TargetForeground.MATCH) {
                    return@exec ActionOutcome.TARGET_UNAVAILABLE
                }
                when (action) {
                    // M2c-T12：执行前在动作坐标画一次指示圈（Swipe 用终点），让用户看清 agent 要点哪。
                    // 传入无障碍服务 context：TYPE_ACCESSIBILITY_OVERLAY 窗口需属无障碍会话，app context 会被 WMS 拒。
                    is com.zhuolin.yunkai.service.screen.WriteAction.Tap -> {
                        com.zhuolin.yunkai.service.screen.ClickIndicator.show(svc, action.x, action.y)
                        svc.performTap(action.x.toFloat(), action.y.toFloat())
                    }
                    is com.zhuolin.yunkai.service.screen.WriteAction.LongPress -> {
                        com.zhuolin.yunkai.service.screen.ClickIndicator.show(svc, action.x, action.y)
                        svc.performLongPress(action.x.toFloat(), action.y.toFloat(), action.durMs)
                    }
                    is com.zhuolin.yunkai.service.screen.WriteAction.Swipe -> {
                        com.zhuolin.yunkai.service.screen.ClickIndicator.show(svc, action.x2, action.y2)
                        svc.performSwipe(action.x1.toFloat(), action.y1.toFloat(), action.x2.toFloat(), action.y2.toFloat(), action.durMs)
                    }
                    is com.zhuolin.yunkai.service.screen.WriteAction.Input -> {
                        val res = layeredTextInput.input(action.text)
                        if (res == ActionOutcome.COMPLETED && action.submit) {
                            kotlinx.coroutines.delay(150)
                            svc.performImeAction("search")
                        }
                        res
                    }
                    is com.zhuolin.yunkai.service.screen.WriteAction.ImeAction ->
                        svc.performImeAction(action.action)
                    is com.zhuolin.yunkai.service.screen.WriteAction.Wait -> {
                        kotlinx.coroutines.delay(action.durMs.coerceIn(50L, 15_000L))
                        ActionOutcome.COMPLETED
                    }
                    is com.zhuolin.yunkai.service.screen.WriteAction.OpenApp -> {
                        val afterConfirmation = writePlanExecutor.resumedFromPause
                        when (chooseTargetLaunch(action.pkg, svc.activeActionPackage(), afterConfirmation)) {
                            TargetLaunch.REUSE -> ActionOutcome.COMPLETED
                            TargetLaunch.STOP -> ActionOutcome.TARGET_UNAVAILABLE
                            TargetLaunch.LAUNCH -> {
                                val intent = packageManager.getLaunchIntentForPackage(action.pkg)
                                if (intent != null) {
                                    intent.addFlags(android.content.Intent.FLAG_ACTIVITY_NEW_TASK)
                                    startActivity(intent)
                                    var matched = false
                                    for (attempt in 0 until 14) {
                                        kotlinx.coroutines.delay(250)
                                        if (svc.activeActionPackage() == action.pkg) {
                                            matched = true
                                            break
                                        }
                                    }
                                    if (matched) ActionOutcome.COMPLETED else ActionOutcome.UNKNOWN
                                } else ActionOutcome.NOT_STARTED
                            }
                        }
                    }
                    is com.zhuolin.yunkai.service.screen.WriteAction.Back ->
                        if (svc.pressBack()) ActionOutcome.COMPLETED else ActionOutcome.NOT_STARTED
                    is com.zhuolin.yunkai.service.screen.WriteAction.Home ->
                        if (svc.pressHome()) ActionOutcome.COMPLETED else ActionOutcome.NOT_STARTED
                    is com.zhuolin.yunkai.service.screen.WriteAction.Finished -> ActionOutcome.COMPLETED
                }
            },
        )
    }

    override fun onCreate() {
        super.onCreate()
        // 门0 W1（2026-10-02）：全部 Activity 不可见时清 WebView 池——池是进程级单例，
        // 持有 Activity context 的 WebView 不清会泄漏；以 started 计数归零为"全部不可见"信号。
        registerActivityLifecycleCallbacks(object : ActivityLifecycleCallbacks {
            private var started = 0
            override fun onActivityStarted(activity: android.app.Activity) { started++ }
            override fun onActivityStopped(activity: android.app.Activity) {
                started = (started - 1).coerceAtLeast(0)
                if (started == 0) com.zhuolin.yunkai.ui.canvas.WebViewPool.clear()
            }
            override fun onActivityCreated(activity: android.app.Activity, savedInstanceState: android.os.Bundle?) {}
            override fun onActivityResumed(activity: android.app.Activity) {}
            override fun onActivityPaused(activity: android.app.Activity) {}
            override fun onActivitySaveInstanceState(activity: android.app.Activity, outState: android.os.Bundle) {}
            override fun onActivityDestroyed(activity: android.app.Activity) {}
        })
        // 二期 PDF 抽取：PdfBox-Android 需要初始化资源加载器（字体/编码表），否则抽文本抛错
        com.tom_roush.pdfbox.android.PDFBoxResourceLoader.init(applicationContext)
        // 消息生命周期（2026-10-07 B 治理）：开局把残留 pending 轮收为 failed——进程死亡/被杀的
        // 生成轮不再「蒸发」，失败角标+重试钮在会话流里可见（失败原因标注「应用退出」）
        appScope.launch {
            try {
                runCatching { configStore.load() }
                messageRepo.failAllPending("生成中断（应用退出）")
                // 无障碍组件禁用态自愈兜底：重置的两步组件开关若被进程死亡打断，服务卡在
                // DISABLED——系统无障碍列表从此不显示本 app，用户「去开启也找不到」
                runCatching {
                    val comp = android.content.ComponentName(this@YunkaiApp, com.zhuolin.yunkai.service.screen.ScreenSenseService::class.java)
                    if (packageManager.getComponentEnabledSetting(comp) ==
                        android.content.pm.PackageManager.COMPONENT_ENABLED_STATE_DISABLED) {
                        packageManager.setComponentEnabledSetting(
                            comp, android.content.pm.PackageManager.COMPONENT_ENABLED_STATE_ENABLED,
                            android.content.pm.PackageManager.DONT_KILL_APP,
                        )
                        Log.i(TAG, "a11y component stuck DISABLED, re-enabled")
                    }
                }
                // 归档 30 天保留期清扫（2026-10-07 会话管理）：超期归档连 messages 级联彻底删
                val purged = conversationRepo.purgeExpired(taskStateDao)
                if (purged > 0) Log.i(TAG, "purged $purged expired archived conversations")
            } catch (e: Exception) {
                Log.e(TAG, "startup cleanup failed: ${e.message}")
            }
        }
        // 首启播种内置技能（幂等：无同名行才插；失败不影响启动）
        appScope.launch {
            try {
                val builtins = listOf(
                    R.raw.skill_eli5 to "eli5",
                    R.raw.skill_goutoujunshi to "狗头军师",
                    R.raw.skill_theme to "theme",
                )
                for ((resId, name) in builtins) {
                    val text = resources.openRawResource(resId).readBytes().decodeToString()
                    skillRepo.ensureBuiltin(name, text)
                }
            } catch (e: Exception) {
                Log.e(TAG, "seedIfEmpty failed: ${e.message}")
            }
        }
        // 忆枢旧数据迁移（协议 §1.5，一次性）：filesDir/agent_memory.json 存在 → KV 迁入
        // archival（source=legacy-m2）→ 原文件改名 .bak（损坏文件也改名，视为空库）。
        // 幂等：.bak 已存在即跳过，防重复迁移出重复行；失败不影响启动（下轮再试）。
        appScope.launch {
            try {
                val legacy = File(filesDir, "agent_memory.json")
                val bak = File(filesDir, "agent_memory.json.bak")
                if (legacy.exists() && !bak.exists()) {
                    val rows = Migrator.migrate(legacy.readText())
                    // 幂等护栏（门0 审查项）：库里已有 legacy-m2 行 = 上次迁移部分成功，跳过写入防重复
                    if (!memoryStore.hasLegacyRows()) {
                        memoryStore.migrationWrite(rows)
                    }
                    if (!legacy.renameTo(bak)) {
                        Log.e(TAG, "legacy memory rename failed: $legacy")
                    }
                }
            } catch (e: Exception) {
                Log.e(TAG, "migrate legacy memory failed: ${e.message}")
            }
        }
    }

    companion object {
        private const val TAG = "yunkai"
    }
}
