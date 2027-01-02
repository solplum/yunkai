package com.zhuolin.yunkai.ui.components

import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.core.animateDpAsState
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.animation.expandVertically
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.shrinkVertically
import androidx.compose.animation.slideInVertically
import androidx.compose.animation.slideOutVertically
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsPressedAsState
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.Stable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.toggleableState
import androidx.compose.ui.state.ToggleableState
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.zhuolin.yunkai.ui.theme.GlassTokens
import com.zhuolin.yunkai.ui.theme.LocalGlassScheme
import com.zhuolin.yunkai.ui.theme.LocalReducedMotion
import kotlinx.coroutines.delay

data class LeafTabOption(val value: String, val label: String)

data class PlanPickerOption(
    val value: String,
    val title: String,
    val subtitle: String,
    val swatchBg: Color,
    val swatchCard: Color,
    val swatchAccent: Color,
    val swatchText: Color,
)

// Radial ink-fill switch with spring thumb & Role.Switch semantics
@Composable
fun InkSwitch(
    checked: Boolean,
    onCheckedChange: (Boolean) -> Unit,
    enabled: Boolean = true,
    modifier: Modifier = Modifier,
) {
    val glass = LocalGlassScheme.current
    val reduced = LocalReducedMotion.current
    val interaction = remember { MutableInteractionSource() }
    val pressed by interaction.collectIsPressedAsState()

    val inkScale by animateFloatAsState(
        targetValue = if (checked) 1.55f else 0.01f,
        animationSpec = if (reduced) tween(0) else tween(GlassTokens.MS_STD, easing = GlassTokens.EASE),
        label = "inkScale",
    )
    val thumbX by animateDpAsState(
        targetValue = if (checked) (if (pressed && enabled) 20.dp else 23.dp) else 3.dp,
        animationSpec = if (reduced) tween(0) else GlassTokens.crystalSpring(),
        label = "inkThumbX",
    )
    val thumbW by animateDpAsState(
        targetValue = if (pressed && enabled && !reduced) 25.dp else 22.dp,
        animationSpec = if (reduced) tween(0) else GlassTokens.crystalSpring(),
        label = "inkThumbW",
    )
    val thumbH by animateDpAsState(
        targetValue = if (pressed && enabled && !reduced) 20.dp else 22.dp,
        animationSpec = if (reduced) tween(0) else GlassTokens.crystalSpring(),
        label = "inkThumbH",
    )

    Box(
        modifier = modifier
            .size(width = 48.dp, height = 28.dp)
            .graphicsLayer { alpha = if (enabled) 1f else 0.45f }
            .clip(RoundedCornerShape(14.dp))
            .background(glass.glassRail)
            .opticalRim(RoundedCornerShape(14.dp), topColor = glass.glassBorder, bottomColor = glass.glassBorderSubtle)
            .semantics {
                role = Role.Switch
                toggleableState = if (checked) ToggleableState.On else ToggleableState.Off
            }
            .clickable(interactionSource = interaction, indication = null, enabled = enabled) { onCheckedChange(!checked) },
        contentAlignment = Alignment.CenterStart,
    ) {
        Box(
            Modifier
                .offset(x = if (checked) 0.dp else (-10).dp)
                .size(48.dp)
                .graphicsLayer {
                    scaleX = inkScale
                    scaleY = inkScale
                    alpha = if (checked) 1f else 0f
                }
                .clip(CircleShape)
                .background(glass.accent),
        )
        Box(
            modifier = Modifier
                .offset(x = thumbX)
                .size(width = thumbW, height = thumbH)
                .shadow(2.dp, CircleShape, ambientColor = Color(0x28000000), spotColor = Color(0x28000000))
                .clip(CircleShape)
                .background(if (checked) glass.onAccent else glass.paperBase)
                .border(0.5.dp, glass.glassBorder, CircleShape),
            contentAlignment = Alignment.Center,
        ) {
            Box(
                Modifier
                    .size(5.dp)
                    .clip(CircleShape)
                    .background((if (checked) glass.accent else glass.textLow).copy(alpha = if (checked) 0.85f else 0.35f)),
            )
        }
    }
}

// Shared spring-sliding leaf segmented control (prevents narrow-screen radio-row clipping)
@Composable
fun LeafTabs(
    options: List<LeafTabOption>,
    selected: String,
    onSelect: (String) -> Unit,
    modifier: Modifier = Modifier,
) {
    val glass = LocalGlassScheme.current
    val reduced = LocalReducedMotion.current
    val activeIdx = options.indexOfFirst { it.value == selected }.coerceAtLeast(0)

    BoxWithConstraints(
        modifier = modifier
            .fillMaxWidth()
            .height(36.dp)
            .clip(RoundedCornerShape(18.dp))
            .background(glass.glassRail)
            .opticalRim(RoundedCornerShape(18.dp), topColor = glass.glassBorder, bottomColor = glass.glassBorderSubtle),
        contentAlignment = Alignment.CenterStart,
    ) {
        val innerW = maxWidth - 6.dp
        val leafW = if (options.isNotEmpty()) innerW / options.size else innerW
        val leafX by animateDpAsState(
            targetValue = 3.dp + leafW * activeIdx,
            animationSpec = if (reduced) tween(0) else GlassTokens.crystalSpring(),
            label = "leafX",
        )
        if (options.isNotEmpty()) {
            Box(
                Modifier
                    .offset(x = leafX)
                    .width(leafW)
                    .height(30.dp)
                    .shadow(2.dp, RoundedCornerShape(15.dp), ambientColor = Color(0x18000000), spotColor = Color(0x18000000))
                    .clip(RoundedCornerShape(15.dp))
                    .background(glass.glassBgStrong)
                    .opticalRim(RoundedCornerShape(15.dp)),
            )
        }
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
            options.forEach { opt ->
                val active = opt.value == selected
                Box(
                    modifier = Modifier
                        .weight(1f)
                        .height(36.dp)
                        .clip(RoundedCornerShape(18.dp))
                        .clickable { onSelect(opt.value) }
                        .padding(horizontal = 4.dp),
                    contentAlignment = Alignment.Center,
                ) {
                    Text(
                        opt.label,
                        fontSize = if (options.size >= 4) 11.5.sp else 12.5.sp,
                        fontWeight = if (active) FontWeight.Medium else FontWeight.Normal,
                        color = if (active) glass.textHi else glass.textMid,
                        textAlign = TextAlign.Center,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
            }
        }
    }
}

// 2-column architectural theme wireframe picker with shared spring-sliding ring (first row) / active border
@Composable
fun PlanPicker(
    options: List<PlanPickerOption>,
    selected: String,
    onSelect: (String) -> Unit,
    modifier: Modifier = Modifier,
) {
    val glass = LocalGlassScheme.current
    val reduced = LocalReducedMotion.current
    val rows = remember(options) { options.chunked(2) }
    Column(modifier = modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(10.dp)) {
        rows.forEach { rowOpts ->
            val activeInRow = rowOpts.indexOfFirst { it.value == selected }
            BoxWithConstraints(modifier = Modifier.fillMaxWidth().height(104.dp)) {
                val gap = 10.dp
                val cardW = (maxWidth - gap) / 2f
                val ringX by animateDpAsState(
                    targetValue = if (activeInRow >= 0) (cardW + gap) * activeInRow else 0.dp,
                    animationSpec = if (reduced) tween(0) else GlassTokens.crystalSpring(),
                    label = "planRingX",
                )
                Row(Modifier.fillMaxWidth().fillMaxHeight(), horizontalArrangement = Arrangement.spacedBy(gap)) {
                    rowOpts.forEach { opt ->
                        val active = opt.value == selected
                        Column(
                            modifier = Modifier
                                .weight(1f)
                                .fillMaxHeight()
                                .clip(RoundedCornerShape(14.dp))
                                .background(if (active) glass.glassBgStrong else glass.glassBg)
                                .opticalRim(RoundedCornerShape(14.dp))
                                .clickable { onSelect(opt.value) }
                                .padding(9.dp),
                            verticalArrangement = Arrangement.spacedBy(7.dp),
                        ) {
                            // Mini architectural wireframe preview (canvas / card / header / accent dot)
                            Box(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .height(44.dp)
                                    .clip(RoundedCornerShape(9.dp))
                                    .background(opt.swatchBg)
                                    .border(0.5.dp, opt.swatchText.copy(alpha = 0.14f), RoundedCornerShape(9.dp))
                                    .padding(6.dp),
                            ) {
                                Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                                    Row(horizontalArrangement = Arrangement.spacedBy(4.dp), verticalAlignment = Alignment.CenterVertically) {
                                        Box(Modifier.size(6.dp).clip(CircleShape).background(opt.swatchAccent))
                                        Box(Modifier.width(26.dp).height(4.dp).clip(RoundedCornerShape(2.dp)).background(opt.swatchText.copy(alpha = 0.5f)))
                                    }
                                    Box(
                                        Modifier
                                            .fillMaxWidth()
                                            .height(20.dp)
                                            .clip(RoundedCornerShape(5.dp))
                                            .background(opt.swatchCard)
                                            .border(0.5.dp, opt.swatchText.copy(alpha = 0.10f), RoundedCornerShape(5.dp))
                                            .padding(horizontal = 5.dp, vertical = 4.dp),
                                    ) {
                                        Box(Modifier.fillMaxWidth(0.65f).height(3.dp).clip(RoundedCornerShape(2.dp)).background(opt.swatchText.copy(alpha = 0.35f)))
                                    }
                                }
                                if (active) {
                                    Box(
                                        modifier = Modifier
                                            .align(Alignment.TopEnd)
                                            .size(14.dp)
                                            .clip(CircleShape)
                                            .background(glass.accent),
                                        contentAlignment = Alignment.Center,
                                    ) {
                                        StrokeCheckmark(progress = 1f, color = glass.onAccent, strokeWidth = 1.5.dp, modifier = Modifier.size(9.dp))
                                    }
                                }
                            }
                            Column(verticalArrangement = Arrangement.spacedBy(1.dp)) {
                                Text(opt.title, fontSize = 13.sp, fontWeight = FontWeight.Medium, color = glass.textHi, maxLines = 1, overflow = TextOverflow.Ellipsis)
                                Text(opt.subtitle, fontSize = 10.5.sp, color = glass.textLow, maxLines = 1, overflow = TextOverflow.Ellipsis)
                            }
                        }
                    }
                    if (rowOpts.size == 1) {
                        Box(Modifier.weight(1f))
                    }
                }
                if (activeInRow >= 0) {
                    Box(
                        Modifier
                            .offset(x = ringX)
                            .width(cardW)
                            .fillMaxHeight()
                            .border(1.5.dp, glass.accent, RoundedCornerShape(14.dp)),
                    )
                }
            }
        }
    }
}

@Composable
fun FluentAccordion(
    expanded: Boolean,
    modifier: Modifier = Modifier,
    content: @Composable () -> Unit,
) {
    val reduced = LocalReducedMotion.current
    AnimatedVisibility(
        visible = expanded,
        modifier = modifier,
        enter = if (reduced) fadeIn(tween(0)) else expandVertically(tween(GlassTokens.MS_STD, easing = GlassTokens.EASE)) + fadeIn(tween(GlassTokens.MS_STD)),
        exit = if (reduced) fadeOut(tween(0)) else shrinkVertically(tween(GlassTokens.MS_STD, easing = GlassTokens.EASE)) + fadeOut(tween(GlassTokens.MS_SUBTLE)),
    ) { content() }
}

@Composable
fun FluentTeachingPopover(
    title: String,
    body: String,
    onDismiss: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val glass = LocalGlassScheme.current
    Row(
        modifier = modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(12.dp))
            .background(glass.glassBg)
            .opticalRim(RoundedCornerShape(12.dp))
            .padding(start = 12.dp, end = 8.dp, top = 10.dp, bottom = 10.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        Box(Modifier.width(2.dp).height(30.dp).clip(RoundedCornerShape(1.dp)).background(glass.accent))
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(title, fontSize = 12.sp, fontWeight = FontWeight.Medium, color = glass.textHi)
            Text(body, fontSize = 11.sp, lineHeight = 16.sp, color = glass.textMid)
        }
        Text(
            "×",
            fontSize = 15.sp,
            color = glass.textLow,
            modifier = Modifier.clip(CircleShape).clickable(onClick = onDismiss).padding(6.dp),
        )
    }
}

@Stable
class FluentToastState {
    var message by mutableStateOf("")
    var visible by mutableStateOf(false)
    var seq by mutableIntStateOf(0)
    fun show(msg: String) {
        message = msg
        seq += 1
        visible = true
    }
}

@Composable
fun FluentToastHost(state: FluentToastState, modifier: Modifier = Modifier) {
    val glass = LocalGlassScheme.current
    val reduced = LocalReducedMotion.current
    LaunchedEffect(state.seq) {
        if (state.seq > 0) {
            delay(1800)
            state.visible = false
        }
    }
    AnimatedVisibility(
        visible = state.visible && state.message.isNotEmpty(),
        modifier = modifier,
        enter = if (reduced) fadeIn(tween(0)) else fadeIn(tween(GlassTokens.MS_STD)) + slideInVertically { -it / 2 },
        exit = if (reduced) fadeOut(tween(0)) else fadeOut(tween(GlassTokens.MS_SUBTLE)) + slideOutVertically { -it / 2 },
    ) {
        Row(
            modifier = Modifier
                .shadow(8.dp, CircleShape, ambientColor = Color(0x22000000), spotColor = Color(0x22000000))
                .clip(CircleShape)
                .background(glass.glassBgStrong)
                .opticalRim(CircleShape)
                .padding(horizontal = 15.dp, vertical = 8.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(7.dp),
        ) {
            Box(Modifier.size(6.dp).clip(CircleShape).background(glass.okAccent))
            Text(state.message, fontSize = 12.5.sp, fontWeight = FontWeight.Medium, color = glass.textHi, maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
    }
}
