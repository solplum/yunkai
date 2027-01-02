package com.zhuolin.yunkai.service.screen.virtual

import android.content.ClipData
import android.content.ClipboardManager
import android.content.ComponentName
import android.content.Context
import android.content.ServiceConnection
import android.content.pm.PackageManager
import android.os.Build
import android.os.IBinder
import android.util.Log
import android.view.Display
import android.view.KeyEvent
import com.zhuolin.yunkai.BuildConfig
import com.zhuolin.yunkai.YunkaiApp
import com.zhuolin.yunkai.service.screen.ActionOutcome
import com.zhuolin.yunkai.service.screen.DirectTextInjector
import com.zhuolin.yunkai.service.screen.FrameGrid
import com.zhuolin.yunkai.service.screen.ScreenBlacklist
import com.zhuolin.yunkai.service.screen.ScreenCaptureResult
import com.zhuolin.yunkai.service.screen.ScreenNotify
import com.zhuolin.yunkai.service.screen.ScreenSenseService
import com.zhuolin.yunkai.service.screen.TargetForeground
import com.zhuolin.yunkai.service.screen.TargetLaunch
import com.zhuolin.yunkai.service.screen.WriteAction
import com.zhuolin.yunkai.service.screen.checkTargetForeground
import com.zhuolin.yunkai.service.screen.chooseTargetLaunch
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import rikka.shizuku.Shizuku
import java.util.concurrent.atomic.AtomicLong

data class VirtualTrackStatus(
    val track: ExecutionTrack,
    val transport: ShellTransport,
    val shizukuRunning: Boolean,
    val shizukuGranted: Boolean,
    val apiSupported: Boolean,
    val displayId: Int,
)

// Coordinates Shizuku (first) / ADB helper (fallback) and API 34+ isolated VirtualDisplay execution.
class VirtualDisplayController(private val app: YunkaiApp) {
    private val sessionLock = Any()
    private val sessionGenCounter = AtomicLong(0L)

    @Volatile
    private var cachedTrack: ExecutionTrack = ExecutionTrack.MAIN_A11Y

    @Volatile
    private var shizukuShell: IVirtualScreenShell? = null

    @Volatile
    private var session: VirtualDisplaySession? = null

    @Volatile
    private var pinnedPlanSession: VirtualDisplaySession? = null

    @Volatile
    private var bindingShizuku = false

    @Volatile
    private var statusListeners = emptyList<() -> Unit>()

    private val virtualInjector = VirtualDirectTextInjector(this)
    val directTextInjector: DirectTextInjector = virtualInjector

    private val userServiceArgs by lazy {
        Shizuku.UserServiceArgs(ComponentName(app, VirtualScreenShellService::class.java))
            .daemon(false)
            .processNameSuffix("vshell")
            .debuggable(BuildConfig.DEBUG)
            .version(BuildConfig.VERSION_CODE)
    }

    private val shizukuConn = object : ServiceConnection {
        override fun onServiceConnected(name: ComponentName?, service: IBinder?) {
            bindingShizuku = false
            shizukuShell = service?.let { IVirtualScreenShell.Stub.asInterface(it) }
            Log.i(TAG, "Shizuku virtual shell connected: ${shizukuShell != null}")
            notifyListeners()
        }

        override fun onServiceDisconnected(name: ComponentName?) {
            bindingShizuku = false
            shizukuShell = null
            releaseSessionIfTransport(ShellTransport.SHIZUKU)
            notifyListeners()
        }
    }

    private val shizukuPermListener = Shizuku.OnRequestPermissionResultListener { reqCode, grantResult ->
        if (reqCode == SHIZUKU_REQ_CODE && grantResult == PackageManager.PERMISSION_GRANTED) {
            bindShizukuIfReady()
        }
        notifyListeners()
    }

    init {
        VirtualShellRegistry.setListener {
            if (VirtualShellRegistry.get() == null) {
                releaseSessionIfTransport(ShellTransport.ADB_HELPER)
            }
            notifyListeners()
        }
        runCatching {
            Shizuku.addBinderReceivedListener {
                bindShizukuIfReady()
                notifyListeners()
            }
            Shizuku.addBinderDeadListener {
                shizukuShell = null
                bindingShizuku = false
                releaseSessionIfTransport(ShellTransport.SHIZUKU)
                notifyListeners()
            }
            Shizuku.addRequestPermissionResultListener(shizukuPermListener)
        }
        app.appScope.launch {
            cachedTrack = ExecutionTrack.fromWire(app.configStore.getExecutionTrack())
            if (cachedTrack == ExecutionTrack.BACKGROUND_VIRTUAL) {
                bindShizukuIfReady()
            }
            notifyListeners()
        }
    }

    fun addStatusListener(listener: () -> Unit) {
        statusListeners = statusListeners + listener
    }

    fun removeStatusListener(listener: () -> Unit) {
        statusListeners = statusListeners.filter { it !== listener }
    }

    private fun notifyListeners() {
        statusListeners.forEach { runCatching { it.invoke() } }
    }

    fun onTrackUpdated(track: ExecutionTrack) {
        synchronized(sessionLock) {
            cachedTrack = track
            sessionGenCounter.incrementAndGet()
            if (track != ExecutionTrack.BACKGROUND_VIRTUAL) {
                pinnedPlanSession = null
                session?.release()
                session = null
            }
        }
        if (track == ExecutionTrack.BACKGROUND_VIRTUAL) {
            bindShizukuIfReady()
        }
        notifyListeners()
    }

    suspend fun refreshTrack(): ExecutionTrack {
        val loaded = ExecutionTrack.fromWire(app.configStore.getExecutionTrack())
        cachedTrack = loaded
        return loaded
    }

    fun isVirtualTrackSelected(): Boolean = cachedTrack == ExecutionTrack.BACKGROUND_VIRTUAL

    fun currentTransport(): ShellTransport {
        val s = shizukuShell
        if (s != null && runCatching { s.asBinder().isBinderAlive }.getOrDefault(false)) {
            return ShellTransport.SHIZUKU
        }
        if (VirtualShellRegistry.get() != null) {
            return ShellTransport.ADB_HELPER
        }
        return ShellTransport.NONE
    }

    private fun resolveTransportAndShell(): Pair<ShellTransport, IVirtualScreenShell>? {
        val s = shizukuShell
        if (s != null && runCatching { s.asBinder().isBinderAlive }.getOrDefault(false)) {
            return ShellTransport.SHIZUKU to s
        }
        val adb = VirtualShellRegistry.get() ?: return null
        return ShellTransport.ADB_HELPER to adb
    }

    fun isVirtualModeActive(): Boolean =
        VirtualDisplayPolicy.canUseVirtualDisplay(
            cachedTrack,
            Build.VERSION.SDK_INT,
            resolveTransportAndShell() != null,
        )

    fun currentSession(): VirtualDisplaySession? = synchronized(sessionLock) {
        val s = session
        if (s != null && s.isAlive()) s else null
    }

    fun sessionForGeneration(gen: Long): VirtualDisplaySession? = synchronized(sessionLock) {
        val s = session
        if (s != null && s.isAlive() && (gen <= 0L || s.generation == gen)) s else null
    }

    fun activeDisplayId(): Int = currentSession()?.displayId ?: Display.DEFAULT_DISPLAY

    fun status(): VirtualTrackStatus {
        val ping = runCatching { Shizuku.pingBinder() }.getOrDefault(false)
        val granted = ping && runCatching {
            Shizuku.checkSelfPermission() == PackageManager.PERMISSION_GRANTED
        }.getOrDefault(false)
        return VirtualTrackStatus(
            track = cachedTrack,
            transport = currentTransport(),
            shizukuRunning = ping,
            shizukuGranted = granted,
            apiSupported = Build.VERSION.SDK_INT >= VirtualDisplayPolicy.MIN_VIRTUAL_DISPLAY_API,
            displayId = currentSession()?.displayId ?: Display.DEFAULT_DISPLAY,
        )
    }

    fun refreshConnection() {
        bindShizukuIfReady()
        notifyListeners()
    }

    fun requestShizukuPermission(): Boolean {
        val ping = runCatching { Shizuku.pingBinder() }.getOrDefault(false)
        if (!ping) return false
        val granted = runCatching {
            Shizuku.checkSelfPermission() == PackageManager.PERMISSION_GRANTED
        }.getOrDefault(false)
        if (granted) {
            bindShizukuIfReady()
            return true
        }
        return runCatching {
            Shizuku.requestPermission(SHIZUKU_REQ_CODE)
            true
        }.getOrDefault(false)
    }

    fun bindShizukuIfReady() {
        if (Build.VERSION.SDK_INT < VirtualDisplayPolicy.MIN_VIRTUAL_DISPLAY_API) return
        if (shizukuShell != null || bindingShizuku) return
        val ping = runCatching { Shizuku.pingBinder() }.getOrDefault(false)
        if (!ping) return
        val granted = runCatching {
            Shizuku.checkSelfPermission() == PackageManager.PERMISSION_GRANTED
        }.getOrDefault(false)
        if (!granted) return
        bindingShizuku = true
        runCatching { Shizuku.bindUserService(userServiceArgs, shizukuConn) }
            .onFailure {
                bindingShizuku = false
                Log.w(TAG, "bindUserService failed: ${it.message}")
            }
    }

    fun copyAdbCommand(): String {
        val cmd = VirtualDisplayPolicy.buildAdbLaunchCommand(
            app.packageName,
            VirtualShellNonceGate.currentOrIssue(),
        )
        val cm = app.getSystemService(Context.CLIPBOARD_SERVICE) as? ClipboardManager
        cm?.setPrimaryClip(ClipData.newPlainText("yunkai_adb_cmd", cmd))
        return cmd
    }

    fun ensureDisplaySession(): VirtualDisplaySession? {
        if (Build.VERSION.SDK_INT < VirtualDisplayPolicy.MIN_VIRTUAL_DISPLAY_API) return null
        val dm = app.resources.displayMetrics
        return synchronized(sessionLock) {
            if (cachedTrack != ExecutionTrack.BACKGROUND_VIRTUAL) return@synchronized null
            val cur = session
            if (cur != null && cur.isAlive()) return@synchronized cur
            cur?.release()
            session = null
            val (transport, shell) = resolveTransportAndShell() ?: return@synchronized null
            val gen = sessionGenCounter.incrementAndGet()
            val created = runCatching {
                VirtualDisplaySession(shell, transport, gen, dm.widthPixels, dm.heightPixels, dm.densityDpi)
            }.onFailure {
                Log.e(TAG, "create VirtualDisplaySession failed: ${it.message}")
            }.getOrNull() ?: return@synchronized null
            if (cachedTrack != ExecutionTrack.BACKGROUND_VIRTUAL || !created.isAlive()) {
                created.release()
                return@synchronized null
            }
            session = created
            created
        }.also { if (it != null) notifyListeners() }
    }

    fun releaseSession() {
        synchronized(sessionLock) {
            pinnedPlanSession = null
            session?.release()
            session = null
        }
        notifyListeners()
    }

    private fun releaseSessionIfTransport(transport: ShellTransport) {
        var changed = false
        synchronized(sessionLock) {
            if (session?.transport == transport) {
                pinnedPlanSession = null
                session?.release()
                session = null
                changed = true
            }
        }
        if (changed) notifyListeners()
    }

    fun openApp(pkg: String): VirtualLaunchResult {
        if (!isVirtualModeActive()) return VirtualLaunchResult.UNAVAILABLE
        val curSession = ensureDisplaySession() ?: return VirtualLaunchResult.ERROR
        pinnedPlanSession = curSession
        curSession.markTransition()
        val code = runCatching { curSession.shell.startApp(curSession.displayId, pkg) }
            .getOrDefault(VirtualLaunchResult.START_ERROR)
        return VirtualLaunchResult.fromWireCode(code)
    }

    fun isTargetReady(targetPkg: String, expectedSessionGen: Long = 0L): Boolean {
        if (targetPkg.isBlank() || !isVirtualTrackSelected()) return false
        val curSession = sessionForGeneration(expectedSessionGen) ?: return false
        val onMain = runCatching { curSession.shell.isInUseOnMainScreen(targetPkg) }.getOrDefault(true)
        if (onMain) return false
        val top = topPackage(curSession)
        if (top == targetPkg) return true
        val svcPkg = ScreenSenseService.instance?.readDisplay(curSession.displayId)?.first
        return svcPkg == targetPkg
    }

    fun topPackage(snap: VirtualDisplaySession? = currentSession()): String? {
        val s = snap ?: return null
        if (!s.isAlive()) return null
        return runCatching { s.shell.topPackage(s.displayId) }.getOrNull()
    }

    suspend fun captureScreenDetailed(snap: VirtualDisplaySession? = currentSession()): ScreenCaptureResult {
        val s = snap ?: return ScreenCaptureResult.Failed(-1, "后台独立屏未就绪")
        if (!s.isAlive()) return ScreenCaptureResult.Failed(-1, "后台独立屏连接已断开")
        val first = s.waitForFreshFrame(timeoutMs = 1_200L)
            ?: return ScreenCaptureResult.Failed(-1, "后台独立屏暂未收到新渲染帧")
        val firstBlack = FrameGrid.isMostlyBlack(first.bitmap.width, first.bitmap.height) { x, y ->
            first.bitmap.getPixel(x, y)
        }
        if (!firstBlack) return ScreenCaptureResult.Ok(first.bitmap)

        first.bitmap.recycle()
        // Wait past typical window-open crossfade (~700ms) so activity transitions aren't misread as FLAG_SECURE.
        delay(750L)
        val second = s.waitForFreshFrame(minSeq = first.seq, timeoutMs = 450L)
            ?: s.latestFrameIfFresh(minSeq = 0L)
            ?: return ScreenCaptureResult.Failed(-1, "后台独立屏渲染帧停滞，无法确认页面内容")
        val secondBlack = FrameGrid.isMostlyBlack(second.bitmap.width, second.bitmap.height) { x, y ->
            second.bitmap.getPixel(x, y)
        }
        if (!secondBlack) return ScreenCaptureResult.Ok(second.bitmap)

        second.bitmap.recycle()
        val pkg = topPackage(s)
        return if (VirtualDisplayPolicy.isSecureBlackFrame(firstBlack, secondBlack, pkg)) {
            Log.w(TAG, "captureScreenDetailed SecureBlocked pkg=$pkg")
            ScreenCaptureResult.SecureBlocked("后台独立屏检测到防截屏画面（FLAG_SECURE），已切回主屏等待人工接管")
        } else {
            ScreenCaptureResult.Failed(-1, "后台独立屏连续黑屏且无法识别当前应用")
        }
    }

    suspend fun handoffSecureToMainScreen(snap: VirtualDisplaySession?, pkg: String): Boolean {
        val target = snap ?: currentSession()
        val ownsSession = synchronized(sessionLock) {
            if (target == null) false
            else if (session === target) {
                pinnedPlanSession = null
                session = null
                true
            } else {
                false
            }
        }
        if (target != null && !ownsSession) {
            Log.w(TAG, "skipping stale secure handoff for pkg=$pkg gen=${target.generation}")
            return false
        }
        val userBl = runCatching { app.configStore.getUserBlacklist() }.getOrNull()
        val moved = if (target != null && userBl != null && pkg.isNotBlank() &&
            !ScreenBlacklist.isBlocked(pkg, userBl)
        ) {
            withContext(Dispatchers.IO) {
                runCatching { target.shell.moveToMainDisplay(target.displayId, pkg) }.getOrDefault(false)
            }
        } else {
            target?.release()
            false
        }
        target?.release()
        notifyListeners()
        ScreenNotify.notifyTakeover(
            app,
            "云开需要人工接管",
            "后台独立屏遇到防截屏界面${if (pkg.isNotEmpty()) "（$pkg）" else ""}，已释放虚拟屏等待您手动操作。",
        )
        return moved
    }

    fun tap(snap: VirtualDisplaySession, x: Int, y: Int): ActionOutcome {
        if (!snap.isAlive()) return ActionOutcome.TARGET_UNAVAILABLE
        snap.markTransition()
        return if (runCatching { snap.shell.injectTap(snap.displayId, x, y) }.getOrDefault(false)) {
            ActionOutcome.COMPLETED
        } else {
            ActionOutcome.NOT_STARTED
        }
    }

    fun swipe(snap: VirtualDisplaySession, x1: Int, y1: Int, x2: Int, y2: Int, durMs: Int): ActionOutcome {
        if (!snap.isAlive()) return ActionOutcome.TARGET_UNAVAILABLE
        snap.markTransition()
        return if (runCatching { snap.shell.injectSwipe(snap.displayId, x1, y1, x2, y2, durMs) }.getOrDefault(false)) {
            ActionOutcome.COMPLETED
        } else {
            ActionOutcome.NOT_STARTED
        }
    }

    fun pressBack(snap: VirtualDisplaySession): Boolean {
        if (!snap.isAlive()) return false
        snap.markTransition()
        return runCatching { snap.shell.injectKeyEvent(snap.displayId, KeyEvent.KEYCODE_BACK) }.getOrDefault(false)
    }

    fun pressHome(snap: VirtualDisplaySession): Boolean {
        if (!snap.isAlive()) return false
        snap.markTransition()
        return runCatching { snap.shell.injectKeyEvent(snap.displayId, KeyEvent.KEYCODE_HOME) }.getOrDefault(false)
    }

    suspend fun executeAction(
        action: WriteAction,
        expectedTargetPkg: String,
        resumedFromPause: Boolean,
        expectedSessionGen: Long = 0L,
    ): ActionOutcome {
        if (!isVirtualTrackSelected()) return ActionOutcome.TARGET_UNAVAILABLE
        if (action is WriteAction.OpenApp) {
            val cur = currentSession()
            val curPkg = cur?.let { ScreenSenseService.instance?.readDisplay(it.displayId)?.first ?: topPackage(it) }
            return when (chooseTargetLaunch(action.pkg, curPkg, resumedFromPause)) {
                TargetLaunch.REUSE -> ActionOutcome.COMPLETED
                TargetLaunch.STOP -> ActionOutcome.TARGET_UNAVAILABLE
                TargetLaunch.LAUNCH -> when (openApp(action.pkg)) {
                    VirtualLaunchResult.OK -> {
                        val launched = currentSession() ?: return ActionOutcome.TARGET_UNAVAILABLE
                        repeat(14) {
                            delay(250)
                            if (isTargetReady(action.pkg, launched.generation)) return ActionOutcome.COMPLETED
                        }
                        ActionOutcome.UNKNOWN
                    }
                    VirtualLaunchResult.IN_USE_ON_MAIN,
                    VirtualLaunchResult.IN_USE_BY_OTHER,
                    VirtualLaunchResult.UNAVAILABLE -> ActionOutcome.TARGET_UNAVAILABLE
                    VirtualLaunchResult.NOT_FOUND,
                    VirtualLaunchResult.ERROR -> ActionOutcome.NOT_STARTED
                }
            }
        }

        val snap = (if (expectedSessionGen > 0L) sessionForGeneration(expectedSessionGen) else pinnedPlanSession?.takeIf { it.isAlive() })
            ?: return ActionOutcome.TARGET_UNAVAILABLE
        val curPkg = ScreenSenseService.instance?.readDisplay(snap.displayId)?.first ?: topPackage(snap)
        if (checkTargetForeground(action, expectedTargetPkg, curPkg) != TargetForeground.MATCH) {
            return ActionOutcome.TARGET_UNAVAILABLE
        }
        return when (action) {
            is WriteAction.Tap -> tap(snap, action.x, action.y)
            is WriteAction.LongPress -> swipe(snap, action.x, action.y, action.x, action.y, action.durMs.coerceIn(500L, 5_000L).toInt())
            is WriteAction.Swipe -> swipe(snap, action.x1, action.y1, action.x2, action.y2, action.durMs.coerceIn(80L, 3_000L).toInt())
            is WriteAction.Input -> {
                val res = virtualInjector.injectIntoSession(snap, action.text, expectedTargetPkg)
                if (res == ActionOutcome.COMPLETED && action.submit) {
                    runCatching { snap.shell.injectKeyEvent(snap.displayId, KeyEvent.KEYCODE_ENTER) }
                }
                res
            }
            is WriteAction.ImeAction ->
                if (runCatching { snap.shell.injectKeyEvent(snap.displayId, KeyEvent.KEYCODE_ENTER) }.getOrDefault(false))
                    ActionOutcome.COMPLETED else ActionOutcome.NOT_STARTED
            is WriteAction.Wait -> {
                delay(action.durMs.coerceIn(50L, 15_000L))
                ActionOutcome.COMPLETED
            }
            is WriteAction.Back -> if (pressBack(snap)) ActionOutcome.COMPLETED else ActionOutcome.NOT_STARTED
            is WriteAction.Home -> if (pressHome(snap)) ActionOutcome.COMPLETED else ActionOutcome.NOT_STARTED
            is WriteAction.Finished -> ActionOutcome.COMPLETED
            is WriteAction.OpenApp -> ActionOutcome.COMPLETED
        }
    }

    private companion object {
        const val TAG = "yunkai-vctrl"
        const val SHIZUKU_REQ_CODE = 2001
    }
}
