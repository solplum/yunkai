package com.zhuolin.yunkai.ui.chat

import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.tween
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.gestures.detectHorizontalDragGestures
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.zhuolin.yunkai.model.Conv
import com.zhuolin.yunkai.ui.components.VectorGearIcon
import com.zhuolin.yunkai.ui.components.opticalRim
import com.zhuolin.yunkai.ui.theme.GlassTokens
import com.zhuolin.yunkai.ui.theme.LocalGlassScheme
import com.zhuolin.yunkai.ui.theme.LocalReducedMotion
import com.zhuolin.yunkai.ui.theme.TextDark
import com.zhuolin.yunkai.ui.theme.TextFaint
import com.zhuolin.yunkai.ui.theme.rubberBand
import kotlinx.coroutines.launch
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

@OptIn(ExperimentalFoundationApi::class)
@Composable
fun HistoryDrawer(
    visible: Boolean,
    convs: List<Conv>,
    activeConvId: Long = -1L,
    onClose: () -> Unit,
    onNewConversation: () -> Unit,
    onOpenSettings: () -> Unit,
    onOpenConversation: (Long) -> Unit,
    onRename: (Conv) -> Unit,
    onTogglePin: (Conv) -> Unit,
    onArchive: (Conv) -> Unit,
) {
    val glass = LocalGlassScheme.current
    val reduced = LocalReducedMotion.current
    val scope = rememberCoroutineScope()
    var menuTarget by remember { mutableStateOf<Conv?>(null) }

    menuTarget?.let { c ->
        AlertDialog(
            onDismissRequest = { menuTarget = null },
            title = { Text(c.title, maxLines = 1, overflow = TextOverflow.Ellipsis) },
            text = {
                Column {
                    TextButton(onClick = { menuTarget = null; onRename(c) }) {
                        Text("重命名", color = TextDark)
                    }
                    TextButton(onClick = { menuTarget = null; onTogglePin(c) }) {
                        Text(if (c.pinned) "取消置顶" else "置顶", color = TextDark)
                    }
                    TextButton(onClick = { menuTarget = null; onArchive(c) }) {
                        Text("归档（30 天后自动删除）", color = TextDark)
                    }
                }
            },
            confirmButton = {},
            dismissButton = {
                TextButton(onClick = { menuTarget = null }) { Text("取消") }
            },
        )
    }

    val panelW = LocalConfiguration.current.screenWidthDp.dp * 0.80f
    val panelWf = panelW.value
    val hiddenXf = -panelWf
    val offsetX = remember { Animatable(hiddenXf) }

    LaunchedEffect(visible, panelWf) {
        val target = if (visible) 0f else hiddenXf
        if (offsetX.targetValue != target) {
            if (reduced) offsetX.snapTo(target)
            else offsetX.animateTo(target, tween(GlassTokens.MS_EMPH, easing = GlassTokens.EASE))
        }
    }

    if (visible || offsetX.value > hiddenXf) {
        Box(modifier = Modifier.fillMaxSize()) {
            val progress = ((offsetX.value + panelWf) / panelWf).coerceIn(0f, 1f)
            Box(
                modifier = Modifier
                    .fillMaxSize()
                    .background(Color.Black.copy(alpha = 0.36f * progress))
                    .clickable(
                        interactionSource = remember { MutableInteractionSource() },
                        indication = null,
                        onClick = onClose,
                    ),
            )

            Column(
                modifier = Modifier
                    .fillMaxHeight()
                    .fillMaxWidth(0.80f)
                    .offset(x = offsetX.value.dp)
                    .background(glass.paperBase)
                    .border(GlassTokens.BORDER_W.dp, glass.glassBorderSubtle)
                    .statusBarsPadding()
                    .navigationBarsPadding()
                    .padding(top = 16.dp)
                    .pointerInput(Unit) {
                        var dragTotal = 0f
                        detectHorizontalDragGestures(
                            onDragStart = { dragTotal = 0f },
                            onHorizontalDrag = { change, amount ->
                                change.consume()
                                dragTotal += amount
                                val candidate = rubberBand(offsetX.value + amount.toDp().value, hiddenXf, 0f, 28f)
                                scope.launch { offsetX.snapTo(candidate) }
                            },
                            onDragEnd = {
                                val dragged = dragTotal < 0f
                                if (dragged && offsetX.value < -panelWf * 0.25f) {
                                    onClose()
                                } else if (dragged) {
                                    scope.launch {
                                        if (reduced) offsetX.snapTo(0f)
                                        else offsetX.animateTo(0f, tween(GlassTokens.MS_STD, easing = GlassTokens.EASE))
                                    }
                                }
                            },
                            onDragCancel = {
                                scope.launch {
                                    val target = if (visible) 0f else hiddenXf
                                    if (reduced) offsetX.snapTo(target)
                                    else offsetX.animateTo(target, tween(GlassTokens.MS_STD, easing = GlassTokens.EASE))
                                }
                            },
                        )
                    },
            ) {
                Row(
                    modifier = Modifier.fillMaxWidth().padding(start = 20.dp, end = 16.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                ) {
                    Text("会话", fontSize = 18.sp, fontWeight = FontWeight.Bold, color = TextDark, modifier = Modifier.weight(1f))
                    Box(
                        modifier = Modifier
                            .size(34.dp)
                            .clip(CircleShape)
                            .background(glass.glassBg)
                            .opticalRim(CircleShape)
                            .semantics { contentDescription = "设置" }
                            .clickable(onClick = onOpenSettings),
                        contentAlignment = Alignment.Center,
                    ) {
                        Text("⚙", fontSize = 1.sp, color = glass.textHi, modifier = Modifier.alpha(0.01f))
                        VectorGearIcon(color = glass.textHi, size = 17.dp)
                    }
                }

                Row(
                    modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 12.dp),
                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                ) {
                    Button(
                        onClick = onNewConversation,
                        modifier = Modifier.weight(1f).height(38.dp),
                        shape = RoundedCornerShape(12.dp),
                        colors = ButtonDefaults.buttonColors(containerColor = glass.accent, contentColor = glass.onAccent),
                    ) { Text("＋ 新对话", fontSize = 14.sp, fontWeight = FontWeight.Medium) }
                }

                if (convs.isEmpty()) {
                    Text("暂无会话", fontSize = 14.sp, color = TextFaint, modifier = Modifier.padding(16.dp))
                } else {
                    LazyColumn(
                        modifier = Modifier.fillMaxWidth().weight(1f).padding(horizontal = 12.dp),
                        verticalArrangement = Arrangement.spacedBy(8.dp),
                    ) {
                        // Key strictly by stable DB id (never encode activeConvId or mutable fields in key)
                        items(convs, key = { it.id }) { c ->
                            val isActive = c.id == activeConvId
                            Row(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .clip(RoundedCornerShape(14.dp))
                                    .background(if (isActive) glass.accentSoft else glass.glassBg)
                                    .opticalRim(
                                        RoundedCornerShape(14.dp),
                                        topColor = if (isActive) glass.accent.copy(alpha = 0.65f) else glass.glassBorderTop,
                                        bottomColor = if (isActive) glass.accent.copy(alpha = 0.25f) else glass.glassBorderSubtle,
                                    )
                                    .combinedClickable(
                                        onClick = { onOpenConversation(c.id) },
                                        onLongClick = { menuTarget = c },
                                    )
                                    .padding(start = 8.dp, end = 12.dp, top = 11.dp, bottom = 11.dp),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(10.dp),
                            ) {
                                Box(
                                    Modifier
                                        .size(width = 2.5.dp, height = 24.dp)
                                        .clip(RoundedCornerShape(1.5.dp))
                                        .background(if (isActive) glass.accent else Color.Transparent),
                                )
                                Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                                    Text(
                                        if (c.pinned) "📌 " + c.title else c.title,
                                        fontSize = 14.sp,
                                        fontWeight = if (isActive) FontWeight.Medium else FontWeight.Normal,
                                        color = if (isActive) glass.textHi else glass.textMid,
                                        maxLines = 1,
                                        overflow = TextOverflow.Ellipsis,
                                    )
                                    Text(timeLabel(c.updatedAt), fontSize = 11.5.sp, color = glass.textLow)
                                }
                            }
                        }
                    }
                }

                Spacer(Modifier.height(16.dp))
            }
        }
    }
}

private fun timeLabel(ts: Long): String {
    val diffMin = (System.currentTimeMillis() - ts) / 60000
    if (diffMin < 1) return "刚刚"
    if (diffMin < 60) return "${diffMin}分钟前"
    if (diffMin < 60 * 24) return "${diffMin / 60}小时前"
    return SimpleDateFormat("M-d", Locale.getDefault()).format(Date(ts))
}
