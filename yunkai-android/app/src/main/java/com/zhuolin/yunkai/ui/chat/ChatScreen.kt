package com.zhuolin.yunkai.ui.chat

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.zhuolin.yunkai.YunkaiApp
import com.zhuolin.yunkai.model.Conv
import com.zhuolin.yunkai.service.screen.WritePlanExecutor
import com.zhuolin.yunkai.ui.canvas.CanvasHolder
import com.zhuolin.yunkai.ui.components.FluentToastHost
import com.zhuolin.yunkai.ui.components.FluentToastState
import com.zhuolin.yunkai.ui.guide.GuidePage
import com.zhuolin.yunkai.ui.theme.GlassTokens
import com.zhuolin.yunkai.ui.theme.LocalGlassScheme
import com.zhuolin.yunkai.ui.theme.LocalReducedMotion
import kotlinx.coroutines.launch

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ChatScreen(embedded: Boolean = false, onOpenSettings: () -> Unit, onOpenCanvas: () -> Unit = {}) {
    val app = LocalContext.current.applicationContext as YunkaiApp
    val vm: ChatViewModel = app.chatViewModel
    val context = LocalContext.current
    val glass = LocalGlassScheme.current
    val reduced = LocalReducedMotion.current
    val listState = rememberLazyListState()
    val scope = rememberCoroutineScope()
    val toastState = remember { FluentToastState() }

    var renameTarget by remember { mutableStateOf<Conv?>(null) }
    var renameText by remember { mutableStateOf("") }
    var activeActionMsg by remember { mutableStateOf(-1L) }
    var deleteMsgTarget by remember { mutableIntStateOf(-1) }
    var showAttach by remember { mutableStateOf(false) }

    val pickImages = rememberLauncherForActivityResult(ActivityResultContracts.GetMultipleContents()) { uris ->
        uris.take(5).forEachIndexed { i, u -> vm.addPicked(PickedItem(u.toString(), "图片${i + 1}", "image/*", true)) }
    }
    val pickFile = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { u ->
        if (u != null) {
            val name = queryDisplayName(context, u) ?: "附件"
            if (vm.isSupportedFile(name)) {
                vm.addPicked(PickedItem(u.toString(), name, "text/plain", false))
            } else {
                toastState.show("暂不支持该类型（支持 txt / md / csv / docx / xlsx / pdf）")
            }
        }
    }

    BackHandler(enabled = vm.showHistory.value) { vm.showHistory.value = false }
    BackHandler(enabled = showAttach) { showAttach = false }

    LaunchedEffect(Unit) { vm.initIfNeed(-1L) }
    val timelineSnapshot = remember(vm.timeline.size) { vm.timeline.toList() }

    LaunchedEffect(vm.msgs.size, vm.loading.value) {
        val last = listState.layoutInfo.totalItemsCount
        if (last > 0) {
            if (reduced) listState.scrollToItem(last - 1) else listState.animateScrollToItem(last - 1)
        }
    }

    val pinnedToBottom by remember { derivedStateOf { !listState.canScrollForward } }
    LaunchedEffect(listState) {
        snapshotFlow { vm.streamText.value.length to vm.thinking.value.length }
            .collect {
                if (pinnedToBottom && listState.layoutInfo.totalItemsCount > 0) {
                    listState.scrollToItem(listState.layoutInfo.totalItemsCount - 1)
                }
            }
    }

    LaunchedEffect(vm.uiEpoch.value) {
        activeActionMsg = -1L
        deleteMsgTarget = -1
    }

    renameTarget?.let { conv ->
        AlertDialog(
            onDismissRequest = { renameTarget = null },
            title = { Text("重命名会话") },
            text = {
                OutlinedTextField(
                    value = renameText,
                    onValueChange = { renameText = it },
                    singleLine = true,
                    modifier = Modifier.fillMaxWidth(),
                )
            },
            confirmButton = {
                TextButton(onClick = {
                    val t = renameText
                    val c = conv
                    renameTarget = null
                    scope.launch { vm.renameConversation(c.id, t) }
                }) { Text("保存") }
            },
            dismissButton = {
                TextButton(onClick = { renameTarget = null }) { Text("取消") }
            },
        )
    }

    if (deleteMsgTarget >= 0) {
        AlertDialog(
            onDismissRequest = { deleteMsgTarget = -1 },
            title = { Text("删除此消息") },
            text = { Text("此条之后的所有消息也将被删除。") },
            confirmButton = {
                TextButton(onClick = {
                    val idx = deleteMsgTarget
                    deleteMsgTarget = -1
                    activeActionMsg = -1L
                    vm.deleteFrom(idx)
                }) { Text("删除", color = MaterialTheme.colorScheme.error) }
            },
            dismissButton = {
                TextButton(onClick = { deleteMsgTarget = -1 }) { Text("取消") }
            },
        )
    }

    Box(modifier = Modifier.fillMaxSize()) {
        Column(modifier = Modifier.fillMaxSize().imePadding()) {
            ChatTopBar(vm.title.value, embedded)

            Box(modifier = Modifier.weight(1f).fillMaxWidth()) {
                LazyColumn(
                    state = listState,
                    modifier = Modifier.fillMaxSize(),
                    contentPadding = PaddingValues(horizontal = 14.dp, vertical = 12.dp),
                    verticalArrangement = Arrangement.spacedBy(12.dp),
                ) {
                    items(vm.msgs, key = { it.id }) { m ->
                        SelectionContainer {
                            Column {
                                if (m.role != "user" && m.thinking.isNotEmpty()) {
                                    ThinkingRow(m)
                                }
                                val canRetry = m.status == "failed" && m.dbId > 0L &&
                                    !m.content.contains("[附件") && !m.content.contains("[图片×")
                                MessageItem(
                                    m = m,
                                    onOpenCanvas = {
                                        CanvasHolder.html = m.content
                                        onOpenCanvas()
                                    },
                                    actionsActive = activeActionMsg == m.id,
                                    onActivateActions = {
                                        activeActionMsg = if (activeActionMsg == m.id) -1L else m.id
                                    },
                                    onEdit = {
                                        activeActionMsg = -1L
                                        vm.startEdit(vm.msgs.indexOfFirst { it.id == m.id })
                                    },
                                    // Do not clear activeActionMsg immediately so CopyMorphButton completes its morph
                                    onCopy = {
                                        val cm = context.getSystemService(Context.CLIPBOARD_SERVICE) as? ClipboardManager
                                        cm?.setPrimaryClip(ClipData.newPlainText("msg", m.content))
                                        toastState.show("已复制")
                                    },
                                    onCopyDone = {
                                        if (activeActionMsg == m.id) activeActionMsg = -1L
                                    },
                                    onDelete = {
                                        deleteMsgTarget = vm.msgs.indexOfFirst { it.id == m.id }
                                    },
                                    onRetry = if (canRetry) {
                                        { vm.retryFailed(context, m.dbId) }
                                    } else null,
                                )
                            }
                        }
                    }
                    if (vm.canContinue.value && !vm.loading.value) {
                        item(key = "continue") {
                            ContinueChip(onContinue = { vm.resumeTask(context) })
                        }
                    }
                    if (vm.loading.value || vm.failed.value) {
                        item(key = "timeline") {
                            TimelineCard(
                                timeline = timelineSnapshot,
                                thinking = vm.thinking.value,
                                steps = vm.steps.value,
                                failed = vm.failed.value,
                                onCancel = { vm.cancelLoading() },
                            )
                        }
                        if (vm.streamText.value.isNotEmpty()) {
                            item(key = "stream") {
                                if (looksLikeCanvasStream(vm.streamText.value)) {
                                    CanvasGeneratingCard()
                                } else {
                                    val streamMarkdown = remember(vm.streamText.value) {
                                        renderMarkdownSingle(vm.streamText.value)
                                    }
                                    Text(
                                        streamMarkdown,
                                        fontSize = 14.sp,
                                        lineHeight = 23.sp,
                                        color = glass.textHi,
                                        modifier = Modifier.padding(vertical = 4.dp),
                                    )
                                }
                            }
                        }
                    }
                    item(key = "plan") { PlanCardHost(app.writePlanExecutor) }
                }

                val planState = app.writePlanExecutor.state.collectAsState().value
                val hasVisiblePlan = planState != null &&
                    planState !is WritePlanExecutor.PlanState.Done &&
                    planState !is WritePlanExecutor.PlanState.Stopped
                if (vm.msgs.isEmpty() && !vm.loading.value && !hasVisiblePlan) {
                    GuidePage(
                        onAsk = { q ->
                            vm.input.value = q
                            vm.send(context)
                        },
                        convCount = vm.convs.size,
                    )
                }

                val showJumpToBottom by remember {
                    derivedStateOf {
                        val info = listState.layoutInfo
                        val last = info.visibleItemsInfo.lastOrNull() ?: return@derivedStateOf false
                        if (info.totalItemsCount == 0) return@derivedStateOf false
                        val gapPx = last.offset + last.size - info.viewportEndOffset
                        val axisPx = info.viewportEndOffset - info.viewportStartOffset
                        (info.totalItemsCount - 1 - last.index) > 0 || gapPx > axisPx * 0.25f
                    }
                }
                androidx.compose.animation.AnimatedVisibility(
                    visible = showJumpToBottom,
                    modifier = Modifier.align(Alignment.BottomCenter).padding(bottom = 10.dp),
                    enter = fadeIn(tween(if (reduced) 0 else GlassTokens.MS_STD, easing = GlassTokens.EASE)),
                    exit = fadeOut(tween(if (reduced) 0 else GlassTokens.MS_SUBTLE, easing = GlassTokens.EASE)),
                ) {
                    JumpToBottomButton(listState, scope)
                }

                if (showAttach) {
                    Box(
                        Modifier
                            .matchParentSize()
                            .pointerInput(showAttach) { detectTapGestures { showAttach = false } },
                    )
                }
            }

            ChatInputDock(
                vm = vm,
                context = context,
                showAttach = showAttach,
                onToggleAttach = { showAttach = !showAttach },
                onPickImages = { showAttach = false; pickImages.launch("image/*") },
                onPickFile = { showAttach = false; pickFile.launch(arrayOf("*/*")) },
                onQueuedFeedback = { toastState.show(it) },
            )
        }

        FluentToastHost(
            state = toastState,
            modifier = Modifier
                .align(Alignment.TopCenter)
                .then(if (embedded) Modifier else Modifier.statusBarsPadding())
                .padding(top = 56.dp),
        )
    }

    HistoryDrawer(
        visible = vm.showHistory.value,
        convs = vm.convs.toList(),
        activeConvId = vm.convId,
        onClose = { vm.showHistory.value = false },
        onNewConversation = { vm.startNewConversation() },
        onOpenSettings = {
            vm.showHistory.value = false
            onOpenSettings()
        },
        onOpenConversation = { id -> vm.openConversation(id) },
        onRename = { c -> renameText = c.title; renameTarget = c },
        onTogglePin = { c -> scope.launch { vm.togglePinConversation(c.id) } },
        onArchive = { c -> scope.launch { vm.archiveConversation(c.id) } },
    )

    DrawerHandle(vm, embedded, { showAttach = false }, scope)
}
