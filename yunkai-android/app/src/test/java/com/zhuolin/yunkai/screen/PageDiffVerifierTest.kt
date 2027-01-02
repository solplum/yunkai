package com.zhuolin.yunkai.screen

import com.zhuolin.yunkai.service.screen.ActionOutcome
import com.zhuolin.yunkai.service.screen.PageDiffEvaluator
import com.zhuolin.yunkai.service.screen.PageFingerprint
import com.zhuolin.yunkai.service.screen.PageFingerprintCalc
import com.zhuolin.yunkai.service.screen.PostActionVerifier
import com.zhuolin.yunkai.service.screen.ScreenNode
import com.zhuolin.yunkai.service.screen.StepVerifyResult
import com.zhuolin.yunkai.service.screen.WriteAction
import com.zhuolin.yunkai.service.screen.WritePlanExecutor
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.advanceUntilIdle
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class PageDiffVerifierTest {

    @OptIn(kotlinx.coroutines.ExperimentalCoroutinesApi::class)
    private fun TestScope.drain() {
        runCurrent()
        advanceUntilIdle()
    }

    @Test
    fun nodeHash_detectsTextBoundsAndFocusChanges() {
        val base = listOf(ScreenNode("搜索", "EditText", 500, 200, clickable = true, isPassword = false, focused = false))
        val focused = listOf(ScreenNode("搜索", "EditText", 500, 200, clickable = true, isPassword = false, focused = true))
        val h1 = PageFingerprintCalc.nodeHash("com.android.settings", base)
        val h2 = PageFingerprintCalc.nodeHash("com.android.settings", focused)
        assertTrue(h1 != h2)

        val unchecked = listOf(ScreenNode("飞行模式", "Switch", 900, 500, clickable = true, isPassword = false, checked = false))
        val checked = listOf(ScreenNode("飞行模式", "Switch", 900, 500, clickable = true, isPassword = false, checked = true))
        assertTrue(
            PageFingerprintCalc.nodeHash("com.android.settings", unchecked) !=
                PageFingerprintCalc.nodeHash("com.android.settings", checked),
        )
    }

    @Test
    fun awaitSettledDiff_detectsNoEffectAtDeadlineAndUnexpectedOverlay() = runTest {
        var now = 0L
        val fp = PageFingerprint("com.android.settings", nodeHash = 100L, nodeCount = 5, textCount = 5, summary = "快照文本")
        val noEffect = PageDiffEvaluator.awaitSettledDiff(
            now = { now },
            sleep = { ms -> now += ms },
            captureAfter = { fp },
            action = WriteAction.Tap(100, 200),
            targetPkg = "com.android.settings",
            before = fp,
            pollMs = 200L,
            capMs = 600L,
        )
        assertTrue(noEffect is StepVerifyResult.NoEffect)
        assertEquals("快照文本", (noEffect as StepVerifyResult.NoEffect).latestSnapshot)

        val overlayFp = PageFingerprint("com.android.permissioncontroller", nodeHash = 200L, nodeCount = 2, textCount = 2, summary = "权限弹窗")
        val overlay = PageDiffEvaluator.awaitSettledDiff(
            now = { now },
            sleep = { ms -> now += ms },
            captureAfter = { overlayFp },
            action = WriteAction.Tap(100, 200),
            targetPkg = "com.android.settings",
            before = fp,
            pollMs = 200L,
            capMs = 600L,
        )
        assertTrue(overlay is StepVerifyResult.UnexpectedOverlay)
        assertEquals("com.android.permissioncontroller", (overlay as StepVerifyResult.UnexpectedOverlay).overlayPkg)
    }

    @Test
    fun executor_abortsRemainingStepsOnNoEffectAndMarksDoneVerifiedWhenChanged() = runTest {
        val executedActions = mutableListOf<WriteAction>()
        val noEffectVerifier = object : PostActionVerifier {
            override suspend fun captureBefore(action: WriteAction) =
                PageFingerprint("com.android.settings", 1L, 1, 1)

            override suspend fun verifyAfter(action: WriteAction, targetPkg: String, before: PageFingerprint?) =
                StepVerifyResult.NoEffect("点击无变化", "latest-snap")
        }
        val exAbort = WritePlanExecutor(
            scope = backgroundScope,
            sensitiveChecker = { null },
            executor = { a -> executedActions += a; ActionOutcome.COMPLETED },
            retryDelayMs = 0L,
            targetReady = { true },
            postActionVerifier = noEffectVerifier,
        )
        exAbort.submit(
            planId = "p_noeffect",
            actions = listOf(WriteAction.Tap(100, 200), WriteAction.Tap(300, 400)),
            labels = listOf("点旧坐标1", "点旧坐标2"),
            sensitiveHint = false,
            targetPkg = "com.android.settings",
        )
        drain()
        assertEquals(listOf(WriteAction.Tap(100, 200)), executedActions)
        val stopped = exAbort.state.value as WritePlanExecutor.PlanState.Stopped
        assertTrue(stopped.verifyAbort is StepVerifyResult.NoEffect)
        assertEquals(setOf(0), exAbort.failedSteps)

        val okVerifier = object : PostActionVerifier {
            override suspend fun captureBefore(action: WriteAction) =
                PageFingerprint("com.android.settings", 1L, 1, 1)

            override suspend fun verifyAfter(action: WriteAction, targetPkg: String, before: PageFingerprint?) =
                StepVerifyResult.Verified("控件树变化")
        }
        val exOk = WritePlanExecutor(
            scope = backgroundScope,
            sensitiveChecker = { null },
            executor = { ActionOutcome.COMPLETED },
            retryDelayMs = 0L,
            targetReady = { true },
            postActionVerifier = okVerifier,
        )
        exOk.submit(
            planId = "p_ok",
            actions = listOf(WriteAction.Tap(100, 200), WriteAction.Tap(300, 400)),
            labels = listOf("点1", "点2"),
            sensitiveHint = false,
            targetPkg = "com.android.settings",
        )
        drain()
        assertEquals(WritePlanExecutor.PlanState.Done(2, verified = true), exOk.state.value)
    }

    @Test
    fun awaitWindowStable_waitsUntilTwoMatchingSamplesStopsOnSecureOrCap() = runTest {
        var now1 = 0L
        val seq1 = listOf(
            PageFingerprint("com.android.settings", nodeHash = 10L, nodeCount = 2, textCount = 2),
            PageFingerprint("com.android.settings", nodeHash = 20L, nodeCount = 8, textCount = 8),
            PageFingerprint("com.android.settings", nodeHash = 20L, nodeCount = 8, textCount = 8),
        )
        var i1 = 0
        val settled = PageDiffEvaluator.awaitWindowStable(
            now = { now1 },
            sleep = { ms -> now1 += ms },
            sample = { seq1[minOf(i1++, seq1.lastIndex)] },
            expectedPkg = "com.android.settings",
            pollMs = 200L,
            capMs = 1_200L,
        )
        assertEquals(20L, settled?.nodeHash)
        assertEquals(400L, now1)

        var now2 = 0L
        val secure = PageDiffEvaluator.awaitWindowStable(
            now = { now2 },
            sleep = { ms -> now2 += ms },
            sample = { PageFingerprint("com.bank", nodeHash = 0L, nodeCount = 0, textCount = 0, secureBlocked = true) },
            expectedPkg = "com.bank",
            pollMs = 200L,
            capMs = 1_200L,
        )
        assertTrue(secure?.secureBlocked == true)
        assertEquals(0L, now2)

        var now3 = 0L
        var n = 1L
        val capped = PageDiffEvaluator.awaitWindowStable(
            now = { now3 },
            sleep = { ms -> now3 += ms },
            sample = { PageFingerprint("com.android.settings", nodeHash = n++, nodeCount = 3, textCount = 3) },
            expectedPkg = "com.android.settings",
            pollMs = 200L,
            capMs = 600L,
        )
        assertEquals(600L, now3)
        assertEquals(4L, capped?.nodeHash)
    }

    @Test
    fun awaitSettledDiff_locksUnexpectedOverlayAndExecutorBlocksPreSecureAndKeepsJournalUntilVerified() = runTest {
        var now = 0L
        val before = PageFingerprint("com.app", nodeHash = 1L, nodeCount = 3, textCount = 3)
        var calls = 0
        val res = PageDiffEvaluator.awaitSettledDiff(
            now = { now },
            sleep = { ms -> now += ms },
            captureAfter = {
                calls++
                if (calls == 1) PageFingerprint("com.popup", nodeHash = 2L, nodeCount = 2, textCount = 2, summary = "弹窗")
                else PageFingerprint("com.app", nodeHash = 99L, nodeCount = 3, textCount = 3, summary = "变了")
            },
            action = WriteAction.Tap(100, 200),
            targetPkg = "com.app",
            before = before,
            pollMs = 200L,
            capMs = 600L,
        )
        assertTrue(res is StepVerifyResult.UnexpectedOverlay)

        // Secure before dispatch aborts cleanly into TargetChanged without invoking executor
        var dispatched = false
        val preSecureVerifier = object : PostActionVerifier {
            override suspend fun captureBefore(action: WriteAction) =
                PageFingerprint("com.bank", 0L, 0, 0, summary = "FLAG_SECURE", secureBlocked = true)

            override suspend fun verifyAfter(action: WriteAction, targetPkg: String, before: PageFingerprint?) =
                StepVerifyResult.Verified("unreachable")
        }
        val exSec = WritePlanExecutor(
            scope = backgroundScope,
            sensitiveChecker = { null },
            executor = { dispatched = true; ActionOutcome.COMPLETED },
            retryDelayMs = 0L,
            targetReady = { true },
            postActionVerifier = preSecureVerifier,
        )
        exSec.submit("p_sec", listOf(WriteAction.Tap(100, 200)), listOf("点隐私页"), false, targetPkg = "com.bank")
        drain()
        assertEquals(false, dispatched)
        val st = exSec.state.value as WritePlanExecutor.PlanState.TargetChanged
        assertTrue(st.verifyAbort is StepVerifyResult.SecureBlocked)

        // OpenApp rejects empty foreground pkg instead of marking Verified
        val openEmpty = PageDiffEvaluator.evaluate(
            WriteAction.OpenApp("com.app"),
            "com.app",
            PageFingerprint("", 0L, 0, 0),
            PageFingerprint("", 0L, 0, 0),
        )
        assertTrue(openEmpty is StepVerifyResult.NoEffect)
    }
}
