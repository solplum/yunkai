package com.zhuolin.yunkai.ui.chat

import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.zhuolin.yunkai.service.LoopEvent
import com.zhuolin.yunkai.ui.components.BreathOrb
import com.zhuolin.yunkai.ui.components.FluentAccordion
import com.zhuolin.yunkai.ui.components.StrokeCheckmark
import com.zhuolin.yunkai.ui.components.TideProgressOrb
import com.zhuolin.yunkai.ui.components.VectorChevronIcon
import com.zhuolin.yunkai.ui.components.opticalRim
import com.zhuolin.yunkai.ui.theme.GlassTokens
import com.zhuolin.yunkai.ui.theme.LocalGlassScheme
import com.zhuolin.yunkai.ui.theme.LocalReducedMotion

internal fun timelineLabel(e: LoopEvent): String {
    if (e.kind == "tool_start") return "调用 ${e.toolName}…"
    if (e.kind == "tool_done") {
        val d = if (e.detail.isNotEmpty()) " " + e.detail.take(40) else ""
        return "完成$d"
    }
    if (e.kind == "answer") return "整理回答…"
    if (e.kind == "limit") return "已达步数上限"
    return e.kind
}

@Composable
internal fun ContinueChip(onContinue: () -> Unit) {
    val glass = LocalGlassScheme.current
    val shape = RoundedCornerShape(12.dp)
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clip(shape)
            .background(glass.glassBg)
            .opticalRim(shape)
            .clickable(onClick = onContinue)
            .padding(horizontal = 14.dp, vertical = 10.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text("▶", fontSize = 11.sp, color = glass.accent)
        Spacer(Modifier.size(8.dp))
        Text("继续未完成任务", fontSize = 13.sp, fontWeight = FontWeight.Medium, color = glass.textHi)
    }
}

@Composable
internal fun ThinkingRow(m: RenderMsg) {
    val glass = LocalGlassScheme.current
    val reduced = LocalReducedMotion.current
    var expanded by remember { mutableStateOf(!m.thinkingCollapsed) }
    val chevronRot by animateFloatAsState(
        targetValue = if (expanded) 90f else 180f,
        animationSpec = if (reduced) tween(0) else tween(GlassTokens.MS_STD, easing = GlassTokens.EASE),
        label = "thinkingChevron",
    )
    Column(modifier = Modifier.fillMaxWidth().padding(bottom = 6.dp)) {
        Row(
            modifier = Modifier
                .clip(CircleShape)
                .background(glass.glassBg)
                .border(GlassTokens.BORDER_W.dp, glass.glassBorderSubtle, CircleShape)
                .clickable { expanded = !expanded }
                .padding(horizontal = 11.dp, vertical = 5.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(6.dp),
        ) {
            Text("思考过程 · ${m.steps} 步", fontSize = 12.sp, color = glass.textMid)
            VectorChevronIcon(color = glass.textLow, size = 12.dp, rotationDeg = chevronRot)
        }
        FluentAccordion(expanded = expanded) {
            Text(
                m.thinking,
                fontSize = 12.sp,
                lineHeight = 19.sp,
                color = glass.textMid,
                modifier = Modifier
                    .padding(top = 6.dp)
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(12.dp))
                    .background(glass.glassBg)
                    .border(GlassTokens.BORDER_W.dp, glass.glassBorderSubtle, RoundedCornerShape(12.dp))
                    .padding(horizontal = 11.dp, vertical = 8.dp),
            )
        }
    }
}

@Composable
internal fun TimelineCard(
    timeline: List<LoopEvent>,
    thinking: String,
    steps: Int,
    failed: Boolean,
    onCancel: () -> Unit,
) {
    val glass = LocalGlassScheme.current
    val reduced = LocalReducedMotion.current
    val progress = if (failed) 0.3f else (0.28f + steps * 0.12f).coerceIn(0.28f, 0.86f)
    val cardShape = RoundedCornerShape(GlassTokens.R_CARD.dp)
    Column(
        modifier = Modifier
            .fillMaxWidth()
            .clip(cardShape)
            .background(glass.glassBg)
            .opticalRim(cardShape)
            .padding(14.dp),
        verticalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            if (steps >= 1) TideProgressOrb(progress = progress, size = 30.dp) else BreathOrb(size = 30.dp)
            Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                Text(
                    if (failed) "已停止（过程保留）" else if (steps >= 1) "执行中 · 第 $steps 步" else "思考中…",
                    fontSize = 13.5.sp,
                    fontWeight = FontWeight.Medium,
                    color = glass.textHi,
                )
                Text(
                    if (failed) "可检查步骤或重新发送" else if (steps >= 1) "正在调用工具并校验结果" else "正在组织思路与上下文",
                    fontSize = 11.sp,
                    color = glass.textLow,
                )
            }
            Box(
                modifier = Modifier
                    .clip(CircleShape)
                    .background(glass.glassBgStrong)
                    .glassBorder(CircleShape)
                    .clickable(onClick = onCancel)
                    .padding(horizontal = 12.dp, vertical = 6.dp),
            ) { Text("取消", fontSize = 12.5.sp, color = glass.textHi) }
        }
        if (timeline.isNotEmpty()) {
            Column(modifier = Modifier.fillMaxWidth().padding(start = 4.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                timeline.forEachIndexed { idx, e ->
                    val done = e.kind == "tool_done"
                    val isLast = idx == timeline.lastIndex
                    val nodeScale by animateFloatAsState(
                        targetValue = if (isLast && !failed) 1.18f else 1f,
                        animationSpec = if (reduced) tween(0) else GlassTokens.fluidSpring(),
                        label = "stepNodeScale",
                    )
                    Row(verticalAlignment = Alignment.Top, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                        Column(horizontalAlignment = Alignment.CenterHorizontally, modifier = Modifier.width(18.dp)) {
                            Box(
                                Modifier
                                    .size(18.dp)
                                    .graphicsLayer { scaleX = nodeScale; scaleY = nodeScale },
                                contentAlignment = Alignment.Center,
                            ) {
                                Box(
                                    Modifier
                                        .size(if (done) 16.dp else 9.dp)
                                        .clip(CircleShape)
                                        .background(if (done) glass.okAccent else glass.accent),
                                )
                                if (done) {
                                    StrokeCheckmark(
                                        progress = 1f,
                                        color = glass.paperBase,
                                        strokeWidth = 1.6.dp,
                                        modifier = Modifier.size(10.dp),
                                    )
                                }
                            }
                            if (!isLast) {
                                Box(Modifier.width(1.6.dp).height(10.dp).background(if (done) glass.okAccent else glass.glassRail))
                            }
                        }
                        Text(
                            timelineLabel(e),
                            fontSize = 12.5.sp,
                            color = if (done) glass.okAccent else if (e.kind == "limit") glass.warnAccent else glass.textMid,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                            modifier = Modifier.weight(1f),
                        )
                    }
                }
            }
        }
        if (thinking.isNotEmpty()) {
            val tail = remember(thinking) {
                if (thinking.length > 600) "…" + thinking.takeLast(600) else thinking
            }
            Text(tail, fontSize = 12.sp, lineHeight = 18.sp, color = glass.textMid.copy(alpha = 0.8f))
        }
    }
}

@Composable
internal fun CanvasGeneratingCard() {
    val glass = LocalGlassScheme.current
    val shape = RoundedCornerShape(GlassTokens.R_CARD.dp)
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clip(shape)
            .background(glass.glassBg)
            .opticalRim(shape)
            .padding(14.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        TideProgressOrb(progress = 0.62f, size = 30.dp)
        Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text("画布生成中…", fontSize = 13.5.sp, fontWeight = FontWeight.Medium, color = glass.textHi)
            Text("完成后将自动展开可交互卡片", fontSize = 11.sp, color = glass.textLow)
        }
    }
}
