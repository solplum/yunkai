package com.zhuolin.yunkai.service.screen.virtual

import android.annotation.SuppressLint
import android.content.AttributionSource
import android.content.ContentProvider
import android.content.ContentValues
import android.content.pm.ProviderInfo
import android.database.Cursor
import android.net.Uri
import android.os.Binder
import android.os.Bundle
import android.os.IBinder
import android.os.Looper
import android.os.Process
import android.util.Log
import androidx.annotation.Keep
import kotlin.system.exitProcess

internal object VirtualShellRegistry {
    private val lock = Any()

    @Volatile
    private var activeShell: IVirtualScreenShell? = null

    @Volatile
    private var onChanged: (() -> Unit)? = null

    fun setListener(listener: (() -> Unit)?) {
        onChanged = listener
    }

    fun get(): IVirtualScreenShell? {
        val current = activeShell ?: return null
        return if (runCatching { current.asBinder().isBinderAlive }.getOrDefault(false)) current
        else {
            synchronized(lock) {
                if (activeShell === current) activeShell = null
            }
            null
        }
    }

    fun register(shell: IVirtualScreenShell) {
        val binder = shell.asBinder()
        if (!binder.isBinderAlive) return
        val previous = synchronized(lock) {
            activeShell.also { activeShell = shell }
        }
        if (previous != null && previous.asBinder() !== binder) {
            Thread {
                runCatching { previous.releaseAll() }
                runCatching { previous.destroy() }
            }.apply { isDaemon = true; start() }
        }
        runCatching {
            binder.linkToDeath({
                synchronized(lock) {
                    if (activeShell?.asBinder() === binder) activeShell = null
                }
                onChanged?.invoke()
            }, 0)
        }
        onChanged?.invoke()
    }

    fun clear() {
        val prev = synchronized(lock) { activeShell.also { activeShell = null } }
        runCatching { prev?.releaseAll() }
        onChanged?.invoke()
    }
}

// ContentProvider accepting binder handoff from ADB-launched VirtualShellMain (UID 2000/0 + single-use nonce).
class VirtualShellHandoffProvider : ContentProvider() {
    override fun onCreate(): Boolean = true

    override fun call(method: String, arg: String?, extras: Bundle?): Bundle {
        val out = Bundle()
        val callingUid = Binder.getCallingUid()
        if (callingUid != Process.SHELL_UID && callingUid != 0) {
            Log.w(TAG, "rejected handoff from uid=$callingUid")
            out.putBoolean("ok", false)
            return out
        }
        if (method != METHOD_REGISTER) {
            out.putBoolean("ok", false)
            return out
        }
        if (!VirtualShellNonceGate.consume(arg)) {
            Log.w(TAG, "rejected handoff: invalid or expired nonce")
            out.putBoolean("ok", false)
            return out
        }
        val binder = extras?.getBinder(EXTRA_BINDER)
        val shell = binder?.let { IVirtualScreenShell.Stub.asInterface(it) }
        if (shell == null || !binder.isBinderAlive) {
            out.putBoolean("ok", false)
            return out
        }
        VirtualShellRegistry.register(shell)
        Log.i(TAG, "accepted ADB virtual shell handoff")
        out.putBoolean("ok", true)
        out.putBinder(EXTRA_APP_TOKEN, appLifetimeToken)
        return out
    }

    override fun query(u: Uri, p: Array<out String>?, s: String?, sa: Array<out String>?, so: String?): Cursor? = null
    override fun getType(uri: Uri): String? = null
    override fun insert(uri: Uri, values: ContentValues?): Uri? = null
    override fun delete(uri: Uri, selection: String?, selectionArgs: Array<out String>?): Int = 0
    override fun update(uri: Uri, values: ContentValues?, selection: String?, selectionArgs: Array<out String>?): Int = 0

    internal companion object {
        const val METHOD_REGISTER = "register_shell"
        const val EXTRA_BINDER = "binder"
        const val EXTRA_APP_TOKEN = "app_token"
        private const val TAG = "yunkai-handoff"
        private val appLifetimeToken = Binder()
    }
}

// Entrypoint started via ADB: app_process /system/bin ... VirtualShellMain <packageName> <nonce>.
@Keep
object VirtualShellMain {
    private const val TAG = "yunkai-vmain"
    private const val PER_USER_RANGE = 100_000

    @Suppress("DEPRECATION")
    @SuppressLint("PrivateApi", "DiscouragedPrivateApi")
    @JvmStatic
    fun main(args: Array<String>) {
        if (args.size < 2) {
            Log.e(TAG, "usage: VirtualShellMain <packageName> <nonce>")
            exitProcess(2)
        }
        val pkgName = args[0].trim()
        val nonce = args[1].trim()
        if (pkgName.isEmpty() || nonce.isEmpty()) exitProcess(2)

        Looper.prepareMainLooper()
        val at = Class.forName("android.app.ActivityThread")
        val thread = at.getMethod("currentActivityThread").invoke(null)
            ?: at.getDeclaredConstructor().apply { isAccessible = true }.newInstance().also {
                at.getDeclaredField("sCurrentActivityThread").apply { isAccessible = true }.set(null, it)
                at.getDeclaredField("mSystemThread").apply { isAccessible = true }.setBoolean(it, true)
            }
        val sysCtx = at.getDeclaredMethod("getSystemContext").invoke(thread) as android.content.Context
        val appUid = runCatching { sysCtx.packageManager.getPackageUid(pkgName, 0) }.getOrNull() ?: exitProcess(3)
        val service = VirtualScreenShellService(allowedUid = appUid)

        val am = Class.forName("android.app.ActivityManager").getMethod("getService").invoke(null)!!
        val authority = "$pkgName.vshell.handoff"
        val userId = appUid / PER_USER_RANGE
        val token = Binder()
        val holder = try {
            am.javaClass.getMethod(
                "getContentProviderExternal",
                String::class.java,
                Int::class.javaPrimitiveType,
                IBinder::class.java,
                String::class.java,
            ).invoke(am, authority, userId, token, TAG)
        } catch (t: Throwable) {
            Log.e(TAG, "getContentProviderExternal failed", t)
            exitProcess(4)
        } ?: exitProcess(4)

        val accepted = try {
            val info = holder.javaClass.getField("info").get(holder) as? ProviderInfo
            if (info == null || info.packageName != pkgName || info.applicationInfo?.uid != appUid) {
                Log.e(TAG, "provider mismatch for $authority")
                false
            } else {
                val provider = holder.javaClass.getField("provider").get(holder)!!
                val extras = Bundle().apply {
                    putBinder(VirtualShellHandoffProvider.EXTRA_BINDER, service)
                }
                val caller = AttributionSource.Builder(Process.myUid())
                    .setPackageName(VirtualScreenShellService.SHELL_PACKAGE)
                    .build()
                val callMethod = provider.javaClass.methods.first {
                    it.name == "call" && it.parameterTypes.size == 5 &&
                        it.parameterTypes[0] == AttributionSource::class.java
                }
                val result = callMethod.invoke(
                    provider,
                    caller,
                    authority,
                    VirtualShellHandoffProvider.METHOD_REGISTER,
                    nonce,
                    extras,
                ) as? Bundle
                val accepted = result?.getBoolean("ok") == true
                val appToken = if (accepted) result?.getBinder(VirtualShellHandoffProvider.EXTRA_APP_TOKEN) else null
                if (accepted && appToken != null) {
                    appToken.linkToDeath({
                        Log.i(TAG, "app process died; releasing displays and exiting")
                        runCatching { service.releaseAll() }
                        exitProcess(0)
                    }, 0)
                }
                accepted && appToken != null
            }
        } catch (t: Throwable) {
            Log.e(TAG, "handoff call failed", t)
            false
        } finally {
            runCatching {
                am.javaClass.getMethod(
                    "removeContentProviderExternalAsUser",
                    String::class.java,
                    IBinder::class.java,
                    Int::class.javaPrimitiveType,
                ).invoke(am, authority, token, userId)
            }
        }
        if (!accepted) {
            Log.e(TAG, "handoff rejected by app")
            exitProcess(5)
        }
        Log.i(TAG, "ADB virtual shell registered for $pkgName (uid=$appUid)")
        Looper.loop()
    }
}
