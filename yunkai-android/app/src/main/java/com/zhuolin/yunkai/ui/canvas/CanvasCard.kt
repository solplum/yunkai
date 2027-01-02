package com.zhuolin.yunkai.ui.canvas

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.zhuolin.yunkai.service.HtmlGuard
import com.zhuolin.yunkai.ui.components.VectorExpandIcon
import com.zhuolin.yunkai.ui.components.opticalRim
import com.zhuolin.yunkai.ui.theme.GlassTokens
import com.zhuolin.yunkai.ui.theme.LocalGlassScheme

@Composable
fun CanvasCard(html: String, onOpen: () -> Unit) {
    val glass = LocalGlassScheme.current
    val safe = remember(html) { HtmlGuard.sanitize(html) }
    val shape = RoundedCornerShape(GlassTokens.R_CARD.dp)
    Column(
        modifier = Modifier
            .fillMaxWidth()
            .clip(shape)
            .background(glass.glassBg)
            .opticalRim(shape),
    ) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .clickable(onClick = onOpen)
                .padding(horizontal = 13.dp, vertical = 9.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Text(
                "画布 · 点此全屏查看",
                fontSize = 12.sp,
                color = glass.textMid,
                modifier = Modifier.padding(end = 6.dp).weight(1f),
            )
            VectorExpandIcon(color = glass.accent, size = 15.dp)
        }

        if (safe == null) {
            Column(
                modifier = Modifier.fillMaxWidth().height(420.dp),
                horizontalAlignment = Alignment.CenterHorizontally,
            ) {
                Text("内容无法渲染", fontSize = 14.sp, color = glass.textMid, modifier = Modifier.padding(top = 190.dp))
            }
        } else {
            HtmlCanvas(html = safe, modifier = Modifier.fillMaxWidth().height(420.dp))
        }
    }
}
