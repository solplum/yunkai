package com.zhuolin.yunkai.ui.components

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.layout.size
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.zhuolin.yunkai.ui.theme.LocalGlassScheme
import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.sin

@Composable
fun VectorGearIcon(color: Color = LocalGlassScheme.current.textHi, size: Dp = 18.dp, modifier: Modifier = Modifier) {
    Canvas(modifier.size(size)) {
        val c = Offset(this.size.width / 2f, this.size.height / 2f)
        val rOuter = this.size.minDimension * 0.42f
        val rInner = this.size.minDimension * 0.30f
        val sw = 1.45.dp.toPx()
        for (i in 0 until 8) {
            val ang = i * (PI / 4.0)
            drawLine(
                color,
                Offset(c.x + (rInner * cos(ang)).toFloat(), c.y + (rInner * sin(ang)).toFloat()),
                Offset(c.x + (rOuter * cos(ang)).toFloat(), c.y + (rOuter * sin(ang)).toFloat()),
                strokeWidth = 2.dp.toPx(),
                cap = StrokeCap.Round,
            )
        }
        drawCircle(color, radius = rInner, center = c, style = Stroke(sw))
        drawCircle(color, radius = this.size.minDimension * 0.12f, center = c, style = Stroke(sw))
    }
}

@Composable
fun VectorChevronIcon(
    color: Color = LocalGlassScheme.current.textHi,
    size: Dp = 16.dp,
    rotationDeg: Float = 0f,
    modifier: Modifier = Modifier,
) {
    Canvas(modifier.size(size).graphicsLayer { rotationZ = rotationDeg }) {
        val w = this.size.width
        val h = this.size.height
        val p = Path().apply {
            moveTo(w * 0.64f, h * 0.22f)
            lineTo(w * 0.34f, h * 0.50f)
            lineTo(w * 0.64f, h * 0.78f)
        }
        drawPath(p, color, style = Stroke(1.7.dp.toPx(), cap = StrokeCap.Round, join = StrokeJoin.Round))
    }
}

@Composable
fun VectorPlusMorphIcon(
    color: Color = LocalGlassScheme.current.textHi,
    size: Dp = 18.dp,
    rotationDeg: Float = 0f,
    modifier: Modifier = Modifier,
) {
    Canvas(modifier.size(size).graphicsLayer { rotationZ = rotationDeg }) {
        val w = this.size.width
        val h = this.size.height
        val sw = 1.7.dp.toPx()
        drawLine(color, Offset(w * 0.2f, h * 0.5f), Offset(w * 0.8f, h * 0.5f), sw, StrokeCap.Round)
        drawLine(color, Offset(w * 0.5f, h * 0.2f), Offset(w * 0.5f, h * 0.8f), sw, StrokeCap.Round)
    }
}

@Composable
fun VectorEditIcon(color: Color = LocalGlassScheme.current.textHi, size: Dp = 15.dp, modifier: Modifier = Modifier) {
    Canvas(modifier.size(size)) {
        val w = this.size.width
        val h = this.size.height
        val p = Path().apply {
            moveTo(w * 0.2f, h * 0.8f)
            lineTo(w * 0.28f, h * 0.54f)
            lineTo(w * 0.72f, h * 0.14f)
            lineTo(w * 0.86f, h * 0.28f)
            lineTo(w * 0.44f, h * 0.72f)
            close()
        }
        drawPath(p, color, style = Stroke(1.35.dp.toPx(), cap = StrokeCap.Round, join = StrokeJoin.Round))
    }
}

@Composable
fun VectorTrashIcon(color: Color = LocalGlassScheme.current.textHi, size: Dp = 15.dp, modifier: Modifier = Modifier) {
    Canvas(modifier.size(size)) {
        val w = this.size.width
        val h = this.size.height
        val sw = 1.35.dp.toPx()
        drawLine(color, Offset(w * 0.2f, h * 0.28f), Offset(w * 0.8f, h * 0.28f), sw, StrokeCap.Round)
        drawLine(color, Offset(w * 0.38f, h * 0.16f), Offset(w * 0.62f, h * 0.16f), sw, StrokeCap.Round)
        drawRoundRect(
            color,
            topLeft = Offset(w * 0.26f, h * 0.3f),
            size = Size(w * 0.48f, h * 0.54f),
            cornerRadius = CornerRadius(1.5.dp.toPx()),
            style = Stroke(sw),
        )
    }
}

@Composable
fun VectorExpandIcon(color: Color = LocalGlassScheme.current.textHi, size: Dp = 15.dp, modifier: Modifier = Modifier) {
    Canvas(modifier.size(size)) {
        val w = this.size.width
        val h = this.size.height
        val sw = 1.4.dp.toPx()
        drawLine(color, Offset(w * 0.2f, h * 0.8f), Offset(w * 0.8f, h * 0.2f), sw, StrokeCap.Round)
        val top = Path().apply { moveTo(w * 0.56f, h * 0.2f); lineTo(w * 0.8f, h * 0.2f); lineTo(w * 0.8f, h * 0.44f) }
        val bot = Path().apply { moveTo(w * 0.44f, h * 0.8f); lineTo(w * 0.2f, h * 0.8f); lineTo(w * 0.2f, h * 0.56f) }
        drawPath(top, color, style = Stroke(sw, cap = StrokeCap.Round, join = StrokeJoin.Round))
        drawPath(bot, color, style = Stroke(sw, cap = StrokeCap.Round, join = StrokeJoin.Round))
    }
}

@Composable
fun VectorArrowDownIcon(color: Color = LocalGlassScheme.current.textHi, size: Dp = 15.dp, modifier: Modifier = Modifier) {
    Canvas(modifier.size(size)) {
        val w = this.size.width
        val h = this.size.height
        val sw = 1.7.dp.toPx()
        drawLine(color, Offset(w * 0.5f, h * 0.18f), Offset(w * 0.5f, h * 0.78f), sw, StrokeCap.Round)
        val head = Path().apply { moveTo(w * 0.25f, h * 0.55f); lineTo(w * 0.5f, h * 0.8f); lineTo(w * 0.75f, h * 0.55f) }
        drawPath(head, color, style = Stroke(sw, cap = StrokeCap.Round, join = StrokeJoin.Round))
    }
}
