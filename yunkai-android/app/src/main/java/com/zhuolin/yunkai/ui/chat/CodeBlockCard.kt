package com.zhuolin.yunkai.ui.chat

import androidx.compose.foundation.background
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalClipboardManager
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.zhuolin.yunkai.ui.components.CopyMorphButton
import com.zhuolin.yunkai.ui.components.opticalRim
import com.zhuolin.yunkai.ui.theme.LocalGlassScheme

@Composable
fun CodeBlockCard(code: String, lang: String = "") {
    val glass = LocalGlassScheme.current
    val clipboard = LocalClipboardManager.current
    val label = lang.trim().uppercase().ifEmpty { "CODE" }
    val shape = RoundedCornerShape(12.dp)
    Column(
        modifier = Modifier
            .fillMaxWidth()
            .padding(vertical = 4.dp)
            .clip(shape)
            .background(glass.codeBg)
            .opticalRim(
                shape = shape,
                topColor = Color(0x24FFFFFF),
                bottomColor = Color(0x0DFFFFFF),
            )
            .padding(horizontal = 12.dp, vertical = 9.dp),
    ) {
        Row(
            modifier = Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Text(
                label,
                fontSize = 10.5.sp,
                fontWeight = FontWeight.Medium,
                fontFamily = FontFamily.Monospace,
                letterSpacing = 0.6.sp,
                color = Color(0xFFA1A1AA),
                modifier = Modifier.weight(1f),
            )
            CopyMorphButton(
                darkSurface = true,
                onCopy = { clipboard.setText(AnnotatedString(code)) },
            )
        }
        Text(
            code,
            fontSize = 12.sp,
            lineHeight = 18.sp,
            fontFamily = FontFamily.Monospace,
            color = glass.codeText,
            modifier = Modifier
                .padding(top = 7.dp)
                .fillMaxWidth()
                .horizontalScroll(rememberScrollState()),
        )
    }
}
