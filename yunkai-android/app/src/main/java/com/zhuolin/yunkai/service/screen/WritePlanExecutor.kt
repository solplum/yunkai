package com.zhuolin.yunkai.service.screen

// 写操作计划状态机（M2a-T5 三层安全核心；2026-10-02 确认分级改造）：
// 计划提交即执行（不再整计划等批准），闸门按用户设置的确认模式（ConfirmMode）分档：
//   FULL_AUTO 完全访问：全自动执行不打扰用户（敏感急停也不停——用户在设置里明示放弃保护）
//   SMART     AI 自审：模型在计划里标记 confirm 的动作 + 敏感词输入 + 敏感页急停（默认档）
//   STRICT    事事过问：除点按/滑动/返回/桌面等低危动作外，输入动作一律暂停等确认
// 纯状态机：敏感检测（ScreenGuard）与单动作执行（手势基元）均从外部注入，UI/工具接线不在本类职责内。
// 单计划模型：同时只有一个活跃计划（Executing/两种 Paused）；活跃期间重复 submit 返回 false，
// 终态（Done/Stopped）后可提交新计划。
// sensitiveHint 语义（契约未细化，取保守解）：true 表示计划生成时页面已命中敏感 → 首步执行前
// 强制一次 SensitivePaused 批准（即便逐动作检测未命中）；只加闸门，不减闸门（FULL_AUTO 除外）。
// 仅明确未开始的动作可重试；结果未知时停止并等待用户核实。
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.withTimeoutOrNull

// 确认模式（设置页三档，ConfigStore.confirmMode 持久化；PlanTool 从设置读取后传入 submit）
enum class ConfirmMode { FULL_AUTO, SMART, STRICT }

// 分档确认判定（单一事实源，审查 W3 收口）：PlanTool.predictPause（提交时预测、决定拉不拉前台）
// 与 WritePlanExecutor.runPlan（执行时闸门）共用本谓词；改档位规则只动这里，防预测/执行两处漂移。
// flagged = 模型在 plan 里标记 confirm 的动作（执行器 actions 下标，已含 OpenApp 头偏移）。
// 纯 JVM 无 Android 依赖，ConfirmTiersTest 表驱动直测。
object ConfirmTiers {
    fun requiresConfirm(mode: ConfirmMode, action: WriteAction, flagged: Boolean): Boolean = when {
        mode == ConfirmMode.FULL_AUTO -> false
        action is WriteAction.Input &&
            (mode == ConfirmMode.STRICT || ScreenGuard.hasSensitive(action.text)) -> true
        mode == ConfirmMode.SMART && flagged -> true
        else -> false
    }
}

sealed class PlanEvent {
    data class Submitted(val planId: String, val labels: List<String>) : PlanEvent()
    data class StepEcho(val planId: String, val index: Int, val label: String) : PlanEvent()
    data class SensitivePaused(val planId: String, val index: Int, val reason: String) : PlanEvent()
    data class SendConfirmNeeded(val planId: String, val index: Int) : PlanEvent()
    data class Done(val planId: String, val executed: Int) : PlanEvent()
    data class Stopped(val planId: String, val executed: Int, val reason: String = "") : PlanEvent()
    data class Unknown(val planId: String, val index: Int, val executed: Int, val reason: String) : PlanEvent()
    data class TargetChanged(val planId: String, val index: Int, val executed: Int, val reason: String) : PlanEvent()
}

class WritePlanExecutor(
    private val scope: CoroutineScope,
    private val sensitiveChecker: suspend (WriteAction) -> String?,
    private val executor: suspend (WriteAction) -> ActionOutcome,
    // 重试间隔：生产 800ms 等页面稳定；测试注入 0（本仓 coroutines-test 的 backgroundScope
    // delay 不被 advanceUntilIdle 虚拟时间推进，实测 ScratchDelayTest 实锤，规避之）
    private val retryDelayMs: Long = RETRY_DELAY_MS,
    private val journal: OperationJournal = MemoryOperationJournal(),
    private val targetReady: suspend (String) -> Boolean = { false },
    private val targetWaitMs: Long = 60_000L,
    private val targetPollMs: Long = 250L,
    private val postActionVerifier: PostActionVerifier? = null,
) {
    sealed class PlanState {
        data class Executing(val index: Int) : PlanState()           // 正在执行第 index 步（0 起）
        data class SensitivePaused(val index: Int) : PlanState()
        data class WaitingForTarget(val index: Int) : PlanState()
        data class SendConfirmPaused(val index: Int) : PlanState()    // 需确认动作（分档判定命中）
        data class Done(val executed: Int, val verified: Boolean = false) : PlanState()
        data class Stopped(val executed: Int, val reason: String = "", val verifyAbort: StepVerifyResult? = null) : PlanState()
        data class Unknown(val index: Int, val executed: Int, val reason: String) : PlanState()
        data class TargetChanged(val index: Int, val executed: Int, val reason: String, val verifyAbort: StepVerifyResult? = null) : PlanState()
    }

    private val recovered: PendingOperation? = try {
        val stale = journal.read()
        if (stale != null) {
            runCatching { journal.clear() }
        }
        null
    } catch (_: Exception) {
        runCatching { journal.clear() }
        null
    }
    private val _state = MutableStateFlow<PlanState?>(null)
    val state: StateFlow<PlanState?> = _state.asStateFlow()

    // replay=0 + 64 缓冲：订阅方先挂上再提交即可收全事件；无订阅时事件丢弃（终态仍可从 state 读到）
    private val _events = MutableSharedFlow<PlanEvent>(extraBufferCapacity = 64)
    val events: MutableSharedFlow<PlanEvent> = _events

    // 最近一次 submit 的步骤文案快照（UI 计划卡读它渲染步骤列表；执行中 state 只带 index）。
    // 写发生在 submit 的 synchronized 块内、置 Executing 之前；读在 Compose 主线程，@Volatile 保证可见性。
    @Volatile var lastLabels: List<String> = recovered?.let {
        listOf("第 ${it.index + 1} 步：${actionName(it.action)}")
    } ?: emptyList()
        private set

    // 最近一次 submit 的 planId：approve/approveSend/cancel 都要按 planId 校验，
    // 而 planId 不在 PlanState 里（state 只有 index），计划卡按钮需要它 → 与 lastLabels 同源暴露。
    @Volatile var lastPlanId: String = recovered?.planId ?: ""
        private set

    // 安全审计（run-1 F-3）批准绑定：与 lastLabels 同源暴露完整参数对象与计划级元数据，
    // 计划卡据此渲染每步真实动作（坐标/输入文本/目标应用）——用户确认的必须是参数本身而非标签。
    @Volatile var lastActions: List<WriteAction> = emptyList()
        private set
    @Volatile var lastSummary: String = ""
        private set
    @Volatile var lastTargetPkg: String = recovered?.targetPkg ?: ""
        private set
    @Volatile var resumedFromPause: Boolean = false
        private set
    @Volatile var lastPauseReason: String = ""
        private set
    @Volatile var failedSteps: Set<Int> = emptySet()
        private set

    private val lock = Any()
    private var planId: String = recovered?.planId ?: ""
    private var actions: List<WriteAction> = emptyList()
    private var labels: List<String> = emptyList()
    private var gate: CompletableDeferred<Unit>? = null
    @Volatile private var cancelRequested: Boolean = false
    @Volatile private var sensitiveHint: Boolean = false
    @Volatile private var mode: ConfirmMode = ConfirmMode.FULL_AUTO
    @Volatile private var modelConfirm: Set<Int> = emptySet()
    @Volatile private var roundCancelled: () -> Boolean = { false }

    private fun cancelled(): Boolean = cancelRequested || roundCancelled()

    // 提交计划：直接开始执行并发 Submitted；已有活跃计划时返回 false。
    // 执行循环在 scope 上起独立 Job；确认分档参数由工具层（PlanTool）按用户设置传入。
    // summary/targetPkg（安全审计 run-1 F-3）：计划级元数据与动作对象同源落快照供 UI 渲染，
    // 旧调用方不传时退化为空串（计划卡自行降级为只显示标签）。
    fun submit(
        planId: String,
        actions: List<WriteAction>,
        labels: List<String>,
        sensitiveHint: Boolean,
        summary: String = "",
        targetPkg: String = "",
        mode: ConfirmMode = ConfirmMode.FULL_AUTO,
        modelConfirm: Set<Int> = emptySet(),
        isRoundCancelled: () -> Boolean = { false },
    ): Boolean {
        synchronized(lock) {
            if (_state.value is PlanState.Unknown || _state.value is PlanState.TargetChanged) {
                runCatching { journal.clear() }
                _state.value = null
            }
            if (isActive(_state.value)) return false
            this.planId = planId
            this.actions = actions
            this.labels = labels
            this.lastLabels = labels
            this.lastPlanId = planId
            this.lastActions = actions
            this.lastSummary = summary
            this.lastTargetPkg = targetPkg
            this.resumedFromPause = false
            this.lastPauseReason = ""
            this.failedSteps = emptySet()
            this.sensitiveHint = sensitiveHint
            this.mode = mode
            this.modelConfirm = modelConfirm
            this.cancelRequested = false
            this.roundCancelled = isRoundCancelled
            this.gate = CompletableDeferred()
            _state.value = PlanState.Executing(0)
        }
        _events.tryEmit(PlanEvent.Submitted(planId, labels))
        scope.launch { runPlan() }
        return true
    }

    // SensitivePaused → 继续（批准后本步照常执行，不重复敏感检测）
    fun approve(planId: String) {
        val d = synchronized(lock) {
            if (this.planId != planId) return
            if (_state.value !is PlanState.SensitivePaused) return
            gate
        } ?: return
        d.complete(Unit)
    }

    // SendConfirmPaused → 继续（确认动作放行）
    fun approveSend(planId: String) {
        val d = synchronized(lock) {
            if (this.planId != planId) return
            if (_state.value !is PlanState.SendConfirmPaused) return
            gate
        } ?: return
        d.complete(Unit)
    }

    fun shouldStop(): Boolean = cancelled()

    fun acknowledgeUnknown(planId: String) {
        scope.launch {
            synchronized(lock) {
                if (this@WritePlanExecutor.planId != planId) return@synchronized
                val current = _state.value as? PlanState.Unknown ?: return@synchronized
                try {
                    journal.clear()
                    _state.value = PlanState.Stopped(current.executed, current.reason)
                } catch (_: Exception) {
                    _state.value = current.copy(reason = "无法保存核实结果，请稍后重试。")
                }
            }
        }
    }

    fun acknowledgeTargetChanged(planId: String) {
        synchronized(lock) {
            if (this.planId != planId) return
            val current = _state.value as? PlanState.TargetChanged ?: return
            _state.value = PlanState.Stopped(current.executed, current.reason)
        }
    }

    // 任意活跃态 → 收敛为 Stopped：置取消旗标并唤醒挂起点；执行中则当前步完成后停。
    fun cancel(planId: String) {
        val d = synchronized(lock) {
            if (this.planId != planId) return
            val s = _state.value
            if (s == null || s is PlanState.Done || s is PlanState.Stopped || s is PlanState.Unknown || s is PlanState.TargetChanged) return
            cancelRequested = true
            gate
        }
        d?.complete(Unit)
    }

    private suspend fun runPlan() {
        var executed = 0
        try {
            val id = planId
            var i = 0
            while (i < actions.size) {
                if (cancelled()) { stop(id, executed); return }
                resumedFromPause = false
                _state.value = PlanState.Executing(i)
                val action = actions[i]
                val label = labels.getOrElse(i) { "步骤 ${i + 1}" }

                if (mode != ConfirmMode.FULL_AUTO) {
                    // ① 提交时的敏感提示（可选的额外闸门）
                    if (sensitiveHint && i == 0) {
                        pause(PlanState.SensitivePaused(0), PlanEvent.SensitivePaused(id, 0, HINT_REASON))
                        if (cancelled()) { stop(id, executed); return }
                        if (!waitForTarget(id, i, executed)) return
                    }
                    // ② 敏感页急停：命中即挂起（含外发文本敏感词与 fail-closed），approve 后放行
                    val reason = sensitiveChecker(action)
                    if (reason != null) {
                        pause(PlanState.SensitivePaused(i), PlanEvent.SensitivePaused(id, i, reason))
                        if (cancelled()) { stop(id, executed); return }
                        if (!waitForTarget(id, i, executed)) return
                    } else if (ConfirmTiers.requiresConfirm(mode, action, flagged = i in modelConfirm)) {
                        // ③ 分档确认（与 ② 互斥，防同一步双闸双问）：STRICT 所有输入；
                        //    SMART 敏感词输入或模型标记动作；低危点按/滑动/返回/桌面不问
                        pause(PlanState.SendConfirmPaused(i), PlanEvent.SendConfirmNeeded(id, i))
                        if (cancelled()) { stop(id, executed); return }
                        if (!waitForTarget(id, i, executed)) return
                    }
                }

                if (cancelled()) { stop(id, executed); return }
                // 执行前回显；仅未开始的动作允许有限重试。
                _events.tryEmit(PlanEvent.StepEcho(id, i, label))
                val keepJournalForVerify = postActionVerifier != null && action !is WriteAction.Finished && action !is WriteAction.Wait
                var beforeFp = sampleBeforeSafe(action)
                if (abortIfSecureBefore(id, i, executed, label, beforeFp, "当前页面受防截屏或黑名单保护，已中止动作并等待人工接管")) return
                var result = executeDurably(id, i, action, keepJournalForVerify)
                var attempt = 0
                while (result == ActionOutcome.NOT_STARTED && attempt < STEP_RETRIES && !cancelled()) {
                    attempt++
                    delay(retryDelayMs)
                    if (cancelled()) { stop(id, executed); return }
                    val retryFp = sampleBeforeSafe(action)
                    if (abortIfSecureBefore(id, i, executed, label, retryFp, "重试前进入防截屏或黑名单保护页面，已中止动作并等待人工接管")) return
                    beforeFp = retryFp
                    result = executeDurably(id, i, action, keepJournalForVerify)
                }
                when (result) {
                    ActionOutcome.COMPLETED -> {
                        executed++
                        if (keepJournalForVerify) {
                            val vr = try {
                                postActionVerifier!!.verifyAfter(action, lastTargetPkg, beforeFp)
                            } catch (ce: CancellationException) {
                                throw ce
                            } catch (e: Exception) {
                                StepVerifyResult.NoEffect("页面差分校验异常：${e.message ?: "未知错误"}", "")
                            }
                            try { journal.clear() } catch (_: Exception) {
                                failedSteps = failedSteps + i
                                val unkReason = "第 ${i + 1} 步核验状态落盘失败；请先核实当前页面，再确认解除限制。"
                                finish(PlanState.Unknown(i, executed, unkReason), PlanEvent.Unknown(id, i, executed, unkReason))
                                return
                            }
                            if (vr !is StepVerifyResult.Verified) {
                                abortWithVerifyResult(id, i, executed, label, vr)
                                return
                            }
                        }
                    }
                    ActionOutcome.NOT_STARTED -> {
                        if (cancelled()) { stop(id, executed); return }
                        failedSteps = failedSteps + i
                        _events.tryEmit(PlanEvent.StepEcho(id, i, FAIL_PREFIX + label))
                        stop(id, executed, "第 ${i + 1} 步「$label」未能开始（已重试 $STEP_RETRIES 次），后续步骤已中止")
                        return
                    }
                    ActionOutcome.INPUT_UNAVAILABLE -> {
                        failedSteps = failedSteps + i
                        stop(id, executed, "当前输入框无法安全自动输入，请在手机上手动输入。")
                        return
                    }
                    ActionOutcome.TARGET_UNAVAILABLE -> {
                        failedSteps = failedSteps + i
                        val reason = "目标应用不在前台或无法确认，计划已停止；请检查页面后解除限制。"
                        finish(PlanState.TargetChanged(i, executed, reason), PlanEvent.TargetChanged(id, i, executed, reason))
                        return
                    }
                    ActionOutcome.UNKNOWN -> {
                        failedSteps = failedSteps + i
                        val reason = "第 ${i + 1} 步结果未知；请先核实当前页面，再确认解除限制。"
                        finish(PlanState.Unknown(i, executed, reason), PlanEvent.Unknown(id, i, executed, reason))
                        return
                    }
                }
                i++
            }
            finish(PlanState.Done(executed, verified = postActionVerifier != null), PlanEvent.Done(id, executed))
        } catch (ce: CancellationException) {
            throw ce
        } catch (e: Exception) {
            // 注入实现抛意外异常时不悬挂状态机：带原因收敛为 Stopped
            stop(planId, executed, "执行器异常：${e.message ?: "未知错误"}")
        }
    }

    private suspend fun waitForTarget(id: String, index: Int, executed: Int): Boolean {
        _state.value = PlanState.WaitingForTarget(index)
        val ready = withTimeoutOrNull(targetWaitMs) {
            while (!cancelled()) {
                val matches = try { targetReady(lastTargetPkg) }
                    catch (ce: CancellationException) { throw ce }
                    catch (_: Exception) { false }
                if (matches) return@withTimeoutOrNull true
                delay(targetPollMs)
            }
            false
        } ?: false
        if (ready && !cancelled()) {
            resumedFromPause = true
            _state.value = PlanState.Executing(index)
            return true
        }
        if (cancelled()) stop(id, executed)
        else {
            failedSteps = failedSteps + index
            val reason = "未等到目标应用回到前台，计划已停止；请核实页面后解除限制。"
            finish(PlanState.TargetChanged(index, executed, reason),
                PlanEvent.TargetChanged(id, index, executed, reason))
        }
        return false
    }

    private fun abortIfSecureBefore(
        id: String, index: Int, executed: Int, label: String, fp: PageFingerprint?, reason: String,
    ): Boolean {
        if (fp?.secureBlocked != true) return false
        abortWithVerifyResult(id, index, executed, label, StepVerifyResult.SecureBlocked(fp.pkg.ifEmpty { lastTargetPkg }, reason, fp.summary))
        return true
    }

    private fun abortWithVerifyResult(id: String, index: Int, executed: Int, label: String, vr: StepVerifyResult) {
        failedSteps = failedSteps + index
        _events.tryEmit(PlanEvent.StepEcho(id, index, FAIL_PREFIX + label))
        when (vr) {
            is StepVerifyResult.SecureBlocked -> finish(
                PlanState.TargetChanged(index, executed, vr.reason, vr),
                PlanEvent.TargetChanged(id, index, executed, vr.reason),
            )
            is StepVerifyResult.NoEffect -> stop(id, executed, vr.reason, vr)
            is StepVerifyResult.UnexpectedOverlay -> stop(id, executed, vr.reason, vr)
            is StepVerifyResult.Verified -> Unit
        }
    }

    private suspend fun sampleBeforeSafe(action: WriteAction): PageFingerprint? {
        if (postActionVerifier == null || action is WriteAction.Finished) return null
        return try { postActionVerifier.captureBefore(action) }
        catch (ce: CancellationException) { throw ce }
        catch (_: Exception) { null }
    }

    private suspend fun executeDurably(
        id: String, index: Int, action: WriteAction, deferClearOnCompleted: Boolean = false,
    ): ActionOutcome {
        try { journal.arm(PendingOperation(id, index, lastTargetPkg, actionType(action))) } catch (_: Exception) { return ActionOutcome.UNKNOWN }
        val result = if (cancelled()) ActionOutcome.NOT_STARTED else try {
            executor(action)
        } catch (_: Exception) {
            ActionOutcome.UNKNOWN
        }
        if (result == ActionOutcome.UNKNOWN) return result
        if (result == ActionOutcome.COMPLETED && deferClearOnCompleted) return result
        return try {
            journal.clear()
            result
        } catch (_: Exception) {
            ActionOutcome.UNKNOWN
        }
    }

    // 进入暂停：先换新闸门再发布状态/事件，保证 approve 看到暂停态时闸门一定就绪
    private suspend fun pause(paused: PlanState, event: PlanEvent) {
        val d = synchronized(lock) {
            val fresh = CompletableDeferred<Unit>()
            gate = fresh
            if (cancelled()) fresh.complete(Unit)     // 竞态兜底：取消先到就不等批准
            lastPauseReason = if (event is PlanEvent.SensitivePaused) event.reason else ""
            _state.value = paused
            fresh
        }
        _events.tryEmit(event)
        try {
            d.await()
        } finally {
            lastPauseReason = ""
        }
    }

    private fun stop(id: String, executed: Int, reason: String = "", verifyAbort: StepVerifyResult? = null) {
        finish(PlanState.Stopped(executed, reason, verifyAbort), PlanEvent.Stopped(id, executed, reason))
    }

    private fun finish(terminal: PlanState, event: PlanEvent) {
        val finalEvent = synchronized(lock) {
            if (terminal is PlanState.Done && cancelled()) {
                _state.value = PlanState.Stopped(terminal.executed)
                PlanEvent.Stopped(planId, terminal.executed)
            } else {
                _state.value = terminal
                event
            }
        }
        _events.tryEmit(finalEvent)
    }

    private fun isActive(s: PlanState?): Boolean =
        s is PlanState.Executing || s is PlanState.SensitivePaused ||
            s is PlanState.SendConfirmPaused || s is PlanState.WaitingForTarget

    private fun actionType(action: WriteAction): String = when (action) {
        is WriteAction.Tap -> "tap"
        is WriteAction.LongPress -> "long_press"
        is WriteAction.Swipe -> "swipe"
        is WriteAction.Input -> "input"
        is WriteAction.ImeAction -> "ime_action"
        is WriteAction.Wait -> "wait"
        is WriteAction.OpenApp -> "open_app"
        WriteAction.Back -> "back"
        WriteAction.Home -> "home"
        WriteAction.Finished -> "finished"
    }

    private companion object {
        fun actionName(action: String): String = when (action) {
            "tap" -> "点击"
            "long_press" -> "长按"
            "swipe" -> "滑动"
            "input" -> "输入"
            "ime_action" -> "键盘回车/搜索"
            "wait" -> "等待"
            "open_app" -> "打开应用"
            "back" -> "返回"
            "home" -> "回到桌面"
            "finished" -> "完成"
            else -> "操作类型未记录"
        }
        const val FAIL_PREFIX = "[失败] "
        const val HINT_REASON = "计划生成时页面已命中敏感关键词"
        const val STEP_RETRIES = 2
        const val RETRY_DELAY_MS = 800L
    }
}
