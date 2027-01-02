package com.zhuolin.yunkai.ui.memory

import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalClipboardManager
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.viewmodel.compose.viewModel
import androidx.lifecycle.viewmodel.initializer
import androidx.lifecycle.viewmodel.viewModelFactory
import com.zhuolin.yunkai.YunkaiApp
import com.zhuolin.yunkai.memory.ArchivalRow
import com.zhuolin.yunkai.memory.MemoryStore
import com.zhuolin.yunkai.ui.components.CopyMorphButton
import com.zhuolin.yunkai.ui.components.FluentAccordion
import com.zhuolin.yunkai.ui.components.FluentToastHost
import com.zhuolin.yunkai.ui.components.FluentToastState
import com.zhuolin.yunkai.ui.components.VectorChevronIcon
import com.zhuolin.yunkai.ui.components.opticalRim
import com.zhuolin.yunkai.ui.settings.GlassCard
import com.zhuolin.yunkai.ui.theme.GlassTokens
import com.zhuolin.yunkai.ui.theme.LocalGlassScheme
import com.zhuolin.yunkai.ui.theme.TextFaint
import com.zhuolin.yunkai.ui.theme.TextMuted
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

@OptIn(ExperimentalFoundationApi::class)
@Composable
fun MemoryManageScreen(onBack: () -> Unit = {}) {
    val app = LocalContext.current.applicationContext as YunkaiApp
    val vm: MemoryManageViewModel = viewModel(factory = viewModelFactory { initializer { MemoryManageViewModel(app) } })
    val glass = LocalGlassScheme.current
    val clipboard = LocalClipboardManager.current
    val toastState = remember { FluentToastState() }
    var deleteTarget by remember { mutableStateOf<ArchivalRow?>(null) }
    var clearConfirm by remember { mutableStateOf(false) }
    var resetConfirm by remember { mutableStateOf(false) }

    LaunchedEffect(Unit) { vm.refresh() }

    deleteTarget?.let { row ->
        AlertDialog(
            onDismissRequest = { deleteTarget = null },
            containerColor = glass.glassBgStrong,
            title = { Text("删除归档记忆", color = glass.textHi) },
            text = { Text("确定删除该条归档记忆吗？", color = glass.textMid) },
            confirmButton = {
                TextButton(onClick = {
                    deleteTarget = null
                    vm.deleteOne(row.id) { toastState.show(it) }
                }) { Text("删除", color = glass.errorAccent) }
            },
            dismissButton = { TextButton(onClick = { deleteTarget = null }) { Text("取消", color = glass.textMid) } },
        )
    }
    if (clearConfirm) {
        AlertDialog(
            onDismissRequest = { clearConfirm = false },
            containerColor = glass.glassBgStrong,
            title = { Text("清空归档记忆", color = glass.textHi) },
            text = { Text("确定清空全部 ${vm.archival.value.size} 条归档记忆吗？操作不可撤销。", color = glass.textMid) },
            confirmButton = {
                TextButton(onClick = {
                    clearConfirm = false
                    vm.clearAll { toastState.show(it) }
                }) { Text("清空", color = glass.errorAccent) }
            },
            dismissButton = { TextButton(onClick = { clearConfirm = false }) { Text("取消", color = glass.textMid) } },
        )
    }
    if (resetConfirm) {
        AlertDialog(
            onDismissRequest = { resetConfirm = false },
            containerColor = glass.glassBgStrong,
            title = { Text("重置 persona", color = glass.textHi) },
            text = { Text("将 persona 块恢复为初始人格种子？当前内容会被覆盖。", color = glass.textMid) },
            confirmButton = {
                TextButton(onClick = {
                    resetConfirm = false
                    vm.resetPersonaSeed { toastState.show(it) }
                }) { Text("重置", color = glass.errorAccent) }
            },
            dismissButton = { TextButton(onClick = { resetConfirm = false }) { Text("取消", color = glass.textMid) } },
        )
    }

    val rows = remember(vm.archival.value, vm.query.value) { vm.displayRows() }

    Box(modifier = Modifier.fillMaxSize()) {
        Column(
            modifier = Modifier
                .fillMaxSize()
                .statusBarsPadding()
                .padding(horizontal = 18.dp, vertical = 12.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.padding(vertical = 4.dp)) {
                Box(
                    modifier = Modifier
                        .size(34.dp)
                        .clip(CircleShape)
                        .background(glass.glassBg)
                        .opticalRim(CircleShape)
                        .semantics { contentDescription = "返回" }
                        .clickable(onClick = onBack),
                    contentAlignment = Alignment.Center,
                ) {
                    Text("返回", fontSize = 1.sp, color = glass.textHi, modifier = Modifier.alpha(0.01f))
                    VectorChevronIcon(color = glass.textHi, size = 16.dp)
                }
                Text("记忆", fontSize = 24.sp, fontWeight = FontWeight.Bold, color = glass.textHi, modifier = Modifier.padding(start = 12.dp))
            }

            if (vm.archival.value.size > MemoryStore.ARCHIVAL_WARN_COUNT) {
                val warnShape = RoundedCornerShape(12.dp)
                Box(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clip(warnShape)
                        .background(glass.glassBg)
                        .opticalRim(warnShape)
                        .padding(horizontal = 14.dp, vertical = 10.dp),
                ) {
                    Text("归档记忆已超过 ${MemoryStore.ARCHIVAL_WARN_COUNT} 条，建议适时清理", fontSize = 12.sp, color = glass.warnAccent)
                }
            }

            CoreBlockCard(
                block = MemoryStore.BLOCK_HUMAN,
                title = "human · 用户档案",
                content = vm.human.value,
                editing = vm.editingBlock.value == MemoryStore.BLOCK_HUMAN,
                editError = vm.editError.value.takeIf { vm.editingBlock.value == MemoryStore.BLOCK_HUMAN },
                onEdit = { vm.beginEdit(MemoryStore.BLOCK_HUMAN) },
                onCopy = {
                    clipboard.setText(AnnotatedString(vm.human.value))
                    toastState.show("已复制")
                },
            ) {
                BlockEditor(vm, MemoryStore.BLOCK_HUMAN, { vm.cancelEdit() }, { vm.saveEdit { toastState.show(it) } })
            }

            CoreBlockCard(
                block = MemoryStore.BLOCK_PERSONA,
                title = "persona · 自我定义",
                content = vm.persona.value,
                editing = vm.editingBlock.value == MemoryStore.BLOCK_PERSONA,
                editError = vm.editError.value.takeIf { vm.editingBlock.value == MemoryStore.BLOCK_PERSONA },
                onEdit = { vm.beginEdit(MemoryStore.BLOCK_PERSONA) },
                onReset = { resetConfirm = true },
                onCopy = {
                    clipboard.setText(AnnotatedString(vm.persona.value))
                    toastState.show("已复制")
                },
            ) {
                BlockEditor(vm, MemoryStore.BLOCK_PERSONA, { vm.cancelEdit() }, { vm.saveEdit { toastState.show(it) } })
            }

            Row(verticalAlignment = Alignment.CenterVertically) {
                Text("归档记忆", fontSize = 15.sp, color = TextMuted, modifier = Modifier.weight(1f))
                Text("共 ${vm.archival.value.size} 条", fontSize = 12.sp, color = TextFaint)
            }
            OutlinedTextField(
                value = vm.query.value,
                onValueChange = { vm.query.value = it },
                placeholder = { Text("搜索归档记忆") },
                modifier = Modifier.fillMaxWidth(),
                singleLine = true,
                shape = RoundedCornerShape(12.dp),
            )

            if (rows.isEmpty()) {
                Text(
                    if (vm.query.value.isBlank()) "暂无归档记忆" else "没有匹配「${vm.query.value.trim()}」的归档",
                    fontSize = 15.sp,
                    color = TextMuted,
                    modifier = Modifier.fillMaxWidth().padding(vertical = 32.dp),
                )
            } else {
                LazyColumn(
                    modifier = Modifier.weight(1f),
                    verticalArrangement = Arrangement.spacedBy(10.dp),
                ) {
                    items(rows, key = { it.id }) { row ->
                        ArchivalRowCard(
                            row = row,
                            onCopy = {
                                clipboard.setText(AnnotatedString(row.content))
                                toastState.show("已复制")
                            },
                            onLongClick = { deleteTarget = row },
                        )
                    }
                }
            }

            Button(
                onClick = { clearConfirm = true },
                enabled = vm.archival.value.isNotEmpty(),
                modifier = Modifier.fillMaxWidth().height(46.dp),
                shape = RoundedCornerShape(14.dp),
                colors = ButtonDefaults.buttonColors(
                    containerColor = glass.errorAccent,
                    contentColor = glass.paperBase,
                    disabledContainerColor = glass.glassRail,
                    disabledContentColor = glass.textLow,
                ),
            ) { Text("清空归档", fontSize = 16.sp) }
            Spacer(Modifier.height(8.dp))
        }

        FluentToastHost(
            state = toastState,
            modifier = Modifier.align(Alignment.TopCenter).statusBarsPadding().padding(top = 56.dp),
        )
    }
}

@Composable
private fun CoreBlockCard(
    block: String,
    title: String,
    content: String,
    editing: Boolean,
    editError: String?,
    onEdit: () -> Unit,
    onCopy: () -> Unit,
    onReset: (() -> Unit)? = null,
    editContent: @Composable () -> Unit,
) {
    val glass = LocalGlassScheme.current
    val limit = MemoryStore.coreLimitOf(block) ?: MemoryStore.CORE_HUMAN_LIMIT
    val over = content.length > limit
    GlassCard {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            Text(
                title,
                fontSize = 15.sp,
                fontWeight = FontWeight.Medium,
                color = glass.textHi,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.weight(1f),
            )
            Text("${content.length}/$limit", fontSize = 12.sp, color = if (over) glass.errorAccent else TextFaint)
        }
        if (!editing) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.spacedBy(8.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                CopyMorphButton(onCopy = onCopy, showLabel = false)
                Spacer(Modifier.weight(1f))
                if (onReset != null) {
                    Text(
                        "重置种子",
                        fontSize = 12.sp,
                        color = TextMuted,
                        modifier = Modifier
                            .clip(RoundedCornerShape(6.dp))
                            .clickable(onClick = onReset)
                            .padding(horizontal = 6.dp, vertical = 3.dp),
                    )
                }
                Text(
                    "编辑",
                    fontSize = 12.5.sp,
                    fontWeight = FontWeight.Medium,
                    color = glass.accent,
                    modifier = Modifier
                        .clip(RoundedCornerShape(6.dp))
                        .clickable(onClick = onEdit)
                        .padding(horizontal = 6.dp, vertical = 3.dp),
                )
            }
        }
        FluentAccordion(expanded = editing) {
            Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                editContent()
                if (editError != null) Text(editError, fontSize = 12.sp, color = glass.errorAccent)
            }
        }
        if (!editing) {
            Text(
                content.ifBlank { "（空）" },
                fontSize = 13.sp,
                color = if (content.isBlank()) TextFaint else TextMuted,
                maxLines = 4,
                overflow = TextOverflow.Ellipsis,
            )
        }
    }
}

@Composable
private fun BlockEditor(vm: MemoryManageViewModel, block: String, onCancel: () -> Unit, onSave: () -> Unit) {
    val glass = LocalGlassScheme.current
    val limit = MemoryStore.coreLimitOf(block) ?: return
    val over = vm.editText.value.length > limit
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        OutlinedTextField(
            value = vm.editText.value,
            onValueChange = {
                vm.editText.value = it
                vm.editError.value = null
            },
            modifier = Modifier.fillMaxWidth().height(140.dp),
            shape = RoundedCornerShape(12.dp),
        )
        Text("${vm.editText.value.length}/$limit", fontSize = 12.sp, color = if (over) glass.errorAccent else TextFaint)
        Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            Button(
                onClick = onCancel,
                modifier = Modifier.weight(1f),
                colors = ButtonDefaults.buttonColors(containerColor = glass.glassRail, contentColor = glass.textHi),
            ) { Text("取消") }
            Button(
                onClick = onSave,
                modifier = Modifier.weight(1f),
                colors = ButtonDefaults.buttonColors(containerColor = glass.accent, contentColor = glass.onAccent),
            ) { Text("保存") }
        }
    }
}

@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun ArchivalRowCard(row: ArchivalRow, onCopy: () -> Unit, onLongClick: () -> Unit) {
    val glass = LocalGlassScheme.current
    val shape = RoundedCornerShape(GlassTokens.R_CARD.dp)
    Column(
        modifier = Modifier
            .fillMaxWidth()
            .clip(shape)
            .background(glass.glassBg)
            .opticalRim(shape)
            .combinedClickable(onClick = {}, onLongClick = onLongClick)
            .padding(14.dp),
        verticalArrangement = Arrangement.spacedBy(6.dp),
    ) {
        Text(row.content, fontSize = 14.sp, color = glass.textHi, maxLines = 2, overflow = TextOverflow.Ellipsis)
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            Text(
                typeLabel(row.type),
                fontSize = 11.sp,
                color = glass.accent,
                modifier = Modifier
                    .background(glass.accentSoft, RoundedCornerShape(8.dp))
                    .padding(horizontal = 8.dp, vertical = 2.dp),
            )
            Text(formatDate(row.createdAt), fontSize = 11.sp, color = TextFaint)
            Spacer(Modifier.weight(1f))
            if (row.hitCount > 0) Text("命中 ${row.hitCount}", fontSize = 11.sp, color = TextFaint)
            CopyMorphButton(onCopy = onCopy, showLabel = false)
        }
    }
}

private fun typeLabel(type: String): String = when (type) {
    "fact" -> "事实"
    "episode" -> "情节"
    "preference" -> "偏好"
    "identity" -> "身份"
    else -> type
}

private fun formatDate(epochMs: Long): String =
    SimpleDateFormat("yyyy-MM-dd", Locale.getDefault()).format(Date(epochMs))
