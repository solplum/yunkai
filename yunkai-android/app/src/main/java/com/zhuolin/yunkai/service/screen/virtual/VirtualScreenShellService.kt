package com.zhuolin.yunkai.service.screen.virtual

import android.annotation.SuppressLint
import android.app.ActivityOptions
import android.app.Application
import android.app.Instrumentation
import android.content.AttributionSource
import android.content.ComponentName
import android.content.Context
import android.content.ContextWrapper
import android.content.Intent
import android.content.pm.ApplicationInfo
import android.content.pm.PackageManager
import android.hardware.display.DisplayManager
import android.hardware.display.VirtualDisplay
import android.os.Binder
import android.os.Build
import android.os.Process
import android.os.SystemClock
import android.util.Log
import android.view.Display
import android.view.InputDevice
import android.view.InputEvent
import android.view.KeyCharacterMap
import android.view.KeyEvent
import android.view.MotionEvent
import android.view.Surface
import androidx.annotation.Keep
import com.zhuolin.yunkai.BuildConfig
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicReference
import kotlin.system.exitProcess

// Privileged UID-2000/Shizuku shell service owning isolated background VirtualDisplays.
@Keep
class VirtualScreenShellService() : IVirtualScreenShell.Stub() {
    private var explicitAllowedUid: Int = -1

    internal constructor(allowedUid: Int) : this() {
        explicitAllowedUid = allowedUid
    }

    private val shellContext: Context by lazy { resolveShellContext() }

    private val displayManager: DisplayManager by lazy { createDisplayManager() }

    @SuppressLint("PrivateApi")
    private fun createDisplayManager(): DisplayManager =
        runCatching {
            DisplayManager::class.java.getDeclaredConstructor(Context::class.java)
                .apply { isAccessible = true }.newInstance(shellContext)
        }.getOrElse {
            shellContext.getSystemService(DisplayManager::class.java)
        }

    private val taskManager: Any by lazy {
        Class.forName("android.app.ActivityTaskManager").getMethod("getService").invoke(null)!!
    }

    private val expectedAppUid: Int by lazy {
        if (explicitAllowedUid > 0) explicitAllowedUid
        else runCatching {
            shellContext.packageManager.getPackageUid(BuildConfig.APPLICATION_ID, 0)
        }.getOrDefault(-1)
    }

    private val displays = HashMap<Int, VirtualDisplay>()
    private val launchLock = Any()

    private fun enforceCaller() {
        val calling = Binder.getCallingUid()
        if (calling == Process.myUid()) return
        val expected = expectedAppUid
        if (expected <= 0 || calling != expected) {
            throw SecurityException("Unauthorized caller uid=$calling expected=$expected")
        }
    }

    private fun ownDisplay(displayId: Int): Boolean = synchronized(displays) { displayId in displays }

    override fun createDisplay(surface: Surface, width: Int, height: Int, dpi: Int): Int {
        enforceCaller()
        return try {
            val flags = VirtualDisplayPolicy.computeDisplayFlags(Build.VERSION.SDK_INT)
            val vd = displayManager.createVirtualDisplay("yunkai-vdisplay", width, height, dpi, surface, flags)
            val id = vd.display.displayId
            synchronized(displays) { displays[id] = vd }
            setLocalImePolicy(id)
            id
        } catch (t: Throwable) {
            Log.e(TAG, "createDisplay failed", t)
            -1
        }
    }

    override fun releaseDisplay(displayId: Int) {
        enforceCaller()
        synchronized(displays) { displays.remove(displayId) }?.release()
    }

    override fun startApp(displayId: Int, packageName: String): Int {
        enforceCaller()
        if (packageName.isBlank()) return VirtualLaunchResult.START_ERROR
        return synchronized(launchLock) {
            if (!ownDisplay(displayId)) return VirtualLaunchResult.START_ERROR
            val inUse = try {
                checkMainScreenConflict(packageName)
            } catch (t: Throwable) {
                Log.e(TAG, "main-screen task inspect failed", t)
                return VirtualLaunchResult.START_ERROR
            }
            if (inUse) return VirtualLaunchResult.START_IN_USE_ON_MAIN
            if (onOtherOwnDisplay(packageName, displayId)) return VirtualLaunchResult.START_IN_USE_BY_OTHER

            val intent = shellContext.packageManager.getLaunchIntentForPackage(packageName)
                ?: return VirtualLaunchResult.START_NOT_FOUND
            intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            startIntentOnDisplay(intent, displayId)
        }
    }

    override fun isInUseOnMainScreen(packageName: String): Boolean {
        enforceCaller()
        return runCatching { checkMainScreenConflict(packageName) }.getOrDefault(true)
    }

    override fun topPackage(displayId: Int): String? {
        enforceCaller()
        return runCatching {
            if (!ownDisplay(displayId)) return null
            tasksOn(displayId).firstOrNull()?.let { task ->
                packagesOfTask(task).lastOrNull() ?: packagesOfTask(task).firstOrNull()
            }
        }.getOrNull()
    }

    override fun moveToMainDisplay(displayId: Int, packageName: String): Boolean {
        enforceCaller()
        if (packageName.isBlank()) return false
        return synchronized(launchLock) {
            val owned = synchronized(displays) { displays.remove(displayId) } ?: return false
            owned.release()
            val intent = shellContext.packageManager.getLaunchIntentForPackage(packageName)
                ?: return false
            intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            startIntentOnDisplay(intent, Display.DEFAULT_DISPLAY) == VirtualLaunchResult.START_OK
        }
    }

    override fun injectTap(displayId: Int, x: Int, y: Int): Boolean {
        enforceCaller()
        if (!ownDisplay(displayId)) return false
        val now = SystemClock.uptimeMillis()
        val down = MotionEvent.obtain(now, now, MotionEvent.ACTION_DOWN, x.toFloat(), y.toFloat(), 0)
        val up = MotionEvent.obtain(now, now + 50L, MotionEvent.ACTION_UP, x.toFloat(), y.toFloat(), 0)
        return try {
            down.source = InputDevice.SOURCE_TOUCHSCREEN
            up.source = InputDevice.SOURCE_TOUCHSCREEN
            if (!injectInputEvent(down, displayId)) {
                execCmd("input", "-d", "$displayId", "tap", "$x", "$y") == 0
            } else {
                injectInputEvent(up, displayId) || injectInputEvent(up, displayId)
            }
        } finally {
            down.recycle()
            up.recycle()
        }
    }

    override fun injectSwipe(displayId: Int, x1: Int, y1: Int, x2: Int, y2: Int, durMs: Int): Boolean {
        enforceCaller()
        if (!ownDisplay(displayId)) return false
        val clampedDur = durMs.coerceIn(80, 3_000)
        val steps = (clampedDur / 16).coerceIn(6, 30)
        val downTime = SystemClock.uptimeMillis()
        fun obtain(t: Long, action: Int, fx: Float, fy: Float): MotionEvent =
            MotionEvent.obtain(downTime, t, action, fx, fy, 0).apply {
                source = InputDevice.SOURCE_TOUCHSCREEN
            }
        val first = obtain(downTime, MotionEvent.ACTION_DOWN, x1.toFloat(), y1.toFloat())
        val downOk = try {
            injectInputEvent(first, displayId)
        } finally {
            first.recycle()
        }
        if (!downOk) {
            return execCmd("input", "-d", "$displayId", "swipe", "$x1", "$y1", "$x2", "$y2", "$clampedDur") == 0
        }
        for (i in 1 until steps) {
            val frac = i.toFloat() / steps
            val targetAt = downTime + (clampedDur * frac).toLong()
            val wait = targetAt - SystemClock.uptimeMillis()
            if (wait > 0L) SystemClock.sleep(wait)
            val ev = obtain(
                targetAt,
                MotionEvent.ACTION_MOVE,
                x1 + (x2 - x1) * frac,
                y1 + (y2 - y1) * frac,
            )
            try {
                injectInputEvent(ev, displayId)
            } finally {
                ev.recycle()
            }
        }
        val endWait = downTime + clampedDur - SystemClock.uptimeMillis()
        if (endWait > 0L) SystemClock.sleep(endWait)
        val up = obtain(downTime + clampedDur, MotionEvent.ACTION_UP, x2.toFloat(), y2.toFloat())
        return try {
            injectInputEvent(up, displayId) || injectInputEvent(up, displayId)
        } finally {
            up.recycle()
        }
    }

    override fun injectKeyEvent(displayId: Int, keyCode: Int): Boolean {
        enforceCaller()
        if (!ownDisplay(displayId)) return false
        val now = SystemClock.uptimeMillis()
        val down = KeyEvent(now, now, KeyEvent.ACTION_DOWN, keyCode, 0, 0, KeyCharacterMap.VIRTUAL_KEYBOARD, 0)
        val up = KeyEvent(now, now + 20L, KeyEvent.ACTION_UP, keyCode, 0, 0, KeyCharacterMap.VIRTUAL_KEYBOARD, 0)
        if (!injectInputEvent(down, displayId)) {
            return execCmd("input", "-d", "$displayId", "keyevent", "$keyCode") == 0
        }
        return injectInputEvent(up, displayId) || injectInputEvent(up, displayId)
    }

    override fun injectText(displayId: Int, text: String): Boolean {
        enforceCaller()
        if (!ownDisplay(displayId) || text.isEmpty()) return false
        val kcm = KeyCharacterMap.load(KeyCharacterMap.VIRTUAL_KEYBOARD)
        val asciiEvents = if (text.all { it.code in 32..126 || it == '\n' }) {
            kcm.getEvents(text.toCharArray())
        } else {
            null
        }
        if (asciiEvents != null && asciiEvents.isNotEmpty()) {
            var allOk = true
            for (ev in asciiEvents) {
                if (!injectInputEvent(ev, displayId)) {
                    allOk = false
                    break
                }
            }
            if (allOk) return true
        }
        @Suppress("DEPRECATION")
        val multi = KeyEvent(SystemClock.uptimeMillis(), text, KeyCharacterMap.VIRTUAL_KEYBOARD, 0)
        return injectInputEvent(multi, displayId)
    }

    override fun releaseAll() {
        enforceCaller()
        synchronized(displays) {
            displays.values.toList().also { displays.clear() }
        }.forEach { runCatching { it.release() } }
    }

    override fun destroy() {
        enforceCaller()
        releaseAll()
        if (explicitAllowedUid > 0) exitProcess(0)
    }

    private fun checkMainScreenConflict(packageName: String): Boolean {
        val visibleField = runCatching { TASK_INFO_CLASS.getField("isVisible") }.getOrNull()
        val summaries = tasksOn(Display.DEFAULT_DISPLAY).map { task ->
            val pkgs = packagesOfTask(task)
            if (pkgs.isEmpty()) return true
            val vis = if (visibleField != null) {
                runCatching { visibleField.getBoolean(task) }.getOrElse { return true }
            } else {
                true
            }
            MainTaskSummary(pkgs, vis)
        }
        return VirtualDisplayPolicy.hasMainScreenConflict(packageName, summaries)
    }

    private fun onOtherOwnDisplay(packageName: String, displayId: Int): Boolean {
        val others = synchronized(displays) { displays.keys.toSet() } - displayId
        if (others.isEmpty()) return false
        val displayField = TASK_INFO_CLASS.getField("displayId")
        return allTasks().any { t ->
            displayField.getInt(t) in others && packageName in packagesOfTask(t)
        }
    }

    @SuppressLint("PrivateApi")
    private fun startIntentOnDisplay(intent: Intent, displayId: Int): Int {
        val options = ActivityOptions.makeBasic().setLaunchDisplayId(displayId).toBundle()
        val ok = try {
            val start = taskManager.javaClass.methods.first {
                it.name == "startActivityAsUser" && it.parameterTypes.size == 12
            }
            val result = start.invoke(
                taskManager, null, SHELL_PACKAGE, null, intent, null, null, null,
                0, 0, null, options, USER_CURRENT,
            ) as Int
            result >= 0
        } catch (t: Throwable) {
            Log.w(TAG, "startActivityAsUser fallback to am start: ${t.message}")
            val comp = intent.component?.flattenToShortString() ?: return VirtualLaunchResult.START_NOT_FOUND
            execCmd("am", "start", "--display", "$displayId", "-n", comp) == 0
        }
        return if (ok) VirtualLaunchResult.START_OK else VirtualLaunchResult.START_ERROR
    }

    private fun tasksOn(displayId: Int): List<Any> {
        val displayField = TASK_INFO_CLASS.getField("displayId")
        return queryTasks(displayId).filter { displayField.getInt(it) == displayId }
    }

    private fun allTasks(): List<Any> = queryTasks(Display.INVALID_DISPLAY)

    private fun queryTasks(displayId: Int): List<Any> {
        val methods = taskManager.javaClass.methods.filter { it.name == "getTasks" }
        val withDisplay = methods.firstOrNull { it.parameterTypes.size == 4 }
        val tasks = if (withDisplay != null) {
            withDisplay.invoke(taskManager, MAX_TASKS, false, false, displayId)
        } else {
            methods.first { it.parameterTypes.size == 3 }.invoke(taskManager, MAX_TASKS, false, false)
        } as List<*>
        return tasks.filterNotNull()
    }

    private fun packagesOfTask(task: Any): List<String> =
        listOf("baseActivity", "topActivity").mapNotNull { field ->
            (TASK_INFO_CLASS.getField(field).get(task) as? ComponentName)?.packageName
        }

    @SuppressLint("PrivateApi")
    private fun setLocalImePolicy(displayId: Int) {
        runCatching {
            val wm = Class.forName("android.view.WindowManagerGlobal")
                .getMethod("getWindowManagerService").invoke(null)!!
            wm.javaClass.getMethod("setDisplayImePolicy", Int::class.javaPrimitiveType, Int::class.javaPrimitiveType)
                .invoke(wm, displayId, IME_POLICY_LOCAL)
        }.onFailure { Log.w(TAG, "setDisplayImePolicy failed: ${it.message}") }
    }

    @SuppressLint("PrivateApi")
    private fun injectInputEvent(event: InputEvent, displayId: Int): Boolean = try {
        event.javaClass.getMethod("setDisplayId", Int::class.javaPrimitiveType).invoke(event, displayId)
        val manager = runCatching {
            Class.forName("android.hardware.input.InputManagerGlobal").getMethod("getInstance").invoke(null)
        }.getOrNull() ?: Class.forName("android.hardware.input.InputManager").getMethod("getInstance").invoke(null)
        manager!!.javaClass.getMethod("injectInputEvent", InputEvent::class.java, Int::class.javaPrimitiveType)
            .invoke(manager, event, INJECT_MODE_ASYNC) as Boolean
    } catch (t: Throwable) {
        Log.w(TAG, "injectInputEvent failed: ${t.message}")
        false
    }

    private fun execCmd(vararg cmd: String): Int {
        val proc = runCatching { ProcessBuilder(*cmd).redirectErrorStream(true).start() }.getOrNull() ?: return -1
        val out = AtomicReference("")
        val reader = Thread { out.set(runCatching { proc.inputStream.bufferedReader().readText() }.getOrDefault("")) }
            .apply { isDaemon = true; start() }
        if (!proc.waitFor(10L, TimeUnit.SECONDS)) {
            proc.destroyForcibly()
            return -1
        }
        reader.join(1_000L)
        return proc.exitValue()
    }

    private class ShellWrappedContext(base: Context) : ContextWrapper(base) {
        override fun getPackageName(): String = SHELL_PACKAGE
        override fun getOpPackageName(): String = SHELL_PACKAGE
        override fun getAttributionSource(): AttributionSource =
            AttributionSource.Builder(Process.myUid()).setPackageName(SHELL_PACKAGE).build()
        override fun getApplicationContext(): Context = this
    }

    @SuppressLint("PrivateApi", "DiscouragedPrivateApi", "SoonBlockedPrivateApi")
    private fun resolveShellContext(): Context {
        val at = Class.forName("android.app.ActivityThread")
        val existing = at.getMethod("currentActivityThread").invoke(null)
        val thread = existing ?: run {
            val created = at.getDeclaredConstructor().apply { isAccessible = true }.newInstance()
            at.getDeclaredField("sCurrentActivityThread").apply { isAccessible = true }.set(null, created)
            at.getDeclaredField("mSystemThread").apply { isAccessible = true }.setBoolean(created, true)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) runCatching {
                val cc = Class.forName("android.app.ConfigurationController")
                val internal = Class.forName("android.app.ActivityThreadInternal")
                val ctrl = cc.getDeclaredConstructor(internal).apply { isAccessible = true }.newInstance(created)
                at.getDeclaredField("mConfigurationController").apply { isAccessible = true }.set(created, ctrl)
            }
            runCatching {
                val abd = Class.forName("android.app.ActivityThread\$AppBindData")
                val data = abd.getDeclaredConstructor().apply { isAccessible = true }.newInstance()
                abd.getDeclaredField("appInfo").apply { isAccessible = true }
                    .set(data, ApplicationInfo().apply { packageName = SHELL_PACKAGE })
                at.getDeclaredField("mBoundApplication").apply { isAccessible = true }.set(created, data)
            }
            created
        }
        val sys = at.getDeclaredMethod("getSystemContext").invoke(thread) as Context
        val ctx = ShellWrappedContext(sys)
        runCatching {
            val f = at.getDeclaredField("mInitialApplication").apply { isAccessible = true }
            if (f.get(thread) == null) {
                f.set(thread, Instrumentation.newApplication(Application::class.java, ctx))
            }
        }
        return ctx
    }

    internal companion object {
        const val SHELL_PACKAGE = "com.android.shell"
        private const val TAG = "yunkai-vshell"
        private const val MAX_TASKS = 100
        private const val IME_POLICY_LOCAL = 0
        private const val INJECT_MODE_ASYNC = 0
        private const val USER_CURRENT = -2
        private val TASK_INFO_CLASS: Class<*> by lazy { Class.forName("android.app.TaskInfo") }
    }
}
