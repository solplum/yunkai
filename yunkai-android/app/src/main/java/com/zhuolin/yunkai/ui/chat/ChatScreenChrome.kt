package com.zhuolin.yunkai.ui.chat

import androidx.compose.animation.core.animateDpAsState
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectHorizontalDragGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.zhuolin.yunkai.ui.components.VectorArrowDownIcon
import com.zhuolin.yunkai.ui.components.opticalRim
import com.zhuolin.yunkai.ui.theme.GlassTokens
import com.zhuolin.yunkai.ui.theme.LocalGlassScheme
import com.zhuolin.yunkai.ui.theme.LocalReducedMotion
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.launch

@Composable
internal fun ChatTopBar(title: String, embedded: Boolean) {
    val glass = LocalGlassScheme.current
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .then(if (embedded) Modifier else Modifier.statusBarsPadding())
            .padding(start = 14.dp, end = 14.dp, top = 12.dp, bottom = 10.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        Spacer(Modifier.size(34.dp))
        Text(
            title,
            fontSize = 15.sp,
            fontWeight = FontWeight.Medium,
            color = glass.textHi,
            textAlign = TextAlign.Center,
            modifier = Modifier.weight(1f),
            maxLines = 1,
        )
        Spacer(Modifier.size(34.dp))
    }
}

@Composable
internal fun JumpToBottomButton(listState: LazyListState, scope: CoroutineScope) {
    val glass = LocalGlassScheme.current
    val reduced = LocalReducedMotion.current
    Box(
        modifier = Modifier
            .size(36.dp)
            .clip(CircleShape)
            .background(glass.glassBgStrong)
            .opticalRim(CircleShape)
            .semantics { contentDescription = "回到底部" }
            .clickable {
                scope.launch {
                    val last = listState.layoutInfo.totalItemsCount
                    if (last > 0) {
                        if (reduced) listState.scrollToItem(last - 1) else listState.animateScrollToItem(last - 1)
                    }
                }
            },
        contentAlignment = Alignment.Center,
    ) {
        VectorArrowDownIcon(color = glass.textHi, size = 16.dp)
    }
}

// 2-bar -> × morphing drawer handle anchored beside the history drawer edge
@Composable
internal fun DrawerHandle(
    vm: ChatViewModel,
    embedded: Boolean,
    onCloseAttach: () -> Unit,
    scope: CoroutineScope,
) {
    val glass = LocalGlassScheme.current
    val reduced = LocalReducedMotion.current
    val drawerW = (LocalConfiguration.current.screenWidthDp * 0.80f).dp
    val handleX by animateDpAsState(
        targetValue = if (vm.showHistory.value) drawerW + 6.dp else 14.dp,
        animationSpec = if (reduced) tween(0) else tween(GlassTokens.MS_EMPH, easing = GlassTokens.EASE),
        label = "handleX",
    )
    val morph by animateFloatAsState(
        targetValue = if (vm.showHistory.value) 1f else 0f,
        animationSpec = if (reduced) tween(0) else GlassTokens.fluidSpring(),
        label = "handleMorph",
    )
    Box(modifier = Modifier.fillMaxSize()) {
        Box(
            modifier = Modifier
                .align(Alignment.TopStart)
                .then(if (embedded) Modifier else Modifier.statusBarsPadding())
                .offset(x = handleX)
                .padding(top = 12.dp)
                .size(34.dp)
                .clip(CircleShape)
                .background(glass.glassBg)
                .opticalRim(CircleShape)
                .semantics { contentDescription = if (vm.showHistory.value) "关闭会话列表" else "打开会话列表" }
                .clickable {
                    if (vm.showHistory.value) {
                        vm.showHistory.value = false
                    } else {
                        onCloseAttach()
                        scope.launch { vm.openHistory() }
                    }
                }
                .pointerInput(Unit) {
                    var dragTotal = 0f
                    detectHorizontalDragGestures(
                        onDragStart = { dragTotal = 0f },
                        onHorizontalDrag = { change, amount ->
                            change.consume()
                            dragTotal += amount
                        },
                        onDragEnd = {
                            if (dragTotal > 40.dp.toPx() && !vm.showHistory.value) {
                                onCloseAttach()
                                scope.launch { vm.openHistory() }
                            }
                        },
                    )
                },
            contentAlignment = Alignment.Center,
        ) {
            Column(
                horizontalAlignment = if (vm.showHistory.value) Alignment.CenterHorizontally else Alignment.End,
                verticalArrangement = Arrangement.spacedBy((3.2f * (1f - morph)).dp),
            ) {
                Box(
                    Modifier
                        .width(13.dp)
                        .height(1.7.dp)
                        .graphicsLayer {
                            rotationZ = 45f * morph
                            translationY = 0.85f * morph * density
                        }
                        .clip(RoundedCornerShape(1.dp))
                        .background(glass.textHi),
                )
                Box(
                    Modifier
                        .width((8f + 5f * morph).dp)
                        .height(1.7.dp)
                        .graphicsLayer {
                            rotationZ = -45f * morph
                            translationY = -0.85f * morph * density
                        }
                        .clip(RoundedCornerShape(1.dp))
                        .background(glass.textHi),
                )
            }
        }
    }
}
