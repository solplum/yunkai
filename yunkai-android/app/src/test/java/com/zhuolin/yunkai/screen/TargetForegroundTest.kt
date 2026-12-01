package com.zhuolin.yunkai.screen

import com.zhuolin.yunkai.service.screen.ActionOutcome
import com.zhuolin.yunkai.service.screen.ConfirmMode
import com.zhuolin.yunkai.service.screen.TargetForeground
import com.zhuolin.yunkai.service.screen.TargetLaunch
import com.zhuolin.yunkai.service.screen.chooseTargetLaunch
import com.zhuolin.yunkai.service.screen.WriteAction
import com.zhuolin.yunkai.service.screen.WritePlanExecutor
import com.zhuolin.yunkai.service.screen.checkTargetForeground
import com.zhuolin.yunkai.service.screen.modelPlanAction
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.jsonObject
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

@OptIn(kotlinx.coroutines.ExperimentalCoroutinesApi::class)
class TargetForegroundTest {
    @Test fun rejectsMissingAndMismatchedTargetsForEachDeviceAction() {
        val actions = listOf(WriteAction.Tap(1, 2), WriteAction.Swipe(1, 2, 3, 4),
            WriteAction.Input("text"), WriteAction.Back, WriteAction.Home)
        for (action in actions) {
            assertEquals(TargetForeground.MATCH, checkTargetForeground(action, "app.one", "app.one"))
            assertEquals(TargetForeground.MISMATCH, checkTargetForeground(action, "app.one", "app.two"))
            assertEquals(TargetForeground.UNKNOWN, checkTargetForeground(action, "app.one", null))
            assertEquals(TargetForeground.UNKNOWN, checkTargetForeground(action, "", "app.one"))
        }
        assertEquals(TargetForeground.MATCH, checkTargetForeground(WriteAction.OpenApp("app.one"), "app.one", null))
        assertEquals(TargetForeground.MATCH, checkTargetForeground(WriteAction.Finished, "app.one", null))
    }

    @Test fun modelCannotInjectAnyLaunchAction() {
        val launch = Json.parseToJsonElement("""{"type":"open_app","pkg":"other.app"}""").jsonObject
        val tap = Json.parseToJsonElement("""{"type":"tap","x":1,"y":2}""").jsonObject
        assertNull(modelPlanAction(launch))
        assertEquals(WriteAction.Tap(1, 2), modelPlanAction(tap))
    }

    @Test fun approvalWaitsForUserToReturnToTargetAndThenDispatches() = runTest {
        var current = "com.zhuolin.yunkai"
        val dispatched = mutableListOf<WriteAction>()
        val ex = WritePlanExecutor(backgroundScope, { null }, { action ->
            if (checkTargetForeground(action, "app.one", current) != TargetForeground.MATCH) ActionOutcome.TARGET_UNAVAILABLE
            else { dispatched += action; ActionOutcome.COMPLETED }
        }, retryDelayMs = 0, targetReady = { it == current }, targetWaitMs = 1_000, targetPollMs = 100)
        val tap = WriteAction.Tap(1, 2)
        ex.submit("p1", listOf(tap), listOf("点"), false,
            targetPkg = "app.one", mode = ConfirmMode.SMART, modelConfirm = setOf(0))
        runCurrent()
        assertTrue(ex.state.value is WritePlanExecutor.PlanState.SendConfirmPaused)
        ex.approveSend("p1")
        runCurrent()
        assertTrue(ex.state.value is WritePlanExecutor.PlanState.WaitingForTarget)
        assertTrue(dispatched.isEmpty())
        current = "app.other"
        advanceTimeBy(100)
        runCurrent()
        assertTrue(dispatched.isEmpty())
        current = "app.one"
        advanceTimeBy(100)
        runCurrent()
        assertEquals(listOf(tap), dispatched)
        assertEquals(WritePlanExecutor.PlanState.Done(1), ex.state.value)
    }

    @Test fun approvalTimesOutOrIsCancelledWithoutOpeningOtherApp() = runTest {
        val dispatched = mutableListOf<WriteAction>()
        fun create() = WritePlanExecutor(backgroundScope, { null }, { action ->
            dispatched += action; ActionOutcome.COMPLETED
        }, retryDelayMs = 0, targetReady = { false }, targetWaitMs = 500, targetPollMs = 100)
        val timed = create()
        timed.submit("timed", listOf(WriteAction.Tap(1, 2)), listOf("点"), false,
            targetPkg = "app.one", mode = ConfirmMode.SMART, modelConfirm = setOf(0))
        runCurrent()
        timed.approveSend("timed")
        runCurrent()
        advanceTimeBy(501)
        runCurrent()
        assertTrue(timed.state.value is WritePlanExecutor.PlanState.TargetChanged)
        assertTrue(dispatched.isEmpty())

        val cancelled = create()
        cancelled.submit("cancelled", listOf(WriteAction.Tap(1, 2)), listOf("点"), false,
            targetPkg = "app.one", mode = ConfirmMode.SMART, modelConfirm = setOf(0))
        runCurrent()
        cancelled.approveSend("cancelled")
        runCurrent()
        cancelled.cancel("cancelled")
        advanceTimeBy(100)
        runCurrent()
        assertEquals(WritePlanExecutor.PlanState.Stopped(0), cancelled.state.value)
        assertTrue(dispatched.isEmpty())
    }

    @Test fun launchDecisionReusesForegroundAndNeverReopensAfterConfirmation() {
        assertEquals(TargetLaunch.REUSE, chooseTargetLaunch("app.one", "app.one", false))
        assertEquals(TargetLaunch.REUSE, chooseTargetLaunch("app.one", "app.one", true))
        assertEquals(TargetLaunch.LAUNCH, chooseTargetLaunch("app.one", null, false))
        assertEquals(TargetLaunch.LAUNCH, chooseTargetLaunch("app.one", "app.other", false))
        assertEquals(TargetLaunch.STOP, chooseTargetLaunch("app.one", null, true))
        assertEquals(TargetLaunch.STOP, chooseTargetLaunch("app.one", "app.other", true))
    }

    @Test fun confirmingInitialOpenReusesReturnedTargetWithoutRelaunch() = runTest {
        var current: String? = "com.zhuolin.yunkai"
        var launches = 0
        lateinit var ex: WritePlanExecutor
        ex = WritePlanExecutor(backgroundScope, { "需要确认" }, { action ->
            val open = action as WriteAction.OpenApp
            when (chooseTargetLaunch(open.pkg, current, ex.resumedFromPause)) {
                TargetLaunch.REUSE -> ActionOutcome.COMPLETED
                TargetLaunch.LAUNCH -> { launches++; ActionOutcome.COMPLETED }
                TargetLaunch.STOP -> ActionOutcome.TARGET_UNAVAILABLE
            }
        }, retryDelayMs = 0, targetReady = { it == current }, targetWaitMs = 1_000, targetPollMs = 100)
        ex.submit("p1", listOf(WriteAction.OpenApp("app.one")), listOf("打开"), false, targetPkg = "app.one")
        runCurrent()
        assertTrue(ex.state.value is WritePlanExecutor.PlanState.SensitivePaused)
        ex.approve("p1")
        runCurrent()
        assertTrue(ex.state.value is WritePlanExecutor.PlanState.WaitingForTarget)
        current = "app.one"
        advanceTimeBy(100)
        runCurrent()
        assertEquals(0, launches)
        assertEquals(WritePlanExecutor.PlanState.Done(1), ex.state.value)
    }

    @Test fun foregroundChangeAfterReadyDoesNotRelaunch() = runTest {
        var launches = 0
        lateinit var ex: WritePlanExecutor
        ex = WritePlanExecutor(backgroundScope, { "需要确认" }, { action ->
            val open = action as WriteAction.OpenApp
            when (chooseTargetLaunch(open.pkg, "app.other", ex.resumedFromPause)) {
                TargetLaunch.REUSE -> ActionOutcome.COMPLETED
                TargetLaunch.LAUNCH -> { launches++; ActionOutcome.COMPLETED }
                TargetLaunch.STOP -> ActionOutcome.TARGET_UNAVAILABLE
            }
        }, retryDelayMs = 0, targetReady = { true })
        ex.submit("p1", listOf(WriteAction.OpenApp("app.one")), listOf("打开"), false, targetPkg = "app.one")
        runCurrent()
        ex.approve("p1")
        runCurrent()
        assertEquals(0, launches)
        assertTrue(ex.state.value is WritePlanExecutor.PlanState.TargetChanged)
    }

    @Test fun fullAutoStopsAndLocksWhenUserSwitchesAppsBetweenSteps() = runTest {
        var current: String? = "app.one"
        val attempted = mutableListOf<WriteAction>()
        val dispatched = mutableListOf<WriteAction>()
        val ex = WritePlanExecutor(backgroundScope, { null }, { action ->
            attempted += action
            if (checkTargetForeground(action, "app.one", current) != TargetForeground.MATCH) ActionOutcome.TARGET_UNAVAILABLE
            else { dispatched += action; current = "app.two"; ActionOutcome.COMPLETED }
        }, retryDelayMs = 0)
        val tap = WriteAction.Tap(1, 2)
        ex.submit("p1", listOf(tap, WriteAction.Back), listOf("点", "返回"), false, targetPkg = "app.one", mode = ConfirmMode.FULL_AUTO)
        runCurrent()
        assertEquals(listOf(tap, WriteAction.Back), attempted)
        assertEquals(listOf(tap), dispatched)
        assertTrue(ex.state.value is WritePlanExecutor.PlanState.TargetChanged)
        assertFalse(ex.submit("p2", listOf(tap), listOf("点"), false, targetPkg = "app.one"))
        ex.acknowledgeTargetChanged("wrong")
        assertTrue(ex.state.value is WritePlanExecutor.PlanState.TargetChanged)
        ex.acknowledgeTargetChanged("p1")
        assertTrue(ex.state.value is WritePlanExecutor.PlanState.Stopped)
    }

    @Test fun confirmationThenChangedForegroundStopsWithoutDispatch() = runTest {
        var current: String? = "app.one"
        var dispatched = 0
        var attempts = 0
        val ex = WritePlanExecutor(backgroundScope, { null }, { action ->
            attempts++
            if (checkTargetForeground(action, "app.one", current) != TargetForeground.MATCH) ActionOutcome.TARGET_UNAVAILABLE
            else { dispatched++; ActionOutcome.COMPLETED }
        }, retryDelayMs = 0, targetReady = { true })
        ex.submit("p1", listOf(WriteAction.Tap(1, 2)), listOf("点"), false,
            targetPkg = "app.one", mode = ConfirmMode.SMART, modelConfirm = setOf(0))
        runCurrent()
        assertTrue(ex.state.value is WritePlanExecutor.PlanState.SendConfirmPaused)
        current = "com.zhuolin.yunkai"
        ex.approveSend("p1")
        runCurrent()
        assertEquals(0, dispatched)
        assertEquals(1, attempts)
        assertTrue(ex.state.value is WritePlanExecutor.PlanState.TargetChanged)
    }

    @Test fun unknownForegroundStopsWithoutRetry() = runTest {
        var attempts = 0
        val ex = WritePlanExecutor(backgroundScope, { null }, { action ->
            attempts++
            if (checkTargetForeground(action, "app.one", null) != TargetForeground.MATCH) ActionOutcome.TARGET_UNAVAILABLE
            else ActionOutcome.COMPLETED
        }, retryDelayMs = 0)
        ex.submit("p1", listOf(WriteAction.Input("hello")), listOf("输入"), false, targetPkg = "app.one", mode = ConfirmMode.FULL_AUTO)
        runCurrent()
        assertEquals(1, attempts)
        assertTrue(ex.state.value is WritePlanExecutor.PlanState.TargetChanged)
    }
}
