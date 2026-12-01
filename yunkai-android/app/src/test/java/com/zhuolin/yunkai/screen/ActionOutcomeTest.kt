package com.zhuolin.yunkai.screen

import com.zhuolin.yunkai.service.screen.ActionOutcome
import com.zhuolin.yunkai.service.screen.awaitGestureResult
import com.zhuolin.yunkai.service.screen.WriteAction
import com.zhuolin.yunkai.service.screen.WritePlanExecutor
import kotlinx.coroutines.async
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Test

@OptIn(kotlinx.coroutines.ExperimentalCoroutinesApi::class)
class ActionOutcomeTest {
    @Test fun acceptedGestureWaitsForCompletion() = runTest {
        lateinit var callback: (Boolean) -> Unit
        val task = async { awaitGestureResult(1000) { callback = it; true } }
        runCurrent()
        assertEquals(false, task.isCompleted)
        callback(true)
        assertEquals(ActionOutcome.COMPLETED, task.await())
    }

    @Test fun planDoesNotDispatchNextStepBeforeGestureCompletion() = runTest {
        lateinit var callback: (Boolean) -> Unit
        var calls = 0
        val ex = WritePlanExecutor(backgroundScope, { null }, {
            calls++
            if (calls == 1) awaitGestureResult(1000) { cb -> callback = cb; true }
            else ActionOutcome.COMPLETED
        }, retryDelayMs = 0)
        ex.submit("p", listOf(WriteAction.Swipe(1, 2, 3, 4, 200), WriteAction.Back), listOf("滑", "返回"), false)
        runCurrent()
        assertEquals(1, calls)
        callback(true)
        runCurrent()
        assertEquals(2, calls)
        assertEquals(WritePlanExecutor.PlanState.Done(2), ex.state.value)
    }

    @Test fun rejectedGestureNeverStarted() = runTest {
        assertEquals(ActionOutcome.NOT_STARTED, awaitGestureResult(1000) { false })
    }

    @Test fun cancelledGestureIsUnknownAndLateCompletionDoesNotChangeResult() = runTest {
        lateinit var callback: (Boolean) -> Unit
        val task = async { awaitGestureResult(1000) { callback = it; true } }
        runCurrent()
        callback(false)
        callback(true)
        assertEquals(ActionOutcome.UNKNOWN, task.await())
    }

    @Test fun missingCallbackTimesOutAsUnknown() = runTest {
        val task = async { awaitGestureResult(1000) { true } }
        runCurrent()
        advanceTimeBy(1001)
        runCurrent()
        assertEquals(ActionOutcome.UNKNOWN, task.await())
    }
}
