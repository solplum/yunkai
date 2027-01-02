package com.zhuolin.yunkai.ui.theme

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color

// Architectural matte canvas layer with optional custom-theme backgroundLayer (solid / subtle_gradient / ambient_glow)
@Composable
fun WallpaperLayer(modifier: Modifier = Modifier) {
    val glass = LocalGlassScheme.current
    val opacity = glass.bgLayerOpacity
    Box(
        modifier = modifier
            .fillMaxSize()
            .background(glass.paperBase)
            .drawBehind {
                when (glass.bgLayerKind) {
                    BG_LAYER_SUBTLE_GRADIENT -> {
                        val a = opacity.coerceIn(0f, MAX_GRADIENT_OPACITY)
                        if (a > 0f) {
                            drawRect(
                                brush = Brush.verticalGradient(
                                    colors = listOf(glass.bgLayerSecondary.copy(alpha = a), Color.Transparent),
                                    startY = 0f,
                                    endY = size.height * 0.72f,
                                ),
                            )
                        }
                    }
                    BG_LAYER_AMBIENT_GLOW -> {
                        val a = opacity.coerceIn(0f, MAX_GLOW_OPACITY)
                        if (a > 0f) {
                            val r = size.width * 0.85f
                            val center = Offset(size.width * 0.5f, size.height * 0.08f)
                            drawCircle(
                                brush = Brush.radialGradient(
                                    colors = listOf(glass.bgLayerSecondary.copy(alpha = a), Color.Transparent),
                                    center = center,
                                    radius = r,
                                ),
                                radius = r,
                                center = center,
                            )
                        }
                    }
                }
            },
    )
}
