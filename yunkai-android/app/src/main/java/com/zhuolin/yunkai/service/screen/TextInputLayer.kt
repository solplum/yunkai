package com.zhuolin.yunkai.service.screen

import android.app.AppOpsManager
import android.content.ClipData
import android.content.ClipDescription
import android.content.ClipboardManager
import android.content.Context
import android.os.Build
import android.os.Bundle
import android.os.PersistableBundle
import android.os.Process
import android.util.Log
import android.view.accessibility.AccessibilityNodeInfo
import com.zhuolin.yunkai.YunkaiApp
import com.zhuolin.yunkai.memory.PrivacyGate
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.delay
import kotlinx.coroutines.withContext

// Phase 2 hook: clipboard-free direct text injection (e.g. Shizuku / ADB / VirtualDisplay IME).
interface DirectTextInjector {
    fun isAvailable(): Boolean
    suspend fun injectText(text: String): ActionOutcome
}

object NoOpDirectTextInjector : DirectTextInjector {
    override fun isAvailable(): Boolean = false
    override suspend fun injectText(text: String): ActionOutcome = ActionOutcome.INPUT_UNAVAILABLE
}

internal fun evaluateSetTextReadback(
    beforeText: String?,
    afterText: String?,
    targetText: String,
    performed: Boolean,
    ocrText: String?,
    isPassword: Boolean,
): ActionOutcome {
    if (isPassword) {
        return if (performed && afterText != beforeText) ActionOutcome.COMPLETED else ActionOutcome.UNKNOWN
    }
    if (afterText != null && afterText != beforeText) {
        val targetTrim = targetText.trim()
        val afterTrim = afterText.trim()
        if (afterText == targetText ||
            (targetTrim.isNotEmpty() && afterTrim == targetTrim) ||
            (targetTrim.isNotEmpty() && afterText.contains(targetTrim))
        ) {
            return ActionOutcome.COMPLETED
        }
    }
    if (performed && !ocrText.isNullOrBlank() && ocrMatchesTarget(ocrText, targetText)) {
        if (beforeText.isNullOrBlank() || ocrText.trim() != beforeText.trim() || afterText != beforeText) {
            return ActionOutcome.COMPLETED
        }
    }
    if (afterText == beforeText) {
        return ActionOutcome.INPUT_UNAVAILABLE
    }
    return ActionOutcome.UNKNOWN
}

internal fun ocrMatchesTarget(ocrText: String, targetText: String): Boolean {
    val cleanOcr = ocrText.lowercase().filter { !it.isWhitespace() }
    val cleanTarget = targetText.lowercase().filter { !it.isWhitespace() }
    if (cleanOcr.isEmpty() || cleanTarget.isEmpty()) return false
    if (cleanOcr.contains(cleanTarget)) return true
    var oi = 0
    var matched = 0
    for (ch in cleanTarget) {
        while (oi < cleanOcr.length && cleanOcr[oi] != ch) oi++
        if (oi < cleanOcr.length) {
            matched++
            oi++
        }
    }
    return matched * 10 >= cleanTarget.length * 7
}

internal object ClipboardFallbackPolicy {
    fun preCheckTextAndSwitch(
        userEnabled: Boolean,
        text: String,
    ): String? {
        if (!userEnabled) return "未开启剪贴板回退输入开关"
        if (text.isEmpty()) return "待输入文本为空"
        if (PrivacyGate.check(text, PrivacyGate.Gear.STRICT) != PrivacyGate.GearResult.Allow) {
            return "待输入文本包含隐私凭据，拒绝写入剪贴板"
        }
        if (ScreenGuard.hasSensitive(text)) {
            return "待输入文本命中敏感词，拒绝写入剪贴板"
        }
        return null
    }

    fun checkEligibility(
        userEnabled: Boolean,
        text: String,
        hasPrimaryClip: Boolean,
        primaryClipReadable: Boolean,
        clipboardAccessAllowed: Boolean = true,
    ): String? {
        preCheckTextAndSwitch(userEnabled, text)?.let { return it }
        if (!primaryClipReadable) {
            return if (hasPrimaryClip || !clipboardAccessAllowed) {
                "原剪贴板内容不可读，拒绝覆盖用户剪贴板"
            } else {
                "原剪贴板可读状态未确认，拒绝覆盖用户剪贴板"
            }
        }
        return null
    }
}

internal sealed interface LocalOcrResult {
    data class Ok(val text: String?) : LocalOcrResult
    data object SecureBlocked : LocalOcrResult
    data object BlockedOrChanged : LocalOcrResult
}

internal class AndroidLayeredTextInput(
    private val app: YunkaiApp,
    private val directInjector: DirectTextInjector = NoOpDirectTextInjector,
) {
    suspend fun input(text: String): ActionOutcome {
        if (text.isEmpty()) return ActionOutcome.INPUT_UNAVAILABLE
        if (directInjector.isAvailable()) {
            val direct = directInjector.injectText(text)
            if (direct != ActionOutcome.INPUT_UNAVAILABLE) return direct
        }
        val svc = ScreenSenseService.instance ?: return ActionOutcome.TARGET_UNAVAILABLE
        val startPkg = withContext(Dispatchers.IO) { svc.readForeground()?.first }
            ?: return ActionOutcome.TARGET_UNAVAILABLE
        val focused = withContext(Dispatchers.IO) { svc.findFocusedEditable() }
            ?: return ActionOutcome.INPUT_UNAVAILABLE
        if (!focused.isPassword && focused.beforeText == text) {
            return ActionOutcome.COMPLETED
        }

        val args = Bundle().apply {
            putCharSequence(AccessibilityNodeInfo.ACTION_ARGUMENT_SET_TEXT_CHARSEQUENCE, text)
        }
        val performed = withContext(Dispatchers.IO) {
            focused.node.performAction(AccessibilityNodeInfo.ACTION_SET_TEXT, args)
        }
        delay(200)
        val afterText = readNodeText(focused)
        val ocrAfterSet = if (!focused.isPassword && afterText == focused.beforeText) {
            when (val res = readLocalCropOcr(svc, focused, startPkg)) {
                is LocalOcrResult.Ok -> res.text
                is LocalOcrResult.SecureBlocked,
                is LocalOcrResult.BlockedOrChanged -> return ActionOutcome.TARGET_UNAVAILABLE
            }
        } else {
            null
        }
        val layer1 = evaluateSetTextReadback(
            beforeText = focused.beforeText,
            afterText = afterText,
            targetText = text,
            performed = performed,
            ocrText = ocrAfterSet,
            isPassword = focused.isPassword,
        )
        if (layer1 != ActionOutcome.INPUT_UNAVAILABLE || focused.isPassword) {
            return layer1
        }
        return tryClipboardPasteFallback(svc, focused, startPkg, text)
    }

    private suspend fun tryClipboardPasteFallback(
        svc: ScreenSenseService,
        focused: ScreenSenseService.FocusedEditable,
        startPkg: String,
        text: String,
    ): ActionOutcome {
        val enabled = app.configStore.getClipboardInputFallback()
        ClipboardFallbackPolicy.preCheckTextAndSwitch(enabled, text)?.let { refusal ->
            Log.i(TAG, "clipboard fallback skipped: $refusal")
            return ActionOutcome.INPUT_UNAVAILABLE
        }
        val cm = app.getSystemService(Context.CLIPBOARD_SERVICE) as? ClipboardManager
            ?: return ActionOutcome.INPUT_UNAVAILABLE
        val hasPrimary = withContext(Dispatchers.Main) { runCatching { cm.hasPrimaryClip() }.getOrDefault(false) }
        val originalClip = withContext(Dispatchers.Main) { runCatching { cm.primaryClip }.getOrNull() }
        val accessAllowed = originalClip != null && canReadClipboard()
        val refusal = ClipboardFallbackPolicy.checkEligibility(
            userEnabled = enabled,
            text = text,
            hasPrimaryClip = hasPrimary,
            primaryClipReadable = originalClip != null,
            clipboardAccessAllowed = accessAllowed,
        )
        if (refusal != null) {
            Log.i(TAG, "clipboard fallback skipped: $refusal")
            return ActionOutcome.INPUT_UNAVAILABLE
        }

        val sensitiveKey = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            ClipDescription.EXTRA_IS_SENSITIVE
        } else {
            "android.content.extra.IS_SENSITIVE"
        }
        val borrowLabel = "yunkai_tmp_${java.util.UUID.randomUUID()}"
        val tempClip = ClipData.newPlainText(borrowLabel, text).apply {
            description.extras = PersistableBundle().apply { putBoolean(sensitiveKey, true) }
        }
        return try {
            val wroteBorrow = withContext(Dispatchers.Main) {
                runCatching {
                    cm.setPrimaryClip(tempClip)
                    cm.primaryClip?.description?.label?.toString() == borrowLabel
                }.getOrDefault(false)
            }
            if (!wroteBorrow) {
                Log.w(TAG, "clipboard fallback skipped: failed to verify temporary clip ownership")
                return ActionOutcome.INPUT_UNAVAILABLE
            }
            delay(80)
            val stillOwnsBeforePaste = withContext(Dispatchers.Main) {
                runCatching { cm.primaryClip?.description?.label?.toString() == borrowLabel }.getOrDefault(false)
            }
            if (!stillOwnsBeforePaste) {
                Log.i(TAG, "clipboard fallback aborted: clipboard changed externally before paste")
                return ActionOutcome.INPUT_UNAVAILABLE
            }
            val pasted = withContext(Dispatchers.IO) {
                focused.node.performAction(AccessibilityNodeInfo.ACTION_PASTE)
            }
            delay(220)
            val afterPaste = readNodeText(focused)
            val ocrAfterPaste = if (afterPaste == focused.beforeText) {
                when (val res = readLocalCropOcr(svc, focused, startPkg)) {
                    is LocalOcrResult.Ok -> res.text
                    is LocalOcrResult.SecureBlocked,
                    is LocalOcrResult.BlockedOrChanged -> return ActionOutcome.TARGET_UNAVAILABLE
                }
            } else {
                null
            }
            evaluateSetTextReadback(
                beforeText = focused.beforeText,
                afterText = afterPaste,
                targetText = text,
                performed = pasted,
                ocrText = ocrAfterPaste,
                isPassword = false,
            )
        } finally {
            withContext(Dispatchers.Main + NonCancellable) {
                runCatching {
                    val curLabel = cm.primaryClip?.description?.label?.toString()
                    if (curLabel == borrowLabel && originalClip != null) {
                        cm.setPrimaryClip(originalClip)
                    }
                }.onFailure {
                    Log.w(TAG, "clipboard restore failed: ${it.message}")
                }
            }
        }
    }

    private fun canReadClipboard(): Boolean = runCatching {
        val ops = app.getSystemService(Context.APP_OPS_SERVICE) as? AppOpsManager ?: return false
        val mode = ops.unsafeCheckOpNoThrow("android:read_clipboard", Process.myUid(), app.packageName)
        mode == AppOpsManager.MODE_ALLOWED
    }.getOrDefault(false)

    private suspend fun readNodeText(focused: ScreenSenseService.FocusedEditable): String? =
        withContext(Dispatchers.IO) {
            focused.node.refresh()
            when {
                focused.isPassword -> null
                focused.node.isShowingHintText -> ""
                else -> focused.node.text?.toString()
            }
        }

    private suspend fun readLocalCropOcr(
        svc: ScreenSenseService,
        focused: ScreenSenseService.FocusedEditable,
        expectedPkg: String,
    ): LocalOcrResult {
        if (focused.bounds.width() <= 0 || focused.bounds.height() <= 0) return LocalOcrResult.Ok(null)
        val userBl = app.configStore.getUserBlacklist()
        val visBefore = withContext(Dispatchers.IO) { svc.visibleAppPackages() }
        if (visBefore.any { ScreenBlacklist.isBlocked(it, userBl) }) return LocalOcrResult.BlockedOrChanged
        val shot = withContext(Dispatchers.IO) { svc.captureScreenDetailed() }
        val bmp = when (shot) {
            is ScreenCaptureResult.SecureBlocked -> return LocalOcrResult.SecureBlocked
            is ScreenCaptureResult.Failed -> return LocalOcrResult.Ok(null)
            is ScreenCaptureResult.Ok -> shot.bitmap
        }
        var workBmp: android.graphics.Bitmap? = null
        return try {
            val fgAfter = withContext(Dispatchers.IO) { svc.readForeground()?.first } ?: ""
            val latestBl = app.configStore.getUserBlacklist()
            val visAfter = withContext(Dispatchers.IO) { svc.visibleAppPackages() }
            if (fgAfter != expectedPkg || visAfter.any { ScreenBlacklist.isBlocked(it, latestBl) }) {
                return LocalOcrResult.BlockedOrChanged
            }
            val pwdRects = withContext(Dispatchers.IO) { svc.collectVisiblePasswordRects() }
            val safeBmp = ScreenCapture.redactRects(bmp, pwdRects).also {
                if (it !== bmp) workBmp = it
            }
            val lines = OfflineOcrEngine.recognizeCrop(
                safeBmp,
                focused.bounds.left,
                focused.bounds.top,
                focused.bounds.right,
                focused.bounds.bottom,
            )
            LocalOcrResult.Ok(lines.joinToString(" ") { it.text }.takeIf { it.isNotBlank() })
        } finally {
            if (workBmp != null && workBmp !== bmp && !workBmp!!.isRecycled) workBmp!!.recycle()
            if (!bmp.isRecycled) bmp.recycle()
        }
    }

    private companion object {
        const val TAG = "yunkai-input"
    }
}
