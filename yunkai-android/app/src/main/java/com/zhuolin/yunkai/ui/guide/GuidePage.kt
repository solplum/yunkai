package com.zhuolin.yunkai.ui.guide

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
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
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.zhuolin.yunkai.ui.components.FluentTeachingPopover
import com.zhuolin.yunkai.ui.components.opticalRim
import com.zhuolin.yunkai.ui.theme.LocalGlassScheme
import com.zhuolin.yunkai.ui.theme.SoraFontFamily
import java.util.Calendar

private val QUESTIONS = listOf(
    "继续昨天的对话",
    "帮我写周报",
    "@eli5 讲讲黑洞是怎么形成的",
)

private fun greeting(): String {
    val h = Calendar.getInstance().get(Calendar.HOUR_OF_DAY)
    return when (h) {
        in 5..10 -> "早上好"
        in 11..17 -> "下午好"
        else -> "晚上好"
    }
}

private fun dateLine(convCount: Int): String {
    val d = Calendar.getInstance()
    val week = arrayOf("日", "一", "二", "三", "四", "五", "六")[d.get(Calendar.DAY_OF_WEEK) - 1]
    return "${d.get(Calendar.MONTH) + 1}月${d.get(Calendar.DAY_OF_MONTH)}日 · 周$week · 已有 $convCount 次对话"
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
fun GuidePage(onAsk: (question: String) -> Unit, convCount: Int = 0) {
    val glass = LocalGlassScheme.current
    var showThemeTip by remember { mutableStateOf(true) }

    Column(
        modifier = Modifier.fillMaxSize().padding(horizontal = 28.dp),
        horizontalAlignment = Alignment.Start,
        verticalArrangement = Arrangement.Center,
    ) {
        Text(
            "${greeting()}，",
            fontFamily = SoraFontFamily,
            fontSize = 30.sp,
            fontWeight = FontWeight.Light,
            letterSpacing = (-0.6).sp,
            color = glass.textHi,
        )
        Text(
            "想聊点什么？",
            fontFamily = SoraFontFamily,
            fontSize = 30.sp,
            fontWeight = FontWeight.Medium,
            letterSpacing = (-0.6).sp,
            color = glass.textMid,
        )
        Text(
            dateLine(convCount) + " · 问我任何问题",
            style = TextStyle(
                fontFamily = SoraFontFamily,
                fontSize = 12.sp,
                fontFeatureSettings = "tnum",
                color = glass.textLow,
            ),
            modifier = Modifier.padding(top = 12.dp),
        )
        Spacer(Modifier.height(26.dp))
        FlowRow(
            horizontalArrangement = Arrangement.spacedBy(8.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            for (q in QUESTIONS) {
                val shape = RoundedCornerShape(18.dp)
                Text(
                    q,
                    fontSize = 13.5.sp,
                    color = glass.textHi,
                    modifier = Modifier
                        .clip(shape)
                        .background(glass.glassBg)
                        .opticalRim(shape)
                        .clickable { onAsk(q) }
                        .padding(horizontal = 14.dp, vertical = 8.dp),
                )
            }
        }
        if (showThemeTip) {
            Spacer(Modifier.height(22.dp))
            FluentTeachingPopover(
                title = "定制专属外观",
                body = "发送「@theme 定制专属主题」，用自然语言生成高级白/黑衍生配色并实时切换。",
                onDismiss = { showThemeTip = false },
                modifier = Modifier.clickable { onAsk("@theme 帮我设计一套低饱和哑光深色主题") },
            )
        }
    }
}
