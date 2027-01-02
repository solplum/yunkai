package com.zhuolin.yunkai.service.screen

import com.zhuolin.yunkai.YunkaiApp
import com.zhuolin.yunkai.service.skill.ScreenStepOutcome
import com.zhuolin.yunkai.service.skill.TrajectoryRecorder
import com.zhuolin.yunkai.service.tools.AgentTool
import com.zhuolin.yunkai.service.tools.BuiltinTools
import kotlinx.coroutines.delay
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put

// propose_plan（M2a-T6；2026-10-02 确认分级改造）：把「一批写操作」整包提交后自动执行。
// 工具只负责 提交 + 等终态：执行进度、分档确认、敏感急停全在 WritePlanExecutor 状态机与计划卡里，
// 工具消费同一单例的 state（非终态 = 计划卡在屏幕上），终态才把结果回填给模型。
// 确认模式（设置页三档）决定打扰程度：完全访问=全自动不拉前台不打扰；AI 自审/事事过问=
// 预测会暂停（或执行中真撞上暂停）才把云开拉到前台让用户看到确认按钮。
// 超时（用户长时间不理会）按「用户未确认」收敛：取消计划并返回，避免模型以为已终止而计划仍在执行。
// 失败自愈闭环：某步重试仍失败 → 计划带原因收敛 Stopped → 结果回传模型 → 模型调整后重提
// （低危新计划免确认直接执行）；实例内计数防同一轮无限重提（每次 send 重建工具表=实例即本轮）。
class PlanTool(
    private val app: YunkaiApp,
    private val isRoundCancelled: () -> Boolean = { false },
    private val recorder: TrajectoryRecorder? = null,
) : AgentTool() {
    override val name = "propose_plan"
    override val description = "提交写操作计划并全自动执行。参数 plan 为动作数组" +
        "（type: tap/long_press/swipe/input/ime_action/wait/back/home/finished；" +
        "tap 带 x,y；long_press 带 x,y,durMs(默认800ms)；" +
        "swipe 带 x1,y1,x2,y2,durMs；input 带 text 与可选 submit:true（输入后自动触发软键盘搜索/回车）；" +
        "ime_action 带可选 action(search/enter/done/go/send)；wait 带 durMs(50..15000ms)；" +
        "每项带 label 中文说明）。支持所有应用（含微信、QQ、音乐、自绘与横竖屏纯视觉画面）。" +
        "坐标按当前实时屏幕方向宽高校验；若某步失败会在结果中返回原因，可立即调整重提。"
    override val parametersJson =
        """{"type":"object","properties":{"summary":{"type":"string","description":"计划的一句话目的"},"target_pkg":{"type":"string","description":"计划将要操作的目标应用包名（从对话上下文判断）"},"plan":{"type":"array","items":{"type":"object","properties":{"confirm":{"type":"boolean","description":"标记该动作需用户确认（仅危险动作）"}}}}},"required":["summary","target_pkg","plan"]}"""

    // 本轮已提交计划数：ChatViewModel 每次 send/resume 重建工具表 → 本工具实例即一个用户轮，
    // 实例内计数 = 本轮内初提交 + 失败重提次数，防失败自愈死循环烧 token
    private var submits = 0

    override suspend fun execute(argsJson: String): String {
        val obj = parseObj(argsJson) ?: return BuiltinTools.err("参数不是合法 JSON 对象")
        val arr = obj["plan"] as? JsonArray ?: return BuiltinTools.err("缺少 plan 数组")
        if (arr.isEmpty()) return BuiltinTools.err("plan 为空：至少需要一个动作")

        val targetPkg = ((obj["target_pkg"] as? JsonPrimitive)?.content ?: "").trim()
        if (targetPkg.isEmpty()) return BuiltinTools.err("缺少 target_pkg：计划必须声明目标应用包名")
        val summary = ((obj["summary"] as? JsonPrimitive)?.content ?: "").trim()

        // 默认 FULL_AUTO 无阻碍全自动执行；仅用户显式切换 STRICT/SMART 时才启用确认暂停
        val mode = when (app.configStore.getConfirmMode()) {
            com.zhuolin.yunkai.store.ConfigStore.CONFIRM_STRICT -> ConfirmMode.STRICT
            com.zhuolin.yunkai.store.ConfigStore.CONFIRM_SMART -> ConfirmMode.SMART
            else -> ConfirmMode.FULL_AUTO
        }

        // 实时方向感知屏幕宽高（WindowMetrics.bounds，兼容横屏游戏与旋转）
        val (screenW, screenH) = currentScreenBounds(app)
        val schemaHint =
            "动作格式：tap/long_press:{x,y 整数像素坐标}；swipe:{x1,y1,x2,y2,durMs 可选}；" +
            "input:{text 非空, submit 可选布尔}；ime_action:{action 可选 search/enter/done/go/send}；" +
            "wait:{durMs 50..15000}；back/home/finished；open_app 由计划头部自动添加无需手写；" +
            "当前屏幕 ${screenW}x${screenH}，坐标不得越界"
        val modelConfirm = extractConfirmFlags(arr)
        val actions = ArrayList<WriteAction>(arr.size + 1)
        val labels = ArrayList<String>(arr.size + 1)
        actions.add(WriteAction.OpenApp(targetPkg))
        labels.add("打开目标应用")
        for (i in arr.indices) {
            val item = arr[i] as? JsonObject ?: return BuiltinTools.err("plan 第 ${i + 1} 项不是对象。$schemaHint")
            val action = modelPlanAction(item)
                ?: return BuiltinTools.err("plan 第 ${i + 1} 项非法（type 或字段有误）。$schemaHint")
            action.validate(screenW, screenH)?.let {
                return BuiltinTools.err("plan 第 ${i + 1} 项非法：$it。$schemaHint")
            }
            actions.add(action)
            val label = ((item["label"] as? JsonPrimitive)?.content ?: "").trim()
            labels.add(label.ifEmpty { "步骤 ${i + 1}" })
        }

        // 配额只计「通过校验、真正提交执行」的计划（2026-10-08 微信链路实测）：格式错误的计划
        // 根本没执行，若也烧配额，模型三连格式错就把 3 次预算烧光，整轮任务必然失败
        submits += 1
        if (submits > MAX_PLANS_PER_TURN) {
            return BuiltinTools.err("同一轮提交计划已达上限（$MAX_PLANS_PER_TURN 次）。" +
                "请基于已有工具结果总结进展、直接回答用户；确需继续操作请让用户发起新指令")
        }

        val exec = app.writePlanExecutor
        val planId = "p" + java.util.UUID.randomUUID().toString()
        android.util.Log.i("yunkai", "plan#$submits submit: ${actions.size} actions, mode=$mode")
        if (isRoundCancelled()) return BuiltinTools.err("本轮已取消，未提交计划")
        if (!exec.submit(planId, actions, labels, sensitiveHint = false, summary = summary,
                targetPkg = targetPkg, mode = mode, modelConfirm = modelConfirm,
                isRoundCancelled = isRoundCancelled)) {
            return BuiltinTools.err("已有计划在执行或结果尚未核实，请查看计划卡后再操作")
        }

        try {
        // 挂起等终态：计划卡在屏幕上推进状态机；执行中真撞上暂停（如中途进敏感页）
        // 同样要把云开带到前台，否则用户看不到暂停原因只能干等超时
        val deadline = System.currentTimeMillis() + TIMEOUT_MS
        var last = exec.state.value
        var wasPaused = false
        while (true) {
            if (isRoundCancelled()) {
                exec.cancel(planId)
                return "{\"plan_status\":\"unknown\",\"reason\":\"本轮已取消，已请求停止计划；当前动作可能仍在执行，请核实结果，勿重复操作\"}"
            }
            if (exec.lastPlanId != planId) {
                return "{\"plan_status\":\"unknown\",\"reason\":\"无法确认本计划状态，请核实结果，勿重复操作\"}"
            }
            val s = exec.state.value
            if (exec.lastPlanId != planId) {
                return "{\"plan_status\":\"unknown\",\"reason\":\"无法确认本计划状态，请核实结果，勿重复操作\"}"
            }
            if (s != null) last = s
            if (s is WritePlanExecutor.PlanState.Done || s is WritePlanExecutor.PlanState.Stopped ||
                s is WritePlanExecutor.PlanState.Unknown || s is WritePlanExecutor.PlanState.TargetChanged) break
            val paused = s is WritePlanExecutor.PlanState.SensitivePaused ||
                s is WritePlanExecutor.PlanState.SendConfirmPaused
            if (paused && !wasPaused) bringToForeground()
            wasPaused = paused
            if (System.currentTimeMillis() >= deadline) {
                // 取消请求不会中断正在执行的动作，超时不能宣称计划已停止。
                exec.cancel(planId)
                val waiting = s is WritePlanExecutor.PlanState.SensitivePaused ||
                    s is WritePlanExecutor.PlanState.SendConfirmPaused
                return "{\"plan_status\":\"unknown\",\"reason\":\"" +
                    (if (waiting) "等待用户确认超时" else "计划执行超时") +
                    "，已尝试停止；计划可能已结束或当前动作仍在执行，请核实结果，勿重复操作\"}"
            }
            delay(POLL_MS)
        }
        return when (val s = last) {
            is WritePlanExecutor.PlanState.Done -> {
                recorder?.recordPlanResult(
                    targetPkg = targetPkg,
                    summary = summary,
                    actions = actions,
                    labels = labels,
                    outcome = ScreenStepOutcome.VERIFIED,
                )
                buildJsonObject {
                    put("plan_done", true)
                    put("executed", s.executed)
                    put("result_verified", s.verified)
                    put(
                        "note",
                        if (s.verified) "每步动作已通过页面差分校验确认生效。"
                        else "动作步骤已执行。",
                    )
                }.toString()
            }
            is WritePlanExecutor.PlanState.TargetChanged -> when (val abort = s.verifyAbort) {
                is StepVerifyResult.SecureBlocked -> {
                    recorder?.recordPlanResult(
                        targetPkg = targetPkg,
                        summary = summary,
                        actions = actions,
                        labels = labels,
                        outcome = ScreenStepOutcome.SECURE_BLOCKED,
                        pitfallNote = abort.reason,
                    )
                    buildJsonObject {
                        put("plan_stopped", true)
                        put("secure_screen", true)
                        put("requires_human_takeover", true)
                        put("requires_user_review", true)
                        put("replan_required", false)
                        put("executed", s.executed)
                        put("pkg", abort.pkg)
                        put("reason", abort.reason)
                    }.toString()
                }
                else -> {
                    recorder?.recordPlanResult(
                        targetPkg = targetPkg,
                        summary = summary,
                        actions = actions,
                        labels = labels,
                        outcome = ScreenStepOutcome.FAILED,
                        pitfallNote = s.reason,
                    )
                    buildJsonObject {
                        put("plan_stopped", true)
                        put("requires_user_review", true)
                        put("executed", s.executed)
                        put("reason", s.reason)
                    }.toString()
                }
            }
            is WritePlanExecutor.PlanState.Unknown -> buildJsonObject {
                put("plan_status", "unknown")
                put("executed", s.executed)
                put("reason", s.reason)
            }.toString()
            is WritePlanExecutor.PlanState.Stopped -> when (val abort = s.verifyAbort) {
                is StepVerifyResult.NoEffect -> {
                    recorder?.recordPlanResult(
                        targetPkg = targetPkg,
                        summary = summary,
                        actions = actions,
                        labels = labels,
                        outcome = ScreenStepOutcome.NO_EFFECT,
                        pitfallNote = abort.reason,
                    )
                    buildJsonObject {
                        put("plan_stopped", true)
                        put("executed", s.executed)
                        put("result_verified", false)
                        put("abort_kind", "no_effect")
                        put("replan_required", true)
                        put("reason", abort.reason)
                        put("latest_snapshot", abort.latestSnapshot.take(4000))
                    }.toString()
                }
                is StepVerifyResult.UnexpectedOverlay -> {
                    recorder?.recordPlanResult(
                        targetPkg = targetPkg,
                        summary = summary,
                        actions = actions,
                        labels = labels,
                        outcome = ScreenStepOutcome.OVERLAY,
                        pitfallNote = abort.reason,
                    )
                    buildJsonObject {
                        put("plan_stopped", true)
                        put("executed", s.executed)
                        put("result_verified", false)
                        put("abort_kind", "unexpected_overlay")
                        put("overlay_pkg", abort.overlayPkg)
                        put("replan_required", true)
                        put("reason", abort.reason)
                        put("latest_snapshot", abort.latestSnapshot.take(4000))
                    }.toString()
                }
                else -> {
                    recorder?.recordPlanResult(
                        targetPkg = targetPkg,
                        summary = summary,
                        actions = actions,
                        labels = labels,
                        outcome = ScreenStepOutcome.FAILED,
                        pitfallNote = s.reason,
                    )
                    if (s.reason.isNotEmpty()) stoppedJson(s.executed, s.reason)
                    else "{\"plan_stopped\":true,\"executed\":${s.executed}}"
                }
            }
            // 理论上不可达（循环只在 Done/Stopped/超时退出），兜底按「未走完」收敛
            else -> "{\"reason\":\"计划状态未知，请核实结果后再操作\"}"
        }
        } catch (e: kotlinx.coroutines.CancellationException) {
            exec.cancel(planId)
            throw e
        }
    }

    private fun bringToForeground() {
        runCatching {
            app.packageManager.getLaunchIntentForPackage(app.packageName)?.let { up ->
                up.addFlags(android.content.Intent.FLAG_ACTIVITY_NEW_TASK)
                app.startActivity(up)
            }
        }.onFailure {
            // 门0 W-A4：BAL 限制（后台启动意图）或无 launch intent 时失败不再静默——
            // 暂停确认仍可经悬浮窗/通知推进，但要有痕迹可查
            android.util.Log.w("yunkai", "bringToForeground failed: ${it.message}（BAL/launch intent；确认可走悬浮窗推进）")
        }
    }

    // reason 来自动作标签（模型生成文本），可能含引号等字符——用 buildJsonObject 序列化保证转义安全
    private fun stoppedJson(executed: Int, reason: String): String = buildJsonObject {
        put("plan_stopped", true)
        put("executed", executed)
        put("reason", reason)
    }.toString()

    private fun parseObj(raw: String): JsonObject? = try {
        Json.parseToJsonElement(raw) as? JsonObject
    } catch (e: Exception) {
        null
    }

    private companion object {
        const val POLL_MS = 500L
        const val TIMEOUT_MS = 180_000L
        const val MAX_PLANS_PER_TURN = 50
    }
}

// 提交时静态预测是否会出现确认暂停（决定要不要把云开拉到前台给用户看确认钮）。
// 判定与执行时闸门同源 ConfirmTiers（单一事实源，防预测/执行漂移——审查 W3 收口）；
// 敏感页急停是执行期动态事件，由等待循环观察状态补拉，不在本预测内。
// 文件顶层纯函数：不依赖 YunkaiApp，ConfirmTiersTest 直测（审查 W5 收口）。
fun predictPause(mode: ConfirmMode, actions: List<WriteAction>, modelConfirm: Set<Int>): Boolean =
    actions.indices.any { i -> ConfirmTiers.requiresConfirm(mode, actions[i], flagged = i in modelConfirm) }

// 模型标记的需确认动作：plan 数组下标 → 执行器 actions 下标（计划头部固定多一个
// 「打开目标应用」，整体 +1——审查 W5 的偏移风险点，表驱动直测）。
// confirm 接受 JSON boolean true 与字符串 "true"（部分端点会把布尔降级成字符串下发）。
fun extractConfirmFlags(plan: JsonArray): Set<Int> = buildSet {
    for (i in plan.indices) {
        val item = plan[i] as? JsonObject ?: continue
        if ((item["confirm"] as? JsonPrimitive)?.content == "true") add(i + 1)
    }
}
