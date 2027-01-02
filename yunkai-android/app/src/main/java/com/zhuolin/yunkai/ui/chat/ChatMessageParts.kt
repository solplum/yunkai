package com.zhuolin.yunkai.ui.chat

import android.graphics.BitmapFactory
import android.net.Uri
import android.provider.OpenableColumns
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.scaleIn
import androidx.compose.animation.scaleOut
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.zhuolin.yunkai.service.ReplyKind
import com.zhuolin.yunkai.ui.canvas.CanvasCard
import com.zhuolin.yunkai.ui.components.CopyMorphButton
import com.zhuolin.yunkai.ui.components.VectorEditIcon
import com.zhuolin.yunkai.ui.components.VectorTrashIcon
import com.zhuolin.yunkai.ui.components.opticalRim
import com.zhuolin.yunkai.ui.theme.GlassTokens
import com.zhuolin.yunkai.ui.theme.LocalGlassScheme
import com.zhuolin.yunkai.ui.theme.LocalReducedMotion
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

@Composable
internal fun Modifier.glassBorder(shape: Shape): Modifier =
    this.border(GlassTokens.BORDER_W.dp, LocalGlassScheme.current.glassBorder, shape)

@OptIn(ExperimentalFoundationApi::class)
@Composable
internal fun MessageItem(
    m: RenderMsg,
    onOpenCanvas: () -> Unit,
    onEdit: () -> Unit = {},
    onCopy: () -> Unit = {},
    onCopyDone: () -> Unit = {},
    onDelete: () -> Unit = {},
    actionsActive: Boolean = false,
    onActivateActions: () -> Unit = {},
    onRetry: (() -> Unit)? = null,
) {
    val glass = LocalGlassScheme.current
    val reduced = LocalReducedMotion.current
    val maxBubble = (LocalConfiguration.current.screenWidthDp * 0.82f).dp
    Box(modifier = Modifier.fillMaxWidth()) {
        if (m.role == "user") {
            val bubbleShape = RoundedCornerShape(
                topStart = GlassTokens.R_BUBBLE.dp,
                topEnd = GlassTokens.R_BUBBLE.dp,
                bottomEnd = GlassTokens.R_TIGHT.dp,
                bottomStart = GlassTokens.R_BUBBLE.dp,
            )
            Column(modifier = Modifier.fillMaxWidth(), horizontalAlignment = Alignment.End) {
                Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.End) {
                    Text(
                        m.content,
                        fontSize = 14.sp,
                        lineHeight = 23.sp,
                        color = glass.onBubbleUser,
                        modifier = Modifier
                            .widthIn(max = maxBubble)
                            .clip(bubbleShape)
                            .background(Brush.verticalGradient(listOf(glass.bubbleUserTop, glass.bubbleUser)), bubbleShape)
                            .border(GlassTokens.BORDER_W.dp, glass.glassBorderSubtle, bubbleShape)
                            // Keep no onLongClick so long-press propagates directly to SelectionContainer
                            .combinedClickable(onClick = onActivateActions)
                            .padding(horizontal = 16.dp, vertical = 12.dp),
                    )
                }
                androidx.compose.animation.AnimatedVisibility(
                    visible = actionsActive,
                    enter = if (reduced) fadeIn(tween(0)) else fadeIn(tween(GlassTokens.MS_SUBTLE)) + scaleIn(tween(GlassTokens.MS_STD, easing = GlassTokens.EASE), initialScale = 0.92f),
                    exit = if (reduced) fadeOut(tween(0)) else fadeOut(tween(GlassTokens.MS_SUBTLE)) + scaleOut(tween(GlassTokens.MS_SUBTLE), targetScale = 0.94f),
                ) {
                    Row(
                        modifier = Modifier
                            .padding(top = 6.dp)
                            .clip(RoundedCornerShape(999.dp))
                            .background(glass.glassBgStrong)
                            .opticalRim(RoundedCornerShape(999.dp))
                            .padding(horizontal = 6.dp, vertical = 3.dp),
                        horizontalArrangement = Arrangement.spacedBy(4.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Box(
                            modifier = Modifier
                                .clip(CircleShape)
                                .clickable(onClick = onEdit)
                                .semantics { contentDescription = "编辑" }
                                .padding(horizontal = 9.dp, vertical = 6.dp),
                            contentAlignment = Alignment.Center,
                        ) {
                            VectorEditIcon(color = glass.textHi, size = 14.dp)
                        }
                        CopyMorphButton(
                            onCopy = onCopy,
                            showLabel = false,
                            onDone = onCopyDone,
                        )
                        Box(
                            modifier = Modifier
                                .clip(CircleShape)
                                .clickable(onClick = onDelete)
                                .semantics { contentDescription = "删除" }
                                .padding(horizontal = 9.dp, vertical = 6.dp),
                            contentAlignment = Alignment.Center,
                        ) {
                            VectorTrashIcon(color = glass.errorAccent, size = 14.dp)
                        }
                    }
                }
                if (m.status == "failed") {
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        modifier = Modifier.padding(top = 6.dp),
                    ) {
                        Text(
                            m.error.ifEmpty { "出错了" },
                            fontSize = 11.sp,
                            lineHeight = 15.sp,
                            maxLines = 2,
                            color = glass.errorAccent,
                            modifier = Modifier.weight(1f, fill = false),
                        )
                        if (onRetry != null) {
                            Text(
                                "↻ 重试",
                                fontSize = 12.sp,
                                color = glass.textHi,
                                modifier = Modifier
                                    .padding(start = 10.dp)
                                    .clip(RoundedCornerShape(50))
                                    .background(glass.glassBg)
                                    .glassBorder(RoundedCornerShape(50))
                                    .clickable { onRetry() }
                                    .padding(horizontal = 10.dp, vertical = 5.dp),
                            )
                        }
                    }
                }
            }
        } else if (m.kind == ReplyKind.HTML) {
            CanvasCard(html = m.content, onOpen = onOpenCanvas)
        } else {
            Column(modifier = Modifier.padding(vertical = 4.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                val blocks = remember(m.id, m.content) { renderMarkdownBlocks(m.content) }
                for (b in blocks) {
                    if (b.isCode) {
                        CodeBlockCard(code = b.codeText, lang = b.lang)
                    } else {
                        Text(
                            b.an,
                            fontSize = 14.sp,
                            lineHeight = 23.sp,
                            color = glass.textHi,
                        )
                    }
                }
            }
        }
    }
}

@Composable
internal fun AttachRow(label: String, onClick: () -> Unit) {
    val glass = LocalGlassScheme.current
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .height(50.dp)
            .clip(RoundedCornerShape(12.dp))
            .clickable(onClick = onClick)
            .padding(horizontal = 18.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(label, fontSize = 15.sp, color = glass.textHi)
    }
}

internal fun loadThumb(context: android.content.Context, uri: String): androidx.compose.ui.graphics.ImageBitmap? = try {
    val u = Uri.parse(uri)
    val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
    context.contentResolver.openInputStream(u)?.use { BitmapFactory.decodeStream(it, null, bounds) }
    if (bounds.outWidth <= 0) null
    else {
        var sample = 1
        while (bounds.outWidth / (sample * 2) >= 128) sample *= 2
        val bmp = context.contentResolver.openInputStream(u)?.use {
            BitmapFactory.decodeStream(it, null, BitmapFactory.Options().apply { inSampleSize = sample })
        }
        bmp?.asImageBitmap()
    }
} catch (_: Exception) {
    null
}

internal fun queryDisplayName(context: android.content.Context, uri: Uri): String? = runCatching {
    context.contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { c ->
        if (c.moveToFirst()) c.getString(0) else null
    }
}.getOrNull()

internal fun looksLikeCanvasStream(raw: String): Boolean {
    var t = raw.trim()
    if (t.startsWith("```")) t = t.replace(Regex("^```[a-zA-Z]*\\s*"), "")
    val lower = t.lowercase()
    if (lower.startsWith("<!doctype") || lower.startsWith("<html")) return true
    return lower.take(256).contains("<html")
}

@Composable
internal fun PickedChips(vm: ChatViewModel, context: android.content.Context) {
    val glass = LocalGlassScheme.current
    if (vm.picked.value.isEmpty()) return
    Row(
        modifier = Modifier.fillMaxWidth().padding(bottom = 8.dp),
        horizontalArrangement = Arrangement.spacedBy(8.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        for (item in vm.picked.value) {
            if (item.isImage) {
                Box(
                    modifier = Modifier
                        .size(52.dp)
                        .clip(RoundedCornerShape(10.dp))
                        .background(glass.glassBgStrong)
                        .border(GlassTokens.BORDER_W.dp, glass.glassBorder, RoundedCornerShape(10.dp))
                        .clickable { vm.removePicked(item.uri) },
                    contentAlignment = Alignment.Center,
                ) {
                    val bmp by produceState<androidx.compose.ui.graphics.ImageBitmap?>(null, item.uri) {
                        value = withContext(Dispatchers.IO) { loadThumb(context, item.uri) }
                    }
                    val current = bmp
                    if (current != null) {
                        Image(bitmap = current, contentDescription = item.name, modifier = Modifier.fillMaxWidth(), contentScale = ContentScale.Crop)
                    } else {
                        Text("图", fontSize = 12.sp, fontWeight = FontWeight.Bold, color = glass.textHi)
                    }
                    Box(
                        modifier = Modifier.align(Alignment.TopEnd).size(16.dp).clip(RoundedCornerShape(10.dp)).background(Color(0xAA000000)),
                        contentAlignment = Alignment.Center,
                    ) { Text("×", fontSize = 10.sp, color = Color.White) }
                }
            } else {
                Row(
                    modifier = Modifier
                        .height(52.dp)
                        .clip(RoundedCornerShape(10.dp))
                        .background(glass.glassBgStrong)
                        .border(GlassTokens.BORDER_W.dp, glass.glassBorder, RoundedCornerShape(10.dp))
                        .clickable { vm.removePicked(item.uri) }
                        .padding(horizontal = 9.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    Box(
                        modifier = Modifier.size(34.dp).clip(RoundedCornerShape(10.dp)).background(glass.glassRail),
                        contentAlignment = Alignment.Center,
                    ) {
                        Text(item.name.substringAfterLast('.', "件").take(4).uppercase(), fontSize = 10.sp, fontWeight = FontWeight.Bold, color = glass.textHi)
                    }
                    Text(item.name, fontSize = 12.sp, color = glass.textHi, maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.widthIn(max = 110.dp))
                    Text("×", fontSize = 12.sp, color = glass.textLow)
                }
            }
        }
    }
}
