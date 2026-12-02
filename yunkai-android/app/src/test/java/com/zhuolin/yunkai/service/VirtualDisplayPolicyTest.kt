package com.zhuolin.yunkai.service

import com.zhuolin.yunkai.service.screen.ScreenNotify
import com.zhuolin.yunkai.service.screen.virtual.ExecutionTrack
import com.zhuolin.yunkai.service.screen.virtual.MainTaskSummary
import com.zhuolin.yunkai.service.screen.virtual.VirtualDisplayPolicy
import com.zhuolin.yunkai.service.screen.virtual.VirtualLaunchResult
import com.zhuolin.yunkai.service.screen.virtual.VirtualShellNonceGate
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class VirtualDisplayPolicyTest {
    @Test
    fun executionTrackFromWireDefaultsToMain() {
        assertEquals(ExecutionTrack.MAIN_A11Y, ExecutionTrack.fromWire("a11y"))
        assertEquals(ExecutionTrack.BACKGROUND_VIRTUAL, ExecutionTrack.fromWire("virtual_display"))
        assertEquals(ExecutionTrack.MAIN_A11Y, ExecutionTrack.fromWire(null))
        assertEquals(ExecutionTrack.MAIN_A11Y, ExecutionTrack.fromWire(""))
        assertEquals(ExecutionTrack.MAIN_A11Y, ExecutionTrack.fromWire("unknown"))
        assertEquals("a11y", ExecutionTrack.MAIN_A11Y.wire)
    }

    @Test
    fun virtualDisplayRequiresBackgroundTrackApi34AndLiveShell() {
        assertFalse(VirtualDisplayPolicy.canUseVirtualDisplay(ExecutionTrack.MAIN_A11Y, 34, true))
        assertFalse(VirtualDisplayPolicy.canUseVirtualDisplay(ExecutionTrack.BACKGROUND_VIRTUAL, 33, true))
        assertFalse(VirtualDisplayPolicy.canUseVirtualDisplay(ExecutionTrack.BACKGROUND_VIRTUAL, 34, false))
        assertTrue(VirtualDisplayPolicy.canUseVirtualDisplay(ExecutionTrack.BACKGROUND_VIRTUAL, 34, true))
        assertTrue(VirtualDisplayPolicy.canUseVirtualDisplay(ExecutionTrack.BACKGROUND_VIRTUAL, 35, true))
    }

    @Test
    fun displayFlagsGrowAtApi33AndApi34() {
        val base = (1 shl 0) or (1 shl 3) or (1 shl 6) or (1 shl 7) or (1 shl 8)
        val api33 = (1 shl 10) or (1 shl 11) or (1 shl 12) or (1 shl 13)
        val api34 = (1 shl 14) or (1 shl 16)

        assertEquals(base, VirtualDisplayPolicy.computeDisplayFlags(30))
        assertEquals(base or api33, VirtualDisplayPolicy.computeDisplayFlags(33))
        assertEquals(base or api33 or api34, VirtualDisplayPolicy.computeDisplayFlags(34))
    }

    @Test
    fun mainScreenConflictChecksVisibleOrTopTask() {
        val tasks = listOf(
            MainTaskSummary(listOf("background.app"), isVisible = false),
            MainTaskSummary(listOf("target.app"), isVisible = true),
            MainTaskSummary(listOf("target.app"), isVisible = false),
        )
        assertTrue(VirtualDisplayPolicy.hasMainScreenConflict("target.app", tasks))
        assertTrue(VirtualDisplayPolicy.hasMainScreenConflict("background.app", tasks))

        val backgroundOnly = listOf(
            MainTaskSummary(listOf("other.app"), isVisible = false),
            MainTaskSummary(listOf("target.app"), isVisible = false),
        )
        assertFalse(VirtualDisplayPolicy.hasMainScreenConflict("target.app", backgroundOnly))
        assertFalse(VirtualDisplayPolicy.hasMainScreenConflict(" ", tasks))
    }

    @Test
    fun secureBlackFrameRequiresTwoBlackSamplesAndTopPackage() {
        assertTrue(VirtualDisplayPolicy.isSecureBlackFrame(true, true, "target.app"))
        assertFalse(VirtualDisplayPolicy.isSecureBlackFrame(false, true, "target.app"))
        assertFalse(VirtualDisplayPolicy.isSecureBlackFrame(true, false, "target.app"))
        assertFalse(VirtualDisplayPolicy.isSecureBlackFrame(true, true, null))
        assertFalse(VirtualDisplayPolicy.isSecureBlackFrame(true, true, " "))
    }

    @Test
    fun adbLaunchCommandAcceptsSafeTokensAndRejectsShellSyntax() {
        val command = VirtualDisplayPolicy.buildAdbLaunchCommand("com.example.app", "abcdef0123456789")
        assertEquals(
            "adb shell 'CLASSPATH=\$(pm path com.example.app | head -n 1 | cut -d: -f2-) " +
                "app_process /system/bin com.zhuolin.yunkai.service.screen.virtual.VirtualShellMain " +
                "com.example.app abcdef0123456789'",
            command,
        )

        val invalid = listOf(
            "",
            " ",
            "com.example app",
            "com.example\napp",
            "com.example;id",
            "com.example'",
            "com.example\"",
            "com.example$(id)",
        )
        invalid.forEach { token ->
            assertEquals("", VirtualDisplayPolicy.buildAdbLaunchCommand(token, "nonce123"))
            assertEquals("", VirtualDisplayPolicy.buildAdbLaunchCommand("com.example.app", token))
        }
    }

    @Test
    fun launchResultCodesMapToStableOutcomes() {
        assertEquals(VirtualLaunchResult.OK, VirtualLaunchResult.fromWireCode(VirtualLaunchResult.START_OK))
        assertEquals(
            VirtualLaunchResult.IN_USE_ON_MAIN,
            VirtualLaunchResult.fromWireCode(VirtualLaunchResult.START_IN_USE_ON_MAIN),
        )
        assertEquals(VirtualLaunchResult.NOT_FOUND, VirtualLaunchResult.fromWireCode(VirtualLaunchResult.START_NOT_FOUND))
        assertEquals(
            VirtualLaunchResult.IN_USE_BY_OTHER,
            VirtualLaunchResult.fromWireCode(VirtualLaunchResult.START_IN_USE_BY_OTHER),
        )
        assertEquals(VirtualLaunchResult.ERROR, VirtualLaunchResult.fromWireCode(VirtualLaunchResult.START_ERROR))
        assertEquals(VirtualLaunchResult.ERROR, VirtualLaunchResult.fromWireCode(-1))
    }

    @Test
    fun nonceGateIsSingleUseAndRotatesAfterConsumption() {
        val first = VirtualShellNonceGate.currentOrIssue()
        assertTrue(Regex("[0-9a-f]{32}").matches(first))
        assertEquals(first, VirtualShellNonceGate.currentOrIssue())
        assertFalse(VirtualShellNonceGate.consume(null))
        assertFalse(VirtualShellNonceGate.consume(" "))
        assertTrue(VirtualShellNonceGate.consume("  $first  "))
        assertFalse(VirtualShellNonceGate.consume(first))

        val second = VirtualShellNonceGate.currentOrIssue()
        assertNotEquals(first, second)
        assertTrue(VirtualShellNonceGate.consume(second))
    }

    @Test
    fun nonceMismatchDoesNotConsumeActiveNonce() {
        val active = VirtualShellNonceGate.currentOrIssue()
        val differentLastDigit = if (active.last() == '0') '1' else '0'
        assertFalse(VirtualShellNonceGate.consume(active.dropLast(1) + differentLastDigit))
        assertTrue(VirtualShellNonceGate.consume(active))
    }

    @Test
    fun takeoverNotificationUsesDistinctIdFromResultNotification() {
        val ids = setOf(
            ScreenNotify.ID_PROGRESS,
            ScreenNotify.ID_RESULT,
            ScreenNotify.ID_A11Y,
            ScreenNotify.ID_TAKEOVER,
        )
        assertEquals(4, ids.size)
        assertNotEquals(ScreenNotify.ID_RESULT, ScreenNotify.ID_TAKEOVER)
    }
}
