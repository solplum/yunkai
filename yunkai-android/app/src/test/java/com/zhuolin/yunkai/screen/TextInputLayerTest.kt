package com.zhuolin.yunkai.screen

import com.zhuolin.yunkai.service.screen.ActionOutcome
import com.zhuolin.yunkai.service.screen.ClipboardFallbackPolicy
import com.zhuolin.yunkai.service.screen.DirectTextInjector
import com.zhuolin.yunkai.service.screen.NoOpDirectTextInjector
import com.zhuolin.yunkai.service.screen.evaluateSetTextReadback
import com.zhuolin.yunkai.service.screen.ocrMatchesTarget
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class TextInputLayerTest {

    @Test
    fun evaluateSetTextReadback_acceptsTruncatedDiffAndOcrReadback() {
        assertEquals(
            ActionOutcome.COMPLETED,
            evaluateSetTextReadback(
                beforeText = "",
                afterText = "WLAN 设置",
                targetText = "WLAN",
                performed = true,
                ocrText = null,
                isPassword = false,
            ),
        )
        assertEquals(
            ActionOutcome.COMPLETED,
            evaluateSetTextReadback(
                beforeText = "",
                afterText = "",
                targetText = "你好世界",
                performed = true,
                ocrText = "搜索 你好世界",
                isPassword = false,
            ),
        )
        assertEquals(
            ActionOutcome.INPUT_UNAVAILABLE,
            evaluateSetTextReadback(
                beforeText = "旧值",
                afterText = "旧值",
                targetText = "新值",
                performed = true,
                ocrText = "旧值",
                isPassword = false,
            ),
        )
        // Short substring in OCR must not confirm a failed input of a longer target string
        assertEquals(
            ActionOutcome.INPUT_UNAVAILABLE,
            evaluateSetTextReadback(
                beforeText = "a",
                afterText = "a",
                targetText = "abc",
                performed = false,
                ocrText = "a",
                isPassword = false,
            ),
        )
        assertEquals(
            ActionOutcome.UNKNOWN,
            evaluateSetTextReadback(
                beforeText = null,
                afterText = null,
                targetText = "secret",
                performed = true,
                ocrText = null,
                isPassword = true,
            ),
        )
        // Truncated numeric readback ("100" when target was "1000") must NOT falsely confirm completion
        assertEquals(
            ActionOutcome.UNKNOWN,
            evaluateSetTextReadback(
                beforeText = "",
                afterText = "100",
                targetText = "1000",
                performed = true,
                ocrText = null,
                isPassword = false,
            ),
        )
    }

    @Test
    fun clipboardFallbackPolicy_enforcesSwitchPrivacyAndReadableOriginalClip() {
        assertNotNull(
            ClipboardFallbackPolicy.checkEligibility(
                userEnabled = false,
                text = "咖啡",
                hasPrimaryClip = false,
                primaryClipReadable = true,
            ),
        )
        assertNotNull(
            ClipboardFallbackPolicy.checkEligibility(
                userEnabled = true,
                text = "api_key: sk-123456789",
                hasPrimaryClip = false,
                primaryClipReadable = true,
            ),
        )
        assertNotNull(
            ClipboardFallbackPolicy.checkEligibility(
                userEnabled = true,
                text = "验证码是 123456",
                hasPrimaryClip = false,
                primaryClipReadable = true,
            ),
        )
        assertNotNull(
            ClipboardFallbackPolicy.checkEligibility(
                userEnabled = true,
                text = "普通文本",
                hasPrimaryClip = true,
                primaryClipReadable = false,
            ),
        )
        assertNotNull(
            ClipboardFallbackPolicy.checkEligibility(
                userEnabled = true,
                text = "普通文本",
                hasPrimaryClip = false,
                primaryClipReadable = false,
                clipboardAccessAllowed = false,
            ),
        )
        assertNotNull(
            ClipboardFallbackPolicy.checkEligibility(
                userEnabled = true,
                text = "普通文本",
                hasPrimaryClip = false,
                primaryClipReadable = false,
                clipboardAccessAllowed = true,
            ),
        )
        assertNotNull(
            ClipboardFallbackPolicy.preCheckTextAndSwitch(
                userEnabled = false,
                text = "普通文本",
            ),
        )
        assertNotNull(
            ClipboardFallbackPolicy.preCheckTextAndSwitch(
                userEnabled = true,
                text = "密码123456",
            ),
        )
        assertNull(
            ClipboardFallbackPolicy.checkEligibility(
                userEnabled = true,
                text = "明天下午两点开会",
                hasPrimaryClip = true,
                primaryClipReadable = true,
            ),
        )
        assertTrue(ocrMatchesTarget("hello world", "helloworld"))
        assertFalse(NoOpDirectTextInjector.isAvailable())
        val custom = object : DirectTextInjector {
            override fun isAvailable() = true
            override suspend fun injectText(text: String) = ActionOutcome.COMPLETED
        }
        assertTrue(custom.isAvailable())
    }
}
