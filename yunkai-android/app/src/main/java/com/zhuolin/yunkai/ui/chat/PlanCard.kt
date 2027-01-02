package com.zhuolin.yunkai.ui.chat

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.zhuolin.yunkai.service.screen.PlanEvent
import com.zhuolin.yunkai.service.screen.WriteAction
import com.zhuolin.yunkai.service.screen.WritePlanExecutor
import com.zhuolin.yunkai.ui.theme.GlassTokens
import com.zhuolin.yunkai.ui.theme.LocalGlassScheme

// 写操作计划卡（M2a-T6；2026-10-02 确认分级改造）：propose_plan 提交后出现在对话流里，
// 提交即自动执行（无整计划批准门），卡片是进度+暂停确认面板：分档确认/敏感急停在此放行，任意时刻可取消。
// 可见性由状态机决定：非终态（Executing/两种 Paused）才渲染，Done/Stopped 自动消失。
// 卡片只读 state（步骤/进度）+ lastLabels（步骤文案）；失败步与敏感暂停原因只在 events 里，
// 故额外收集事件（卡片在 Executing 起即上屏，早于任何 StepEcho/SensitivePaused 事件）。
// 已知降级：若用户在计划执行中途才回到本页，早于订阅的事件已丢弃 → 之前的失败步会显示为已完成。
@Composable
fun PlanCardHost(exec: WritePlanExecutor) {
    val st = exec.state.collectAsState().value
    if (st != null && st !is WritePlanExecutor.PlanState.Done && st !is WritePlanExecutor.PlanState.Stopped) {
        PlanCard(exec, st)
    }
}

@Composable
private fun PlanCard(exec: WritePlanExecutor, st: WritePlanExecutor.PlanState) {
    val glass = LocalGlassScheme.current
    val labels = exec.lastLabels
    val planId = exec.lastPlanId
    // StepEcho 成功 1 次、失败 2 次（失败会补一条 [失败] 回显）→ 计数判定失败步，避免耦合前缀文案
    var echoCount by remember { mutableStateOf<Map<Int, Int>>(emptyMap()) }
    var pauseReason by remember { mutableStateOf("") }
    LaunchedEffect(exec) {
        exec.events.collect { e ->
            when (e) {
                is PlanEvent.StepEcho -> echoCount = echoCount + (e.index to (echoCount[e.index] ?: 0) + 1)
                is PlanEvent.SensitivePaused -> pauseReason = e.reason
                else -> {}
            }
        }
    }

    // 当前步号：Paused 停在哪一步，就高亮哪一步（Pending 时无当前步）
    val current = when (st) {
        is WritePlanExecutor.PlanState.Executing -> st.index
        is WritePlanExecutor.PlanState.SensitivePaused -> st.index
        is WritePlanExecutor.PlanState.SendConfirmPaused -> st.index
        is WritePlanExecutor.PlanState.WaitingForTarget -> st.index
        else -> -1
    }
    val status = when (st) {
        is WritePlanExecutor.PlanState.Executing -> "执行中 ${st.index + 1}/${labels.size}"
        is WritePlanExecutor.PlanState.SensitivePaused -> {
            val reason = pauseReason.ifEmpty { exec.lastPauseReason }
            if (reason.isNotEmpty()) "敏感暂停：$reason" else "敏感暂停：当前页面命中敏感内容"
        }
        // 安全审计（run-1 F-3）：确认门直显该步真实动作（输入动作连注入文本一起亮出）——确认绑定参数本身
        is WritePlanExecutor.PlanState.SendConfirmPaused -> {
            val desc = when (val a = exec.lastActions.getOrNull(st.index)) {
                is WriteAction.Input -> "将输入「${a.text}」（可能发送给他人）"
                is WriteAction.Tap -> "将点击 (${a.x},${a.y})"
                is WriteAction.Swipe -> "将滑动"
                else -> "将执行该动作"
            }
            "等待确认：第 ${st.index + 1} 步 $desc"
        }
        is WritePlanExecutor.PlanState.WaitingForTarget -> "已确认，请手动切回目标应用；切回后继续，60 秒内未切回则停止。"
        is WritePlanExecutor.PlanState.Unknown -> st.reason
        is WritePlanExecutor.PlanState.TargetChanged -> st.reason
        else -> ""
    }

    Column(
        modifier = Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(GlassTokens.R_CARD.dp))
            .background(glass.glassBg)
            .border(GlassTokens.BORDER_W.dp, glass.glassBorder, RoundedCornerShape(GlassTokens.R_CARD.dp))
            .padding(12.dp),
        verticalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        // 安全审计（run-1 F-3）：计划级元数据（目的+目标应用）与每步真实参数随标签一并展示，
        // 用户批准的是完整参数对象而非仅模型自拟标签
        Text("写操作计划", fontSize = 13.sp, fontWeight = FontWeight.Medium, color = glass.textHi)
        if (exec.lastSummary.isNotBlank() || exec.lastTargetPkg.isNotBlank()) {
            val meta = listOf(
                exec.lastSummary.takeIf { it.isNotBlank() },
                exec.lastTargetPkg.takeIf { it.isNotBlank() }?.let { "目标 $it" },
            ).filterNotNull().joinToString(" · ")
            Text(meta, fontSize = 12.sp, color = glass.textMid, maxLines = 2)
        }
        for (i in labels.indices) {
            val failed = i in exec.failedSteps || (echoCount[i] ?: 0) >= 2
            val mark = when {
                failed -> "✗"
                current >= 0 && i < current -> "✓"
                i == current -> "▶"
                else -> "·"
            }
            val color = when {
                failed -> MaterialTheme.colorScheme.error
                i == current -> glass.accent
                current >= 0 && i < current -> glass.textMid
                else -> glass.textLow
            }
            val actionDesc = exec.lastActions.getOrNull(i)?.let { a ->
                when (a) {
                    is WriteAction.Tap -> "点击 (${a.x},${a.y})"
                    is WriteAction.LongPress -> "长按 (${a.x},${a.y}) ${a.durMs}ms"
                    is WriteAction.Swipe -> "滑动 (${a.x1},${a.y1})→(${a.x2},${a.y2})"
                    is WriteAction.Input -> if (a.submit) "输入「${a.text}」并提交" else "输入「${a.text}」"
                    is WriteAction.ImeAction -> "键盘动作 ${a.action}"
                    is WriteAction.Wait -> "等待 ${a.durMs}ms"
                    is WriteAction.OpenApp -> "打开应用 ${a.pkg}"
                    WriteAction.Back -> "返回"
                    WriteAction.Home -> "回到桌面"
                    WriteAction.Finished -> "完成"
                }
            } ?: ""
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                Text(mark, fontSize = 12.sp, color = color)
                Text(
                    if (actionDesc.isEmpty()) labels[i] else "${labels[i]}：$actionDesc",
                    fontSize = 13.sp, color = color, maxLines = 3,
                )
            }
        }
        if (status.isNotEmpty()) {
            Text(status, fontSize = 12.sp, color = if (st is WritePlanExecutor.PlanState.SensitivePaused) MaterialTheme.colorScheme.error else glass.textMid)
        }
        Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            when (st) {
                is WritePlanExecutor.PlanState.WaitingForTarget -> {
                    PlanBtn("停止", false) { exec.cancel(planId) }
                }
                is WritePlanExecutor.PlanState.Unknown -> {
                    PlanBtn("已核实，允许继续", true) { exec.acknowledgeUnknown(planId) }
                }
                is WritePlanExecutor.PlanState.TargetChanged -> {
                    PlanBtn("已核实，允许继续", true) { exec.acknowledgeTargetChanged(planId) }
                }
                is WritePlanExecutor.PlanState.SensitivePaused -> {
                    PlanBtn("继续", true) { exec.approve(planId) }
                    PlanBtn("取消", false) { exec.cancel(planId) }
                }
                is WritePlanExecutor.PlanState.SendConfirmPaused -> {
                    PlanBtn("确认", true) { exec.approveSend(planId) }
                    PlanBtn("取消", false) { exec.cancel(planId) }
                }
                else -> {}
            }
        }
    }
}

// 卡片内按钮：本地简化玻璃样式（不引用 settings 包 internal 的 GlassCard）
@Composable
private fun PlanBtn(label: String, accent: Boolean, onClick: () -> Unit) {
    val glass = LocalGlassScheme.current
    Box(
        modifier = Modifier
            .clip(RoundedCornerShape(14.dp))
            .background(if (accent) glass.accentSoft else glass.glassBgStrong)
            .border(GlassTokens.BORDER_W.dp, glass.glassBorder, RoundedCornerShape(14.dp))
            .clickable(onClick = onClick)
            .padding(horizontal = 16.dp, vertical = 7.dp),
    ) {
        Text(label, fontSize = 13.sp, color = if (accent) glass.accent else glass.textMid)
    }
}
