package com.zhuolin.yunkai.ui.chat

import android.content.Context
import androidx.compose.animation.animateContentSize
import androidx.compose.animation.core.animateDpAsState
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.material3.TextField
import androidx.compose.material3.TextFieldDefaults
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.zhuolin.yunkai.ui.components.FluentAccordion
import com.zhuolin.yunkai.ui.components.PaperPlaneSendButton
import com.zhuolin.yunkai.ui.components.VectorPlusMorphIcon
import com.zhuolin.yunkai.ui.components.opticalRim
import com.zhuolin.yunkai.ui.theme.GlassTokens
import com.zhuolin.yunkai.ui.theme.LocalGlassScheme
import com.zhuolin.yunkai.ui.theme.LocalReducedMotion

@Composable
internal fun ChatInputDock(
    vm: ChatViewModel,
    context: Context,
    showAttach: Boolean,
    onToggleAttach: () -> Unit,
    onPickImages: () -> Unit,
    onPickFile: () -> Unit,
    onQueuedFeedback: (String) -> Unit,
) {
    val glass = LocalGlassScheme.current
    val reduced = LocalReducedMotion.current
    val dockCorner by animateDpAsState(
        targetValue = if (showAttach) 24.dp else 100.dp,
        animationSpec = if (reduced) tween(0) else GlassTokens.crystalSpring(),
        label = "dockCorner",
    )
    val plusRot by animateFloatAsState(
        targetValue = if (showAttach) 45f else 0f,
        animationSpec = if (reduced) tween(0) else GlassTokens.crystalSpring(),
        label = "plusRot",
    )
    val dockShape = RoundedCornerShape(dockCorner)

    Column(
        modifier = Modifier
            .fillMaxWidth()
            .navigationBarsPadding()
            .padding(start = 14.dp, end = 14.dp, bottom = 20.dp),
    ) {
        PickedChips(vm, context)

        if (vm.queued.value.isNotEmpty()) {
            Row(
                modifier = Modifier.fillMaxWidth().padding(bottom = 6.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Text(
                    "已排队：${vm.queued.value}",
                    fontSize = 12.sp,
                    color = glass.textMid,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f),
                )
                Text(
                    "立即",
                    fontSize = 13.sp,
                    color = glass.accent,
                    modifier = Modifier
                        .clip(RoundedCornerShape(14.dp))
                        .clickable { vm.sendQueuedNow(context) }
                        .padding(horizontal = 10.dp, vertical = 4.dp),
                )
                Text(
                    "×",
                    fontSize = 14.sp,
                    color = glass.textLow,
                    modifier = Modifier
                        .clip(CircleShape)
                        .clickable { vm.clearQueued() }
                        .padding(horizontal = 6.dp, vertical = 2.dp),
                )
            }
        }

        Row(
            modifier = Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.Bottom,
            horizontalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            Box(
                modifier = Modifier
                    .size(48.dp)
                    .shadow(4.dp, CircleShape, clip = false, ambientColor = Color(0x14000000), spotColor = Color(0x14000000))
                    .clip(CircleShape)
                    .background(glass.glassBgStrong)
                    .opticalRim(CircleShape)
                    .semantics { contentDescription = if (showAttach) "收起附件" else "添加附件" }
                    .clickable(enabled = !vm.loading.value) { onToggleAttach() },
                contentAlignment = Alignment.Center,
            ) {
                VectorPlusMorphIcon(color = glass.textHi, size = 18.dp, rotationDeg = plusRot)
            }

            Column(
                modifier = Modifier
                    .weight(1f)
                    .shadow(6.dp, dockShape, clip = false, ambientColor = Color(0x18000000), spotColor = Color(0x18000000))
                    .clip(dockShape)
                    .background(glass.glassBgStrong)
                    .opticalRim(dockShape),
            ) {
                if (vm.editing.value) {
                    Row(
                        modifier = Modifier.fillMaxWidth().padding(start = 14.dp, end = 8.dp, top = 8.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Text(
                            "正在编辑 — 此条之后的消息已暂存，发送后生效",
                            fontSize = 11.sp,
                            lineHeight = 14.sp,
                            color = glass.accent,
                            modifier = Modifier.weight(1f),
                        )
                        Text(
                            "× 取消",
                            fontSize = 12.sp,
                            color = glass.textHi,
                            modifier = Modifier
                                .clip(RoundedCornerShape(50))
                                .clickable { vm.cancelEdit() }
                                .padding(horizontal = 8.dp, vertical = 4.dp),
                        )
                    }
                }
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .animateContentSize(if (reduced) tween(0) else tween(GlassTokens.MS_STD, easing = GlassTokens.EASE))
                        .padding(start = 6.dp, end = 5.dp, top = 4.dp, bottom = 4.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                ) {
                    TextField(
                        value = vm.input.value,
                        onValueChange = { vm.input.value = it },
                        placeholder = {
                            Text(
                                if (vm.editing.value) "编辑后发送即重新生成…" else "问我任何问题…",
                                color = glass.textLow,
                                fontSize = 14.sp,
                            )
                        },
                        modifier = Modifier.weight(1f),
                        maxLines = 4,
                        textStyle = TextStyle(fontSize = 14.sp, color = glass.textHi),
                        colors = TextFieldDefaults.colors(
                            focusedContainerColor = Color.Transparent,
                            unfocusedContainerColor = Color.Transparent,
                            disabledContainerColor = Color.Transparent,
                            focusedIndicatorColor = Color.Transparent,
                            unfocusedIndicatorColor = Color.Transparent,
                            disabledIndicatorColor = Color.Transparent,
                            cursorColor = glass.accent,
                        ),
                    )
                    PaperPlaneSendButton(
                        loading = vm.loading.value,
                        hasText = vm.input.value.isNotBlank(),
                        queued = vm.queued.value.isNotEmpty(),
                        onClick = {
                            if (vm.loading.value && vm.input.value.isBlank()) {
                                vm.cancelLoading()
                            } else {
                                if (vm.loading.value && vm.input.value.isNotBlank()) {
                                    onQueuedFeedback("已加入队列，完成后自动发送")
                                }
                                vm.send(context)
                            }
                        },
                    )
                }
                FluentAccordion(expanded = showAttach) {
                    Column(
                        modifier = Modifier.fillMaxWidth().padding(start = 6.dp, end = 6.dp, bottom = 6.dp),
                        verticalArrangement = Arrangement.spacedBy(2.dp),
                    ) {
                        AttachRow("相册") { onPickImages() }
                        AttachRow("文件") { onPickFile() }
                    }
                }
            }
        }
    }
}
