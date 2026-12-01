package com.zhuolin.yunkai.screen

import com.zhuolin.yunkai.service.screen.ScreenBlacklist
import com.zhuolin.yunkai.service.screen.ScreenFormat
import com.zhuolin.yunkai.service.screen.ScreenGuard
import com.zhuolin.yunkai.service.screen.isActivityWindow
import com.zhuolin.yunkai.service.screen.ScreenNode
import com.zhuolin.yunkai.service.screen.ScreenRouteTable
import com.zhuolin.yunkai.service.screen.WriteAction
import com.zhuolin.yunkai.service.screen.evaluateSensitiveAction
import com.zhuolin.yunkai.service.screen.notifySummary
import com.zhuolin.yunkai.service.screen.parseOpenAppArg
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

// 屏幕感知纯逻辑单测（M1 门1）：路线表 / 黑名单 / 快照格式化 / 敏感词 / 通知摘要 / 参数解析
class ScreenLogicTest {

    // ── 路线表 ──
    @Test fun route_wechatDirectVision() {
        assertTrue(ScreenRouteTable.isVisionRoute("com.tencent.mm", emptySet()))
    }

    @Test fun route_settingsWalksNodeTree() {
        assertFalse(ScreenRouteTable.isVisionRoute("com.android.settings", emptySet()))
    }

    @Test fun route_learnedPkgTakesVision() {
        assertTrue(ScreenRouteTable.isVisionRoute("com.some.custom", setOf("com.some.custom")))
    }

    @Test fun route_emptyPkgNeverVision() {
        assertFalse(ScreenRouteTable.isVisionRoute("", emptySet()))
    }

    // ── 黑名单 ──
    @Test fun black_alipayBlockedByDefault() {
        assertTrue(ScreenBlacklist.isBlocked("com.eg.android.AlipayGphone", emptySet()))
    }

    @Test fun black_userAddedBlocked() {
        assertTrue(ScreenBlacklist.isBlocked("com.foo.bank", setOf("com.foo.bank")))
    }

    @Test fun black_normalAppPasses() {
        assertFalse(ScreenBlacklist.isBlocked("com.android.settings", emptySet()))
    }

    @Test fun black_emptyPkgPasses() {
        assertFalse(ScreenBlacklist.isBlocked("", emptySet()))
    }

    // ── 快照格式化 ──
    private val nodes = listOf(
        ScreenNode("设置", "TextView", 540, 120, false, false),
        ScreenNode("", "Switch", 990, 300, true, false),
        ScreenNode("secret", "EditText", 540, 420, true, true),
    )

    @Test fun fmt_containsTextAndBounds() {
        val s = ScreenFormat.format("com.android.settings", nodes)
        assertTrue(s.contains("当前应用: com.android.settings"))
        assertTrue(s.contains("\"设置\" @(540,120)"))
        assertTrue(s.contains("可点击"))
    }

    @Test fun fmt_passwordMarkedNoValue() {
        val s = ScreenFormat.format("pkg", nodes)
        assertTrue(s.contains("[密码框]"))
        assertFalse(s.contains("secret"))
    }

    @Test fun fmt_textNodeCountReported() {
        val s = ScreenFormat.format("pkg", nodes)
        assertTrue(s.contains("可读文本节点 2 个"))
    }

    // ── 敏感页关键词 ──
    @Test fun guard_hitsSensitive() {
        assertTrue(ScreenGuard.hasSensitive("确认转账 100 元"))
        assertTrue(ScreenGuard.hasSensitive("请输入验证码"))
    }

    @Test fun guard_passesNormal() {
        assertFalse(ScreenGuard.hasSensitive("今天的天气很好"))
    }

    // ── 通知摘要 ──
    @Test fun summary_takesFirstNonBlankLine() {
        assertEquals("微信 xx 群：3 条正事", notifySummary("\n微信 xx 群：3 条正事\n详情如下"))
    }

    @Test fun summary_truncatesLongLine() {
        val long = "很长的回答".repeat(50)
        val s = notifySummary(long, max = 60)
        assertEquals(61, s.length)
        assertTrue(s.endsWith("…"))
    }

    // ── open_app 参数解析 ──
    @Test fun arg_pkgWins() {
        assertEquals("com.tencent.mm", parseOpenAppArg("""{"pkg":"com.tencent.mm","name":"微信"}"""))
    }

    @Test fun arg_nameFallbackAndInvalid() {
        assertEquals("微信", parseOpenAppArg("""{"name":"微信"}"""))
        assertEquals("", parseOpenAppArg("not-json"))
        assertEquals("", parseOpenAppArg("""{}"""))
    }

    // ── P12：Activity 级窗口判定（2026-10-01 真机根因：MIUI 类名不含 Activity）──
    @Test fun actWin_miuiVariantsRecognized() {
        // 真机实拍类名：旧过滤器全部漏采 → 面板态读屏 fail-closed 的根因
        assertTrue(isActivityWindow("com.miui.home", "com.miui.home.launcher.Launcher"))
        assertTrue(isActivityWindow("com.android.settings", "com.android.settings.MiuiSettings"))
        assertTrue(isActivityWindow("com.android.settings", "com.android.settings.SubSettings"))
    }

    @Test fun actWin_stockAndThirdPartyRecognized() {
        assertTrue(isActivityWindow("com.google.android.apps.nexuslauncher", "com.google.android.apps.nexuslauncher.NexusLauncherActivity"))
        assertTrue(isActivityWindow("com.ss.android.ugc.aweme", "com.ss.android.ugc.aweme.splash.SplashActivity"))
        assertTrue(isActivityWindow("com.android.settings", "com.android.settings.Settings"))
    }

    @Test fun actWin_nonActivityWindowsExcluded() {
        // 输入法/系统UI/音量条/桌面小部件宿主—— pollution 防线（ADBKeyboard 污染旧案）
        assertFalse(isActivityWindow("com.baidu.input_mi", "android.inputmethodservice.SoftInputWindow"))
        assertFalse(isActivityWindow("com.android.adbkeyboard", "android.inputmethodservice.SoftInputWindow"))
        assertFalse(isActivityWindow("miui.systemui.plugin", "com.android.systemui.miui.volume.VolumePanelDialog"))
        assertFalse(isActivityWindow("miui.systemui.plugin", "android.widget.FrameLayout"))
        assertFalse(isActivityWindow("com.android.quicksearchbox", "android.widget.FrameLayout"))
        assertFalse(isActivityWindow("android", "android.widget.ImageView"))
    }

    @Test fun actWin_systemInterstitialExcluded() {
        // 门0 W-A2：分享面板/解析器等覆盖型临界面名字带 "Activity"，记成 fgPkg 会污染
        //「面板底下 app」记录 → 面板态读屏读错目标；排除名单先于允许名单判定
        assertFalse(isActivityWindow("com.android.internal.app", "com.android.internal.app.ChooserActivity"))
        assertFalse(isActivityWindow("com.android.internal.app", "com.android.internal.app.ResolverActivity"))
        // 排除名单只打精确模式，普通 Activity 不受牵连
        assertTrue(isActivityWindow("com.any", "com.any.ChooserHostActivity"))
    }

    @Test fun actWin_emptyFieldsExcluded() {
        assertFalse(isActivityWindow("", "com.any.Activity"))
        assertFalse(isActivityWindow("com.any", ""))
    }

    // ── 写操作前敏感评估（含自包名与遮挡防护）──
    @Test fun sens_openAppAllowsSelfPkgAndBlocksBlacklistedTarget() {
        val self = "com.zhuolin.yunkai"
        val selfPageWithSensitiveChat = self to listOf(ScreenNode("帮我输入密码支付", "TextView", 10, 10, false, false))
        assertEquals(null, evaluateSensitiveAction(WriteAction.OpenApp("com.android.settings"), self, selfPageWithSensitiveChat, null, emptySet()))
        assertTrue(evaluateSensitiveAction(WriteAction.OpenApp("com.eg.android.AlipayGphone"), self, selfPageWithSensitiveChat, null, emptySet())!!.contains("黑名单"))
    }

    @Test fun sens_tapFailsClosedWhenOccludedOrBlankOrMissing() {
        val self = "com.zhuolin.yunkai"
        val tap = WriteAction.Tap(100, 200)
        assertTrue(evaluateSensitiveAction(tap, self, null, null, emptySet())!!.contains("读不到"))
        assertTrue(evaluateSensitiveAction(tap, self, "" to emptyList(), null, emptySet())!!.contains("读不到"))
        assertTrue(evaluateSensitiveAction(tap, self, self to emptyList(), "com.android.settings", emptySet())!!.contains("遮挡"))
        assertTrue(evaluateSensitiveAction(tap, self, self to emptyList(), "com.eg.android.AlipayGphone", emptySet())!!.contains("黑名单"))
    }

    @Test fun sens_targetPasswordAndSensitiveKeywordHit() {
        val self = "com.zhuolin.yunkai"
        val tap = WriteAction.Tap(100, 200)
        val pwdPage = "com.demo.app" to listOf(ScreenNode("", "EditText", 50, 50, true, true))
        val kwPage = "com.demo.app" to listOf(ScreenNode("请输入短信验证码", "TextView", 50, 50, false, false))
        val cleanPage = "com.demo.app" to listOf(ScreenNode("首页", "TextView", 50, 50, false, false))
        assertTrue(evaluateSensitiveAction(tap, self, pwdPage, null, emptySet())!!.contains("密码框"))
        assertTrue(evaluateSensitiveAction(tap, self, kwPage, null, emptySet())!!.contains("敏感词"))
        assertEquals(null, evaluateSensitiveAction(tap, self, cleanPage, null, emptySet()))
        assertTrue(evaluateSensitiveAction(WriteAction.Input("转账密码123"), self, cleanPage, null, emptySet())!!.contains("待输入文本"))
    }

    @Test fun sens_panelOccludingFailsClosedEvenWhenUnderlyingAppWindowReturned() {
        val self = "com.zhuolin.yunkai"
        val cleanUnderlying = "com.android.settings" to listOf(ScreenNode("Settings", "TextView", 50, 50, false, false))
        val tap = WriteAction.Tap(100, 200)
        assertTrue(
            evaluateSensitiveAction(tap, self, cleanUnderlying, "com.android.settings", emptySet(), panelOccluding = true)!!
                .contains("遮挡"),
        )
        assertTrue(
            evaluateSensitiveAction(tap, self, cleanUnderlying, "com.eg.android.AlipayGphone", emptySet(), panelOccluding = true)!!
                .contains("黑名单"),
        )
        assertEquals(
            null,
            evaluateSensitiveAction(WriteAction.OpenApp("com.android.settings"), self, cleanUnderlying, "com.android.settings", emptySet(), panelOccluding = true),
        )
    }
}
