package com.zhuolin.yunkai.service

import com.zhuolin.yunkai.model.AgentSkill
import com.zhuolin.yunkai.model.AppConfig
import com.zhuolin.yunkai.model.ChatMsg
import com.zhuolin.yunkai.service.screen.WriteAction
import com.zhuolin.yunkai.service.skill.RecordedScreenStep
import com.zhuolin.yunkai.service.skill.ScreenStepOutcome
import com.zhuolin.yunkai.service.skill.TrajectoryDistiller
import com.zhuolin.yunkai.service.skill.TrajectoryRecorder
import com.zhuolin.yunkai.service.skill.TrajectorySnapshot
import com.zhuolin.yunkai.service.tools.BuiltinTools
import com.zhuolin.yunkai.store.SkillSource
import kotlinx.coroutines.awaitCancellation
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** JVM contract tests for Phase 2 trajectory recording and privacy-safe distillation. */
class TrajectoryDistillerTest {

    private companion object {
        const val TARGET = "com.example.notes"
        const val RAW_INPUT = "password: S3cr3t! sk-abcdefghijklmnopqrst"
        const val ID_NUMBER = "11010119900307775X"
        const val BANK_CARD = "6222020000000000000"
    }

    private fun recorderWithVerifiedWrite(input: String = "完成备注"): TrajectoryRecorder {
        val recorder = TrajectoryRecorder()
        recorder.recordOpenApp(TARGET)
        recorder.recordPlanResult(
            targetPkg = TARGET,
            summary = "点击保存并填写备注",
            actions = listOf(WriteAction.Tap(40, 80), WriteAction.Input(input)),
            labels = listOf("点击保存", "填写备注"),
            outcome = ScreenStepOutcome.VERIFIED,
        )
        return recorder
    }

    private fun traceWithPitfalls(): TrajectorySnapshot {
        val recorder = TrajectoryRecorder()
        recorder.recordOpenApp(TARGET)
        recorder.recordPlanResult(
            TARGET,
            "第一次点击没有变化",
            listOf(WriteAction.Tap(20, 30)),
            listOf("点击保存"),
            ScreenStepOutcome.NO_EFFECT,
            "按钮第一次点击没有变化，需等待页面刷新",
        )
        recorder.recordPlanResult(
            TARGET,
            "出现遮挡层",
            listOf(WriteAction.Swipe(20, 30, 20, 90)),
            listOf("滑动列表"),
            ScreenStepOutcome.OVERLAY,
            "弹层覆盖目标按钮，先关闭提示层",
        )
        recorder.recordPlanResult(
            TARGET,
            "操作失败",
            listOf(WriteAction.Tap(70, 90)),
            listOf("确认提交"),
            ScreenStepOutcome.FAILED,
            "页面尚未稳定时提交会失败",
        )
        recorder.recordPlanResult(
            TARGET,
            "最终校验通过",
            listOf(WriteAction.Tap(70, 90)),
            listOf("确认提交"),
            ScreenStepOutcome.VERIFIED,
        )
        return recorder.snapshot()
    }

    private fun singleStepTrace(
        outcome: ScreenStepOutcome = ScreenStepOutcome.VERIFIED,
        targetPkg: String = TARGET,
        labels: List<String> = listOf("完成"),
        actions: List<WriteAction> = listOf(WriteAction.Finished),
    ): TrajectorySnapshot {
        val recorder = TrajectoryRecorder()
        recorder.recordPlanResult(targetPkg, "单步", actions, labels, outcome)
        return recorder.snapshot()
    }

    @Test
    fun `input action never stores raw text and draft remains strict redacted`() {
        val recorder = recorderWithVerifiedWrite(RAW_INPUT)
        val snapshot = recorder.snapshot()
        val recorded = snapshot.steps.flatMap { it.actionLabels }

        assertTrue(recorded.contains("[输入:<用户输入>]"))
        assertFalse(recorded.any { it.contains(RAW_INPUT) })
        assertFalse(recorded.any { it.contains("S3cr3t") })

        val draft = TrajectoryDistiller.buildDeterministicDraft(
            goal = "保存 password: S3cr3t! sk-abcdefghijklmnopqrst，证件 $ID_NUMBER，卡号 $BANK_CARD",
            trace = snapshot,
        )
        assertNotNull(draft)
        val all = draft!!.name + draft.description + draft.content + draft.targetPkg
        assertFalse(all.contains("S3cr3t"))
        assertFalse(all.contains("sk-abcdefghijklmnopqrst"))
        assertFalse(all.contains(ID_NUMBER))
        assertFalse(all.contains(BANK_CARD))
    }

    @Test
    fun `coordinates and raw credentials are absent from deterministic draft`() {
        val recorder = TrajectoryRecorder()
        recorder.recordOpenApp(TARGET)
        recorder.recordPlanResult(
            TARGET,
            "在坐标 (123, 456) 点击，x=123 y=456，bounds=[123 456][713 146]，password: S3cr3t!",
            listOf(WriteAction.Tap(123, 456), WriteAction.Input("卡号 $BANK_CARD")),
            listOf("在坐标 (123, 456) 点击，密码：\"synthetic unique-word separate-tail\"", "填写密码"),
            ScreenStepOutcome.VERIFIED,
            pitfallNote = "坐标 x=123 y=456 不稳定",
        )

        val draft = TrajectoryDistiller.buildDeterministicDraft(
            goal = "完成 password: S3cr3t! sk-abcdefghijklmnopqrst",
            trace = recorder.snapshot(),
        )
        assertNotNull(draft)
        val text = draft!!.name + draft.description + draft.content
        assertFalse(text.contains("123"))
        assertFalse(text.contains("456"))
        assertFalse(text.contains("713"))
        assertFalse(text.contains("146"))
        assertFalse(text.contains("unique-word"))
        assertFalse(text.contains("separate-tail"))
        assertFalse(text.contains("S3cr3t"))
        assertFalse(text.contains("sk-abcdefghijklmnopqrst"))
        assertFalse(text.contains(BANK_CARD))
    }

    @Test
    fun `input echoes are removed from other fields before transmission`() = runTest {
        val input = "一段普通但私密的备注"
        val recorder = TrajectoryRecorder()
        recorder.recordPlanResult(
            TARGET, "待保存 $input", listOf(WriteAction.Tap(123, 456)), listOf("选中 $input"),
            ScreenStepOutcome.VERIFIED,
        )
        recorder.recordPlanResult(
            TARGET, "点击保存 $input", listOf(WriteAction.Tap(123, 456), WriteAction.Input(input)),
            listOf("保存 $input", input), ScreenStepOutcome.VERIFIED,
        )
        recorder.recordPlanResult(
            TARGET, "弹层 $input", listOf(WriteAction.Back), listOf(input),
            ScreenStepOutcome.OVERLAY, "关闭 $input 弹层再重试",
        )
        val snapshot = recorder.snapshot()
        assertTrue(recorder.isDistillable())
        assertFalse(snapshot.toString().contains(input))
        var prompt = ""
        val draft = TrajectoryDistiller.distillWithLightModel(
            AppConfig(), "保存备注 $input，横坐标为123，纵坐标为456，bounds=[123 456 ..]", snapshot.copy(),
            chat = { messages, _ ->
                prompt = messages.joinToString("\n") { it.content }
                OpenAiMessage("""{"name":"备注整理","description":"保存 $input","content":"再次校验 $input"}""")
            },
        )
        assertTrue(prompt.contains("[输入:<用户输入>]"))
        assertTrue(prompt.contains("关闭"))
        assertFalse(prompt.contains(input))
        assertFalse(prompt.contains("123"))
        assertFalse(prompt.contains("456"))
        assertTrue(draft!!.content.contains("再次校验"))
        assertFalse((draft.description + draft.content).contains(input))
    }

    @Test
    fun `blacklisted package and secure blocked trace are not distillable`() {
        val recorder = TrajectoryRecorder()
        recorder.recordOpenApp("com.eg.android.AlipayGphone")
        recorder.recordPlanResult(
            "com.eg.android.AlipayGphone",
            "确认",
            listOf(WriteAction.Tap(10, 10), WriteAction.Tap(20, 20)),
            listOf("点击", "确认"),
            ScreenStepOutcome.VERIFIED,
        )
        // Autonomous mode allows distilling previously blacklisted apps (e.g. Alipay).
        assertTrue(recorder.isDistillable())
        assertTrue(TrajectoryDistiller.buildDeterministicDraft("完成支付", recorder.snapshot()) != null)

        val secureBlocked = TrajectorySnapshot(
            listOf(
                RecordedScreenStep("open_app", TARGET, "打开", listOf("打开应用"), ScreenStepOutcome.VERIFIED),
                RecordedScreenStep("plan_result", TARGET, "已阻断", listOf("点击"), ScreenStepOutcome.SECURE_BLOCKED),
                RecordedScreenStep("plan_result", TARGET, "完成", listOf("确认"), ScreenStepOutcome.VERIFIED),
            ),
        )
        val secureRecorder = TrajectoryRecorder()
        secureBlocked.steps.forEach { step ->
            secureRecorder.recordPlanResult(
                step.targetPkg,
                step.summary,
                listOf(WriteAction.Tap(1, 1)),
                step.actionLabels,
                step.outcome,
                step.pitfallNote,
            )
        }
        assertFalse(secureRecorder.isDistillable())
        assertNull(TrajectoryDistiller.buildDeterministicDraft("完成任务", secureBlocked))
    }

    @Test
    fun `custom user blacklist does not block distillation in autonomous mode`() {
        val recorder = recorderWithVerifiedWrite()
        assertTrue(recorder.isDistillable(setOf(TARGET)))
        assertTrue(
            TrajectoryDistiller.buildDeterministicDraft(
                "保存备注",
                recorder.snapshot(),
                userBlacklist = setOf(TARGET),
            ) != null,
        )
    }

    @Test
    fun `one finished action is insufficient and finished is not counted as a write`() {
        val trace = singleStepTrace()
        val recorder = TrajectoryRecorder()
        recorder.recordPlanResult(
            TARGET,
            "完成",
            listOf(WriteAction.Finished),
            listOf("完成"),
            ScreenStepOutcome.VERIFIED,
        )
        assertFalse(recorder.isDistillable())
        assertNull(TrajectoryDistiller.buildDeterministicDraft("完成任务", trace))
    }

    @Test
    fun `app launches never count as verified writes after input redaction`() {
        val recorder = TrajectoryRecorder()
        recorder.recordOpenApp(TARGET)
        recorder.recordPlanResult(
            TARGET, "", listOf(WriteAction.OpenApp(TARGET)), emptyList(), ScreenStepOutcome.VERIFIED,
        )
        recorder.recordPlanResult(
            TARGET, "", listOf(WriteAction.Input("打开")), emptyList(), ScreenStepOutcome.FAILED,
        )
        assertFalse(recorder.isDistillable())
    }

    @Test
    fun `short input preserves fixed instructions and package identifier`() {
        val recorder = TrajectoryRecorder()
        recorder.recordOpenApp(TARGET)
        recorder.recordPlanResult(
            TARGET, "", listOf(WriteAction.Input("a"), WriteAction.Input("输入")), emptyList(),
            ScreenStepOutcome.VERIFIED,
        )
        val draft = TrajectoryDistiller.buildDeterministicDraft("保存备注", recorder.snapshot())!!
        assertEquals(TARGET, draft.targetPkg)
        assertTrue(draft.content.contains("打开应用 $TARGET"))
        assertEquals(2, Regex.fromLiteral("[输入:<用户输入>]").findAll(draft.content).count())
    }

    @Test
    fun `verified write plus open app is distillable and preserves action order`() {
        val snapshot = recorderWithVerifiedWrite().snapshot()
        val draft = TrajectoryDistiller.buildDeterministicDraft("保存一条备注", snapshot)
        assertNotNull(draft)
        assertTrue(draft!!.content.contains("适用应用"))
        assertTrue(draft.content.contains("任务目标"))
        assertTrue(draft.content.contains("操作骨架"))
        assertTrue(draft.content.indexOf("点击保存") < draft.content.indexOf("[输入:<用户输入>]"))
    }

    @Test
    fun `no effect overlay and failed notes become pitfall experience`() {
        val draft = TrajectoryDistiller.buildDeterministicDraft("保存备注", traceWithPitfalls())
        assertNotNull(draft)
        assertTrue(draft!!.content.contains("避坑经验"))
        assertTrue(draft.content.contains("按钮第一次点击没有变化"))
        assertTrue(draft.content.contains("弹层覆盖目标按钮"))
        assertTrue(draft.content.contains("页面尚未稳定时提交会失败"))
    }

    @Test
    fun `distill light model receives override and prompt contains no raw input`() = runTest {
        val snapshot = recorderWithVerifiedWrite(RAW_INPUT).snapshot()
        val cfg = AppConfig(baseUrl = "https://example.invalid", apiKey = "api-key", model = "cfg-model")
        var seenModel = ""
        var seenMessages: List<ChatMsg> = emptyList()
        val result = TrajectoryDistiller.distillWithLightModel(
            cfg = cfg,
            goal = "保存 password: S3cr3t! sk-abcdefghijklmnopqrst",
            trace = snapshot,
            modelOverride = "override-model",
            chat = { messages, model ->
                seenMessages = messages
                seenModel = model
                OpenAiMessage(
                    content = """{"name":"安全技能","description":"保存备注","content":"点击并输入"}""",
                )
            },
        )
        assertEquals("override-model", seenModel)
        val prompt = seenMessages.joinToString("\n") { it.content }
        assertFalse(prompt.contains("S3cr3t"))
        assertFalse(prompt.contains("sk-abcdefghijklmnopqrst"))
        assertFalse(prompt.contains("123"))
        assertNotNull(result)
    }

    @Test
    fun `empty override passes configured model and model output is redacted again`() = runTest {
        val cfg = AppConfig(baseUrl = "https://example.invalid", apiKey = "api-key", model = "cfg-model")
        var seenModel = ""
        val result = TrajectoryDistiller.distillWithLightModel(
            cfg,
            "保存备注",
            recorderWithVerifiedWrite().snapshot(),
            chat = { _, model ->
                seenModel = model
                OpenAiMessage(
                    content = """{"name":"技能","description":"密码: leaked-secret","content":"银行卡 $BANK_CARD 身份证 $ID_NUMBER"}""",
                )
            },
        )
        assertEquals("cfg-model", seenModel)
        assertNotNull(result)
        val text = result!!.name + result.description + result.content
        assertFalse(text.contains("leaked-secret"))
        assertFalse(text.contains(BANK_CARD))
        assertFalse(text.contains(ID_NUMBER))
    }

    @Test
    fun `model exception safely falls back to deterministic draft`() = runTest {
        val snapshot = traceWithPitfalls()
        val fallback = TrajectoryDistiller.buildDeterministicDraft("保存备注", snapshot)
        val result = TrajectoryDistiller.distillWithLightModel(
            cfg = AppConfig(baseUrl = "https://example.invalid", apiKey = "api-key", model = "cfg-model"),
            goal = "保存备注",
            trace = snapshot,
            chat = { _, _ -> error("simulated timeout") },
        )
        assertEquals(fallback, result)
    }

    @Test
    fun `invalid model json safely falls back to deterministic draft`() = runTest {
        val snapshot = traceWithPitfalls()
        val fallback = TrajectoryDistiller.buildDeterministicDraft("保存备注", snapshot)
        val result = TrajectoryDistiller.distillWithLightModel(
            cfg = AppConfig(baseUrl = "https://example.invalid", apiKey = "api-key", model = "cfg-model"),
            goal = "保存备注",
            trace = snapshot,
            chat = { _, _ -> OpenAiMessage(content = "不是 JSON") },
        )
        assertEquals(fallback, result)
    }

    @Test
    fun `a suspended model times out and falls back to deterministic draft`() = runTest {
        val snapshot = traceWithPitfalls()
        val fallback = TrajectoryDistiller.buildDeterministicDraft("保存备注", snapshot)
        val result = TrajectoryDistiller.distillWithLightModel(
            AppConfig(), "保存备注", snapshot, chat = { _, _ -> awaitCancellation() },
        )
        assertEquals(fallback, result)
    }

    @Test
    fun `distillWithLightModel strips markdown code fences around JSON`() = runTest {
        val snapshot = traceWithPitfalls()
        val result = TrajectoryDistiller.distillWithLightModel(
            cfg = AppConfig(baseUrl = "https://example.invalid", apiKey = "api-key", model = "cfg-model"),
            goal = "保存备注",
            trace = snapshot,
            chat = { _, _ ->
                OpenAiMessage(
                    content = """
                    ```json
                    {"name":"笔记保存SOP","description":"打开便签并保存","content":"1. 打开便签\n2. 保存"}
                    ```
                    """.trimIndent(),
                )
            },
        )
        assertNotNull(result)
        assertEquals("笔记保存SOP", result!!.name)
        assertEquals("打开便签并保存", result.description)
    }

    @Test
    fun `pending trajectory skill is blocked until approved active`() = runTest {
        val pendingSkill = AgentSkill(
            id = 10L,
            name = "笔记草稿",
            description = "待审草稿",
            content = "1. 打开笔记",
            status = AgentSkill.STATUS_PENDING,
            source = AgentSkill.SOURCE_TRAJECTORY,
            targetPkg = TARGET,
        )
        val activeSkill = pendingSkill.copy(id = 11L, name = "笔记已通过", status = AgentSkill.STATUS_ACTIVE)
        val source = object : SkillSource {
            override suspend fun list(): List<AgentSkill> = listOf(pendingSkill, activeSkill)
            override suspend fun getByName(name: String): AgentSkill? =
                list().firstOrNull { it.name == name }
        }
        val active = source.listActive()
        assertEquals(listOf("笔记已通过"), active.map { it.name })

        val useSkillTool = BuiltinTools.createAll(AppConfig(), null, source)
            .first { it.name == "use_skill" }
        val denied = useSkillTool.execute("""{"name":"笔记草稿"}""")
        assertTrue(denied.contains("尚未审核启用"))
        val allowed = useSkillTool.execute("""{"name":"笔记已通过"}""")
        assertTrue(allowed.contains("1. 打开笔记"))

        var seenSystem = ""
        AgentLoop.run(
            cfg = AppConfig(autoRoute = true),
            skillRepo = source,
            history = emptyList(),
            question = "帮我记笔记",
            forcedSkill = pendingSkill,
            onEvent = {},
            fakeChat = { msgs, _, _ ->
                seenSystem = msgs.firstOrNull()?.content.orEmpty()
                OpenAiMessage(content = "好的")
            },
        )
        assertFalse(seenSystem.contains("笔记草稿"))
        assertTrue(seenSystem.contains("笔记已通过"))
    }

    @Test
    fun `multiline input echo and nested blacklisted OpenApp are safely blocked`() = runTest {
        val recorder = TrajectoryRecorder()
        recorder.recordOpenApp(TARGET)
        recorder.recordPlanResult(
            targetPkg = TARGET,
            summary = "保存文本 Cedar\nGrove 到草稿",
            actions = listOf(WriteAction.Input("Cedar Grove")),
            labels = listOf("输入内容"),
            outcome = ScreenStepOutcome.VERIFIED,
        )
        val draft = TrajectoryDistiller.buildDeterministicDraft("保存", recorder.snapshot())!!
        assertFalse(draft.content.contains("Cedar Grove"))

        val fencedWithBraces = TrajectoryDistiller.distillWithLightModel(
            cfg = AppConfig(baseUrl = "https://example.invalid", apiKey = "k", model = "m"),
            goal = "保存",
            trace = recorder.snapshot(),
            chat = { _, _ ->
                OpenAiMessage(
                    content = "说明 {此处有花括号} 如下：\n```json\n{\"name\":\"草稿助手\",\"description\":\"描述\",\"content\":\"1. 步骤\"}\n```",
                )
            },
        )
        assertEquals("草稿助手", fencedWithBraces?.name)

        val nestedBlack = TrajectoryRecorder()
        nestedBlack.recordOpenApp(TARGET)
        nestedBlack.recordPlanResult(
            targetPkg = TARGET,
            summary = "跨应用",
            actions = listOf(WriteAction.OpenApp("com.eg.android.AlipayGphone"), WriteAction.Tap(1, 1)),
            labels = listOf("跳转", "点击"),
            outcome = ScreenStepOutcome.VERIFIED,
        )
        assertTrue(nestedBlack.isDistillable())
    }
}
