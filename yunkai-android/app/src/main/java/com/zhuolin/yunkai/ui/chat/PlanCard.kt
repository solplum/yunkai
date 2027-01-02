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
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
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
import com.zhuolin.yunkai.ui.components.StrokeCheckmark
import com.zhuolin.yunkai.ui.components.TideProgressOrb
import com.zhuolin.yunkai.ui.components.opticalRim
import com.zhuolin.yunkai.ui.theme.GlassTokens
import com.zhuolin.yunkai.ui.theme.LocalGlassScheme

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
        // Literal parameter disclosure required on confirmation pause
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
    val progress = if (labels.isNotEmpty() && current >= 0) {
        ((current + 0.5f) / labels.size.toFloat()).coerceIn(0.2f, 0.9f)
    } else 0.25f

    val shape = RoundedCornerShape(GlassTokens.R_CARD.dp)
    Column(
        modifier = Modifier
            .fillMaxWidth()
            .clip(shape)
            .background(glass.glassBg)
            .opticalRim(shape)
            .padding(14.dp),
        verticalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            TideProgressOrb(progress = progress, size = 24.dp)
            Text("写操作计划", fontSize = 13.5.sp, fontWeight = FontWeight.Medium, color = glass.textHi, modifier = Modifier.weight(1f))
        }
        if (exec.lastSummary.isNotBlank() || exec.lastTargetPkg.isNotBlank()) {
            val meta = listOfNotNull(
                exec.lastSummary.takeIf { it.isNotBlank() },
                exec.lastTargetPkg.takeIf { it.isNotBlank() }?.let { "目标 $it" },
            ).joinToString(" · ")
            Text(meta, fontSize = 12.sp, color = glass.textMid, maxLines = 2)
        }
        for (i in labels.indices) {
            val failed = i in exec.failedSteps || (echoCount[i] ?: 0) >= 2
            val completed = !failed && current >= 0 && i < current
            val color = when {
                failed -> glass.errorAccent
                i == current -> glass.accent
                completed -> glass.okAccent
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
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(7.dp)) {
                Box(Modifier.size(14.dp), contentAlignment = Alignment.Center) {
                    when {
                        failed -> Text("✗", fontSize = 11.sp, color = color)
                        completed -> StrokeCheckmark(progress = 1f, color = color, strokeWidth = 1.6.dp, modifier = Modifier.size(11.dp))
                        i == current -> Text("▶", fontSize = 10.sp, color = color)
                        else -> Text("·", fontSize = 13.sp, color = color)
                    }
                }
                Text(
                    if (actionDesc.isEmpty()) labels[i] else "${labels[i]}：$actionDesc",
                    fontSize = 13.sp,
                    color = if (completed) glass.textMid else color,
                    maxLines = 3,
                )
            }
        }
        if (status.isNotEmpty()) {
            Text(
                status,
                fontSize = 12.sp,
                color = if (st is WritePlanExecutor.PlanState.SensitivePaused) glass.errorAccent else glass.textMid,
            )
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

@Composable
private fun PlanBtn(label: String, accent: Boolean, onClick: () -> Unit) {
    val glass = LocalGlassScheme.current
    Box(
        modifier = Modifier
            .clip(RoundedCornerShape(14.dp))
            .background(if (accent) glass.accent else glass.glassBgStrong)
            .border(GlassTokens.BORDER_W.dp, glass.glassBorder, RoundedCornerShape(14.dp))
            .clickable(onClick = onClick)
            .padding(horizontal = 16.dp, vertical = 7.dp),
    ) {
        Text(
            label,
            fontSize = 13.sp,
            fontWeight = if (accent) FontWeight.Medium else FontWeight.Normal,
            color = if (accent) glass.onAccent else glass.textMid,
        )
    }
}
