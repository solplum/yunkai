package com.zhuolin.yunkai.service.screen.virtual

import android.os.Bundle
import android.view.Display
import android.view.accessibility.AccessibilityNodeInfo
import com.zhuolin.yunkai.service.screen.ActionOutcome
import com.zhuolin.yunkai.service.screen.DirectTextInjector
import com.zhuolin.yunkai.service.screen.OfflineOcrEngine
import com.zhuolin.yunkai.service.screen.ScreenCaptureResult
import com.zhuolin.yunkai.service.screen.ScreenSenseService
import com.zhuolin.yunkai.service.screen.evaluateSetTextReadback
import com.zhuolin.yunkai.service.screen.ocrMatchesTarget
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull

// Clipboard-free DirectTextInjector bound strictly to a single non-default VirtualDisplaySession.
internal class VirtualDirectTextInjector(
    private val controller: VirtualDisplayController,
) : DirectTextInjector {

    override fun isAvailable(): Boolean {
        if (!controller.isVirtualTrackSelected()) return false
        val snap = controller.currentSession() ?: return false
        return snap.displayId > Display.DEFAULT_DISPLAY && snap.isAlive()
    }

    override suspend fun injectText(text: String): ActionOutcome {
        if (!controller.isVirtualTrackSelected() || text.isEmpty()) return ActionOutcome.INPUT_UNAVAILABLE
        val snap = controller.currentSession() ?: return ActionOutcome.TARGET_UNAVAILABLE
        if (snap.displayId <= Display.DEFAULT_DISPLAY || !snap.isAlive()) {
            return ActionOutcome.TARGET_UNAVAILABLE
        }
        return injectIntoSession(snap, text)
    }

    internal suspend fun injectIntoSession(
        snap: VirtualDisplaySession,
        text: String,
        expectedTargetPkg: String? = null,
    ): ActionOutcome {
        if (text.isEmpty()) return ActionOutcome.INPUT_UNAVAILABLE
        if (snap.displayId <= Display.DEFAULT_DISPLAY || !snap.isAlive()) {
            return ActionOutcome.TARGET_UNAVAILABLE
        }
        if (!expectedTargetPkg.isNullOrBlank() &&
            !controller.isTargetReady(expectedTargetPkg, snap.generation)
        ) {
            return ActionOutcome.TARGET_UNAVAILABLE
        }

        val svc = ScreenSenseService.instance
        val focused = withContext(Dispatchers.IO) {
            svc?.findFocusedEditableOnDisplay(snap.displayId)
        }
        if (focused != null) {
            val args = Bundle().apply {
                putCharSequence(AccessibilityNodeInfo.ACTION_ARGUMENT_SET_TEXT_CHARSEQUENCE, text)
            }
            val performed = withContext(Dispatchers.IO) {
                focused.node.performAction(AccessibilityNodeInfo.ACTION_SET_TEXT, args)
            }
            delay(180)
            val afterText = readFocusedNodeText(focused)
            val outcome = evaluateSetTextReadback(
                focused.beforeText,
                afterText,
                text,
                performed,
                null,
                focused.isPassword,
            )
            if (outcome == ActionOutcome.COMPLETED) {
                snap.markTransition()
                return outcome
            }
        }

        if (!snap.isAlive()) return ActionOutcome.TARGET_UNAVAILABLE
        val injected = withContext(Dispatchers.IO) {
            runCatching { snap.shell.injectText(snap.displayId, text) }.getOrDefault(false)
        }
        if (!injected) return ActionOutcome.INPUT_UNAVAILABLE
        snap.markTransition()
        delay(220)

        if (focused != null && !focused.isPassword) {
            val afterKey = readFocusedNodeText(focused)
            if (evaluateSetTextReadback(focused.beforeText, afterKey, text, true, null, false) == ActionOutcome.COMPLETED) {
                return ActionOutcome.COMPLETED
            }
        }

        return when (val shot = controller.captureScreenDetailed(snap)) {
            is ScreenCaptureResult.SecureBlocked -> {
                controller.handoffSecureToMainScreen(snap, controller.topPackage(snap).orEmpty())
                ActionOutcome.TARGET_UNAVAILABLE
            }
            is ScreenCaptureResult.Ok -> {
                val bmp = shot.bitmap
                val matched = try {
                    val lines = withTimeoutOrNull(3_000L) {
                        if (focused != null && focused.bounds.width() > 0 && focused.bounds.height() > 0) {
                            OfflineOcrEngine.recognizeCrop(
                                bmp,
                                focused.bounds.left,
                                focused.bounds.top,
                                focused.bounds.right,
                                focused.bounds.bottom,
                            )
                        } else {
                            OfflineOcrEngine.recognize(bmp)
                        }
                    }.orEmpty()
                    val recognized = lines.joinToString(" ") { it.text }.takeIf { it.isNotBlank() }
                    recognized != null && ocrMatchesTarget(recognized, text)
                } finally {
                    if (!bmp.isRecycled) bmp.recycle()
                }
                if (matched) ActionOutcome.COMPLETED else ActionOutcome.UNKNOWN
            }
            is ScreenCaptureResult.Failed -> ActionOutcome.UNKNOWN
        }
    }

    private suspend fun readFocusedNodeText(focused: ScreenSenseService.FocusedEditable): String? =
        withContext(Dispatchers.IO) {
            focused.node.refresh()
            when {
                focused.isPassword -> null
                focused.node.isShowingHintText -> ""
                else -> focused.node.text?.toString()
            }
        }
}
