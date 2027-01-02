package com.zhuolin.yunkai.ui.components

import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.FastOutSlowInEasing
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInVertically
import androidx.compose.animation.slideOutVertically
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsPressedAsState
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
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
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.PathMeasure
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.clipPath
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.zhuolin.yunkai.ui.theme.GlassTokens
import com.zhuolin.yunkai.ui.theme.LocalGlassScheme
import com.zhuolin.yunkai.ui.theme.LocalReducedMotion
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.sin

// Dual-edge optical hairline rim: subtle top specular edge fading into quiet bottom bevel
@Composable
fun Modifier.opticalRim(
    shape: Shape,
    borderWidth: Dp = GlassTokens.BORDER_W.dp,
    topColor: Color = LocalGlassScheme.current.glassBorderTop,
    bottomColor: Color = LocalGlassScheme.current.glassBorderSubtle,
): Modifier = this.border(
    width = borderWidth,
    brush = Brush.verticalGradient(listOf(topColor, bottomColor)),
    shape = shape,
)

// 40dp morphing send/stop trigger: immediate dispatch after 50ms wind-up, shockwave ring, breathing stop square
@Composable
fun PaperPlaneSendButton(
    loading: Boolean,
    hasText: Boolean,
    queued: Boolean,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val glass = LocalGlassScheme.current
    val reduced = LocalReducedMotion.current
    val isStop = loading && !hasText
    val scope = rememberCoroutineScope()
    val interaction = remember { MutableInteractionSource() }
    val pressed by interaction.collectIsPressedAsState()
    val pressScale by animateFloatAsState(
        targetValue = if (pressed && !reduced) 0.91f else 1f,
        animationSpec = if (pressed) tween(GlassTokens.MS_PRESS, easing = GlassTokens.EASE_PRESS) else GlassTokens.crystalSpring(),
        label = "sendPress",
    )

    val launchProgress = remember { Animatable(0f) }
    val shockProgress = remember { Animatable(0f) }
    var launching by remember { mutableStateOf(false) }

    val planeAlpha by animateFloatAsState(
        targetValue = if (isStop) 0f else 1f,
        animationSpec = if (reduced) tween(0) else tween(GlassTokens.MS_STD, easing = GlassTokens.EASE),
        label = "planeAlpha",
    )
    val stopScale by animateFloatAsState(
        targetValue = if (isStop) 1f else 0.35f,
        animationSpec = if (reduced) tween(0) else GlassTokens.crystalSpring(),
        label = "stopScale",
    )
    val stopAlpha by animateFloatAsState(
        targetValue = if (isStop) 1f else 0f,
        animationSpec = if (reduced) tween(0) else tween(GlassTokens.MS_STD, easing = GlassTokens.EASE),
        label = "stopAlpha",
    )

    val haloScale = if (isStop && !reduced) {
        rememberInfiniteTransition(label = "stopHalo").animateFloat(
            initialValue = 0.96f,
            targetValue = 1.25f,
            animationSpec = infiniteRepeatable(tween(1150, easing = FastOutSlowInEasing), RepeatMode.Reverse),
            label = "haloS",
        ).value
    } else 1f

    val active = hasText || isStop
    val bgColor = if (active) glass.accent else glass.glassRail
    val iconColor = if (active) glass.onAccent else glass.textMid

    Box(
        modifier = modifier
            .size(40.dp)
            .semantics { contentDescription = if (isStop) "停止" else "发送" },
        contentAlignment = Alignment.Center,
    ) {
        // Hidden 1sp glyph preserves legacy UI-automator text hooks ("↑" / "■") without visual clutter
        Text(
            if (isStop) "■" else "↑",
            fontSize = 1.sp,
            color = iconColor,
            modifier = Modifier.alpha(0.01f),
        )
        if (shockProgress.value > 0f && !reduced) {
            val sp = shockProgress.value
            Box(
                Modifier
                    .size(40.dp)
                    .graphicsLayer {
                        val s = 1f + sp * 0.65f
                        scaleX = s
                        scaleY = s
                        alpha = (1f - sp).coerceIn(0f, 1f) * 0.5f
                    }
                    .border(1.2.dp, glass.accent, CircleShape),
            )
        }
        if (isStop && !reduced) {
            Box(
                Modifier
                    .size(40.dp)
                    .graphicsLayer {
                        scaleX = haloScale
                        scaleY = haloScale
                        alpha = (1.30f - haloScale).coerceIn(0.16f, 0.5f)
                    }
                    .clip(CircleShape)
                    .background(glass.accentSoft),
            )
        }
        Box(
            modifier = Modifier
                .size(40.dp)
                .graphicsLayer {
                    scaleX = pressScale
                    scaleY = pressScale
                }
                .clip(CircleShape)
                .background(bgColor)
                .opticalRim(
                    CircleShape,
                    topColor = if (active) glass.glassBorderTop else glass.glassBorder,
                    bottomColor = glass.glassBorderSubtle,
                )
                .clickable(
                    interactionSource = interaction,
                    indication = null,
                    enabled = active,
                ) {
                    if (isStop || reduced) {
                        onClick()
                    } else if (!launching) {
                        launching = true
                        scope.launch {
                            launchProgress.animateTo(-1f, tween(GlassTokens.MS_PRESS, easing = GlassTokens.EASE_PRESS))
                            // Dispatch immediately after the 50ms wind-up so send latency never waits for flight tail
                            onClick()
                            launch {
                                shockProgress.snapTo(0f)
                                shockProgress.animateTo(1f, tween(320, easing = GlassTokens.EASE))
                                shockProgress.snapTo(0f)
                            }
                            launchProgress.animateTo(1f, tween(GlassTokens.MS_EMPH, easing = GlassTokens.EASE))
                            delay(40)
                            launchProgress.snapTo(0f)
                            launching = false
                        }
                    }
                },
            contentAlignment = Alignment.Center,
        ) {
            val lp = launchProgress.value
            val tx = if (lp < 0f) -3f * (-lp) else 22f * lp
            val ty = if (lp < 0f) 2.5f * (-lp) else -18f * lp
            val rot = if (lp < 0f) 8f * (-lp) else -14f * lp
            val sc = if (lp < 0f) 1f - 0.05f * (-lp) else 1f - 0.5f * lp
            val la = if (lp > 0f) (1f - lp).coerceIn(0f, 1f) else 1f
            Canvas(
                modifier = Modifier
                    .size(20.dp)
                    .graphicsLayer {
                        translationX = tx.dp.toPx()
                        translationY = ty.dp.toPx()
                        rotationZ = rot
                        scaleX = sc
                        scaleY = sc
                        alpha = planeAlpha * la
                    },
            ) {
                val sx = size.width / 20f
                val sy = size.height / 20f
                val p = Path().apply {
                    moveTo(17.5f * sx, 2.5f * sy)
                    lineTo(9f * sx, 11f * sy)
                    moveTo(17.5f * sx, 2.5f * sy)
                    lineTo(12.5f * sx, 17.5f * sy)
                    lineTo(9f * sx, 11f * sy)
                    lineTo(2.5f * sx, 7.5f * sy)
                    close()
                }
                drawPath(
                    p,
                    color = iconColor,
                    style = Stroke(width = 1.75.dp.toPx(), cap = StrokeCap.Round, join = StrokeJoin.Round),
                )
            }
            Box(
                Modifier
                    .size(12.dp)
                    .graphicsLayer {
                        scaleX = stopScale
                        scaleY = stopScale
                        alpha = stopAlpha
                    }
                    .clip(RoundedCornerShape(3.dp))
                    .background(glass.onAccent),
            )
        }
        if (loading && (hasText || queued)) {
            Box(
                Modifier
                    .align(Alignment.TopEnd)
                    .offset(x = (-1).dp, y = 1.dp)
                    .size(9.dp)
                    .clip(CircleShape)
                    .background(glass.warnAccent)
                    .border(1.5.dp, glass.paperBase, CircleShape),
            )
        }
    }
}

// 3 concentric breathing rings for thinking phase (static crisp geometry on reduced motion)
@Composable
fun BreathOrb(size: Dp = 20.dp, modifier: Modifier = Modifier) {
    val glass = LocalGlassScheme.current
    val reduced = LocalReducedMotion.current
    val phase = if (reduced) {
        0f
    } else {
        rememberInfiniteTransition(label = "breathOrb").animateFloat(
            initialValue = 0f,
            targetValue = 1f,
            animationSpec = infiniteRepeatable(tween(1500, easing = FastOutSlowInEasing), RepeatMode.Restart),
            label = "breathP",
        ).value
    }
    fun ringScale(offsetMs: Float): Float {
        if (reduced) return 1f
        val t = ((phase + offsetMs / 1500f) % 1f)
        return 0.62f + 0.38f * (0.5f - 0.5f * cos(t * 2f * PI.toFloat()))
    }
    Box(modifier.size(size), contentAlignment = Alignment.Center) {
        Canvas(Modifier.size(size)) {
            val rMax = this.size.minDimension / 2f
            drawCircle(glass.accentSoft, radius = rMax * ringScale(500f))
            drawCircle(glass.accent.copy(alpha = 0.72f), radius = rMax * 0.72f * ringScale(250f), style = Stroke(1.2.dp.toPx()))
            drawCircle(glass.accent, radius = rMax * 0.36f * ringScale(0f))
        }
    }
}

// Clipped dual-harmonic wave liquid orb reacting to step progress
@Composable
fun TideProgressOrb(progress: Float, size: Dp = 24.dp, modifier: Modifier = Modifier) {
    val glass = LocalGlassScheme.current
    val reduced = LocalReducedMotion.current
    val phase = if (reduced) {
        0f
    } else {
        rememberInfiniteTransition(label = "tideOrb").animateFloat(
            initialValue = 0f,
            targetValue = (2f * PI).toFloat(),
            animationSpec = infiniteRepeatable(tween(1900, easing = LinearEasing), RepeatMode.Restart),
            label = "tidePhase",
        ).value
    }
    val clamped = progress.coerceIn(0.20f, 0.88f)
    Canvas(modifier.size(size)) {
        val w = this.size.width
        val h = this.size.height
        val r = minOf(w, h) / 2f
        val circle = Path().apply { addOval(Rect(1f, 1f, w - 1f, h - 1f)) }
        clipPath(circle) {
            drawRect(glass.accentSoft)
            val baseLevel = h * (1f - clamped)
            val amp = if (reduced) 0.9f else (1.5f + clamped * 1.4f) * density / 2f
            fun wavePath(level: Float, a: Float, freq: Float, shift: Float): Path = Path().apply {
                moveTo(0f, h)
                var x = 0f
                while (x <= w + 2f) {
                    val nx = x / w
                    val tilt = (nx - 0.5f) * (if (reduced) 0f else sin(phase * 0.5f) * 2.5f)
                    lineTo(x, level + sin(nx * 2f * PI.toFloat() * freq + shift) * a + tilt)
                    x += 2f
                }
                lineTo(w, h)
                close()
            }
            drawPath(wavePath(baseLevel + 1.2f, amp * 0.85f, 1.45f, phase * 0.85f + 1.35f), glass.accent.copy(alpha = 0.42f))
            drawPath(wavePath(baseLevel, amp, 1.15f, phase), glass.accent.copy(alpha = 0.92f))
        }
        drawCircle(glass.accent.copy(alpha = 0.8f), radius = r - 0.8.dp.toPx(), style = Stroke(width = 1.dp.toPx()))
    }
}

// Animated vector checkmark stroke-draw (0 -> 1)
@Composable
fun StrokeCheckmark(
    progress: Float,
    color: Color,
    strokeWidth: Dp = 1.7.dp,
    modifier: Modifier = Modifier,
) {
    Canvas(modifier) {
        val w = size.width
        val h = size.height
        val full = Path().apply {
            moveTo(w * 0.16f, h * 0.54f)
            lineTo(w * 0.41f, h * 0.78f)
            lineTo(w * 0.86f, h * 0.24f)
        }
        val pm = PathMeasure()
        pm.setPath(full, false)
        val partial = Path()
        pm.getSegment(0f, pm.length * progress.coerceIn(0f, 1f), partial, true)
        drawPath(partial, color = color, style = Stroke(width = strokeWidth.toPx(), cap = StrokeCap.Round, join = StrokeJoin.Round))
    }
}

// Vector dual-sheet clipboard -> vector checkmark + vertical AnimatedContent roll (1600ms auto-reset)
@Composable
fun CopyMorphButton(
    onCopy: () -> Unit,
    darkSurface: Boolean = false,
    showLabel: Boolean = true,
    onDone: (() -> Unit)? = null,
    modifier: Modifier = Modifier,
) {
    val glass = LocalGlassScheme.current
    val reduced = LocalReducedMotion.current
    var copied by remember { mutableStateOf(false) }
    LaunchedEffect(copied) {
        if (copied) {
            delay(1600)
            copied = false
            onDone?.invoke()
        }
    }
    val checkProgress by animateFloatAsState(
        targetValue = if (copied) 1f else 0f,
        animationSpec = if (reduced) tween(0) else tween(GlassTokens.MS_STD, easing = GlassTokens.EASE),
        label = "copyCheckDraw",
    )
    val idleTint = if (darkSurface) Color(0xFFB4B4BC) else glass.textMid
    val doneTint = if (darkSurface) Color(0xFF34D399) else glass.okAccent
    val pillBg = if (darkSurface) Color(0x1EFFFFFF) else glass.glassRail
    val tint = if (copied) doneTint else idleTint

    Row(
        modifier = modifier
            .clip(RoundedCornerShape(999.dp))
            .background(pillBg)
            .clickable {
                onCopy()
                copied = true
            }
            .padding(horizontal = if (showLabel) 8.dp else 7.dp, vertical = 4.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(4.dp),
    ) {
        Box(modifier = Modifier.size(13.dp), contentAlignment = Alignment.Center) {
            Canvas(
                modifier = Modifier.fillMaxSize().graphicsLayer {
                    val inv = 1f - checkProgress
                    alpha = inv
                    scaleX = 0.6f + 0.4f * inv
                    scaleY = 0.6f + 0.4f * inv
                },
            ) {
                drawRoundRect(
                    color = idleTint,
                    topLeft = Offset(3.5.dp.toPx(), 1.5.dp.toPx()),
                    size = Size(7.5.dp.toPx(), 9.dp.toPx()),
                    cornerRadius = CornerRadius(1.5.dp.toPx()),
                    style = Stroke(1.dp.toPx()),
                )
                drawRoundRect(
                    color = idleTint,
                    topLeft = Offset(1.5.dp.toPx(), 3.5.dp.toPx()),
                    size = Size(7.5.dp.toPx(), 8.dp.toPx()),
                    cornerRadius = CornerRadius(1.5.dp.toPx()),
                    style = Stroke(1.dp.toPx()),
                )
            }
            if (checkProgress > 0.02f) {
                StrokeCheckmark(
                    progress = checkProgress,
                    color = doneTint,
                    strokeWidth = 1.5.dp,
                    modifier = Modifier.fillMaxSize(),
                )
            }
        }
        if (showLabel) {
            AnimatedContent(
                targetState = copied,
                transitionSpec = {
                    if (reduced) fadeIn(tween(0)) togetherWith fadeOut(tween(0))
                    else (slideInVertically { it / 2 } + fadeIn(tween(150))) togetherWith
                        (slideOutVertically { -it / 2 } + fadeOut(tween(120)))
                },
                label = "copyLabel",
            ) { done ->
                Text(
                    if (done) "已复制" else "复制",
                    fontSize = 11.5.sp,
                    fontWeight = if (done) FontWeight.Medium else FontWeight.Normal,
                    color = tint,
                )
            }
        }
    }
}
