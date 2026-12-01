package com.zhuolin.yunkai.screen

import com.zhuolin.yunkai.service.screen.ActionOutcome
import com.zhuolin.yunkai.service.screen.FileOperationJournal
import com.zhuolin.yunkai.service.screen.OperationJournal
import com.zhuolin.yunkai.service.screen.PendingOperation
import com.zhuolin.yunkai.service.screen.WriteAction
import com.zhuolin.yunkai.service.screen.WritePlanExecutor
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.nio.file.Files

@OptIn(kotlinx.coroutines.ExperimentalCoroutinesApi::class)
class OperationJournalTest {
    @Test fun interruptedDispatchRestoresUnknownAndRequiresAcknowledgement() = runTest {
        val dir = Files.createTempDirectory("yunkai-journal").toFile()
        try {
            val journal = FileOperationJournal(dir.resolve("pending"))
            val oldScope = CoroutineScope(SupervisorJob() + StandardTestDispatcher(testScheduler))
            val release = CompletableDeferred<Unit>()
            val old = WritePlanExecutor(oldScope, { null }, { release.await(); ActionOutcome.COMPLETED }, journal = journal)
            assertTrue(old.submit("old", listOf(WriteAction.Back), listOf("返回"), false, targetPkg = "com.example"))
            runCurrent()
            assertEquals(PendingOperation("old", 0, "com.example", "back"), journal.read())
            oldScope.cancel()
            runCurrent()

            val restored = WritePlanExecutor(backgroundScope, { null }, { ActionOutcome.COMPLETED }, journal = FileOperationJournal(dir.resolve("pending")))
            assertTrue(restored.state.value is WritePlanExecutor.PlanState.Unknown)
            assertEquals("com.example", restored.lastTargetPkg)
            assertEquals(listOf("第 1 步：返回"), restored.lastLabels)
            assertFalse(restored.submit("new", listOf(WriteAction.Back), listOf("返回"), false))
            restored.acknowledgeUnknown("old")
            runCurrent()
            assertNull(journal.read())
            val nextRestart = WritePlanExecutor(backgroundScope, { null }, { ActionOutcome.COMPLETED }, journal = journal)
            assertNull(nextRestart.state.value)
        } finally { dir.deleteRecursively() }
    }

    @Test fun successfulAndUnstartedAttemptsClearMarker() = runTest {
        val dir = Files.createTempDirectory("yunkai-journal").toFile()
        try {
            val journal = FileOperationJournal(dir.resolve("pending"))
            val ok = WritePlanExecutor(backgroundScope, { null }, { ActionOutcome.COMPLETED }, journal = journal)
            ok.submit("a", listOf(WriteAction.Back), listOf("返回"), false)
            runCurrent()
            assertNull(journal.read())
            val rejected = WritePlanExecutor(backgroundScope, { null }, { ActionOutcome.NOT_STARTED }, retryDelayMs = 0, journal = journal)
            rejected.submit("b", listOf(WriteAction.Back), listOf("返回"), false)
            runCurrent()
            assertNull(journal.read())
        } finally { dir.deleteRecursively() }
    }

    @Test fun failedResolutionSyncKeepsPendingForRestart() {
        val dir = Files.createTempDirectory("yunkai-journal").toFile()
        try {
            val file = dir.resolve("pending")
            val op = PendingOperation("a", 2, "com.example", "input")
            FileOperationJournal(file).arm(op)
            val failing = FileOperationJournal(file) { throw java.io.IOException("sync failed") }
            try { failing.clear(); throw AssertionError("clear unexpectedly succeeded") }
            catch (_: java.io.IOException) { }
            assertEquals(op, FileOperationJournal(file).read())
        } finally { dir.deleteRecursively() }
    }

    @Test fun failedFinalDirectorySyncDoesNotLoseUnresolvedOperation() {
        val dir = Files.createTempDirectory("yunkai-journal").toFile()
        try {
            val file = dir.resolve("pending")
            FileOperationJournal(file).arm(PendingOperation("a", 0))
            var calls = 0
            val journal = FileOperationJournal(file) { if (++calls == 2) throw java.io.IOException("sync failed") }
            journal.clear()
            assertNull(journal.read())
            assertTrue(dir.resolve("pending.resolved").exists())
        } finally { dir.deleteRecursively() }
    }

    @Test fun journalFailurePreventsDispatchAndCorruptionRestoresUnknown() = runTest {
        var calls = 0
        val broken = object : OperationJournal {
            override fun read(): PendingOperation? = null
            override fun arm(operation: PendingOperation) { error("storage unavailable") }
            override fun clear() = Unit
        }
        val ex = WritePlanExecutor(backgroundScope, { null }, { calls++; ActionOutcome.COMPLETED }, journal = broken)
        ex.submit("a", listOf(WriteAction.Back), listOf("返回"), false)
        runCurrent()
        assertEquals(0, calls)
        assertTrue(ex.state.value is WritePlanExecutor.PlanState.Unknown)
        val dir = Files.createTempDirectory("yunkai-journal").toFile()
        try {
            val file = dir.resolve("pending").apply { writeText("corrupt") }
            val recovered = WritePlanExecutor(backgroundScope, { null }, { ActionOutcome.COMPLETED }, journal = FileOperationJournal(file))
            assertTrue(recovered.state.value is WritePlanExecutor.PlanState.Unknown)
            assertFalse(recovered.submit("b", listOf(WriteAction.Back), listOf("返回"), false))
        } finally { dir.deleteRecursively() }
    }
}
