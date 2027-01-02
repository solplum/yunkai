package com.zhuolin.yunkai.ui.skills

import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.border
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
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.MaterialTheme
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
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.viewmodel.compose.viewModel
import androidx.lifecycle.viewmodel.initializer
import androidx.lifecycle.viewmodel.viewModelFactory
import com.zhuolin.yunkai.YunkaiApp
import com.zhuolin.yunkai.model.AgentSkill
import com.zhuolin.yunkai.ui.components.FluentAccordion
import com.zhuolin.yunkai.ui.components.FluentToastHost
import com.zhuolin.yunkai.ui.components.FluentToastState
import com.zhuolin.yunkai.ui.components.StrokeCheckmark
import com.zhuolin.yunkai.ui.components.VectorChevronIcon
import com.zhuolin.yunkai.ui.components.opticalRim
import com.zhuolin.yunkai.ui.settings.GlassCard
import com.zhuolin.yunkai.ui.theme.GlassTokens
import com.zhuolin.yunkai.ui.theme.LocalGlassScheme
import com.zhuolin.yunkai.ui.theme.TextMuted

@OptIn(ExperimentalFoundationApi::class)
@Composable
fun SkillManageScreen(onBack: () -> Unit = {}) {
    val app = LocalContext.current.applicationContext as YunkaiApp
    val vm: SkillManageViewModel = viewModel(factory = viewModelFactory { initializer { SkillManageViewModel(app) } })
    val glass = LocalGlassScheme.current
    val toastState = remember { FluentToastState() }
    var deleteTarget by remember { mutableStateOf<AgentSkill?>(null) }

    LaunchedEffect(Unit) { vm.refresh() }

    deleteTarget?.let { skill ->
        AlertDialog(
            onDismissRequest = { deleteTarget = null },
            containerColor = glass.glassBgStrong,
            title = { Text("删除技能", color = glass.textHi) },
            text = { Text("确定删除「${skill.name}」吗？", color = glass.textMid) },
            confirmButton = {
                TextButton(onClick = {
                    deleteTarget = null
                    vm.doDelete(skill.id) { toastState.show(it) }
                }) { Text("删除", color = glass.errorAccent) }
            },
            dismissButton = {
                TextButton(onClick = { deleteTarget = null }) { Text("取消", color = glass.textMid) }
            },
        )
    }

    Box(modifier = Modifier.fillMaxSize()) {
        Column(
            modifier = Modifier
                .fillMaxSize()
                .statusBarsPadding()
                .verticalScroll(rememberScrollState())
                .padding(horizontal = 18.dp, vertical = 8.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.padding(vertical = 6.dp)) {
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
                Text("技能库", fontSize = 24.sp, fontWeight = FontWeight.Bold, color = glass.textHi, modifier = Modifier.padding(start = 12.dp))
            }

            if (vm.pendingSkills.value.isNotEmpty()) {
                Text("待审核 SOP（轨迹沉淀）", fontSize = 14.sp, fontWeight = FontWeight.SemiBold, color = glass.warnAccent)
                Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    for (draft in vm.pendingSkills.value) {
                        PendingSopCard(
                            draft = draft,
                            onApprove = { vm.approveDraft(draft.id) { toastState.show(it) } },
                            onReject = { vm.rejectDraft(draft.id) { toastState.show(it) } },
                        )
                    }
                }
            }

            if (vm.skills.value.isEmpty() && vm.pendingSkills.value.isEmpty()) {
                Text(
                    "还没有技能，点下方新建或粘贴导入",
                    fontSize = 15.sp,
                    color = TextMuted,
                    modifier = Modifier.fillMaxWidth().padding(vertical = 40.dp),
                )
            } else if (vm.skills.value.isNotEmpty()) {
                if (vm.pendingSkills.value.isNotEmpty()) {
                    Text("已启用技能", fontSize = 14.sp, fontWeight = FontWeight.SemiBold, color = TextMuted)
                }
                Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    for (skill in vm.skills.value) {
                        SkillItemCard(
                            skill = skill,
                            onLongClick = { if (!skill.builtin) deleteTarget = skill },
                        )
                    }
                }
            }

            FluentAccordion(expanded = vm.mode.value == "create") {
                GlassCard {
                    Text("新建技能", fontSize = 15.sp, fontWeight = FontWeight.Medium, color = glass.textHi)
                    FormLabel("技能名")
                    OutlinedTextField(
                        value = vm.formName.value,
                        onValueChange = { vm.formName.value = it },
                        placeholder = { Text("英文或中文名，@名字 引用") },
                        modifier = Modifier.fillMaxWidth(),
                        singleLine = true,
                        shape = RoundedCornerShape(12.dp),
                    )
                    FormLabel("简介")
                    OutlinedTextField(
                        value = vm.formDesc.value,
                        onValueChange = { vm.formDesc.value = it },
                        placeholder = { Text("一句话说明这个技能做什么") },
                        modifier = Modifier.fillMaxWidth(),
                        singleLine = true,
                        shape = RoundedCornerShape(12.dp),
                    )
                    FormLabel("内容")
                    OutlinedTextField(
                        value = vm.formContent.value,
                        onValueChange = { vm.formContent.value = it },
                        placeholder = { Text("技能正文（多行）") },
                        modifier = Modifier.fillMaxWidth().height(110.dp),
                        shape = RoundedCornerShape(12.dp),
                    )
                    Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                        Button(
                            onClick = { vm.closeForms() },
                            modifier = Modifier.weight(1f),
                            colors = ButtonDefaults.buttonColors(containerColor = glass.glassRail, contentColor = glass.textHi),
                        ) { Text("取消") }
                        Button(
                            onClick = { vm.saveNew { toastState.show(it) } },
                            modifier = Modifier.weight(1f),
                            colors = ButtonDefaults.buttonColors(containerColor = glass.accent, contentColor = glass.onAccent),
                        ) { Text("保存") }
                    }
                }
            }

            FluentAccordion(expanded = vm.mode.value == "import") {
                GlassCard {
                    Text("粘贴导入", fontSize = 15.sp, fontWeight = FontWeight.Medium, color = glass.textHi)
                    OutlinedTextField(
                        value = vm.importText.value,
                        onValueChange = { vm.importText.value = it },
                        placeholder = { Text("粘贴 SKILL.md 全文（frontmatter 或 # 标题均可识别）") },
                        modifier = Modifier.fillMaxWidth().height(150.dp),
                        shape = RoundedCornerShape(12.dp),
                    )
                    Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                        Button(
                            onClick = { vm.closeForms() },
                            modifier = Modifier.weight(1f),
                            colors = ButtonDefaults.buttonColors(containerColor = glass.glassRail, contentColor = glass.textHi),
                        ) { Text("取消") }
                        Button(
                            onClick = { vm.doImport { toastState.show(it) } },
                            modifier = Modifier.weight(1f),
                            colors = ButtonDefaults.buttonColors(containerColor = glass.accent, contentColor = glass.onAccent),
                        ) { Text("解析并导入") }
                    }
                }
            }

            Row(modifier = Modifier.fillMaxWidth().padding(top = 4.dp), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                Button(
                    onClick = { if (vm.mode.value == "create") vm.closeForms() else vm.openCreate() },
                    modifier = Modifier.weight(1f).height(46.dp),
                    shape = RoundedCornerShape(14.dp),
                    colors = ButtonDefaults.buttonColors(
                        containerColor = if (vm.mode.value == "create") glass.glassRail else glass.accent,
                        contentColor = if (vm.mode.value == "create") glass.textHi else glass.onAccent,
                    ),
                ) { Text("＋ 新建", fontSize = 15.5.sp) }
                Button(
                    onClick = { if (vm.mode.value == "import") vm.closeForms() else vm.openImport() },
                    modifier = Modifier.weight(1f).height(46.dp),
                    shape = RoundedCornerShape(14.dp),
                    colors = ButtonDefaults.buttonColors(
                        containerColor = if (vm.mode.value == "import") glass.glassRail else glass.accent,
                        contentColor = if (vm.mode.value == "import") glass.textHi else glass.onAccent,
                    ),
                ) { Text("粘贴导入", fontSize = 15.5.sp) }
            }
            Spacer(Modifier.height(24.dp))
        }

        FluentToastHost(
            state = toastState,
            modifier = Modifier.align(Alignment.TopCenter).statusBarsPadding().padding(top = 56.dp),
        )
    }
}

@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun SkillItemCard(skill: AgentSkill, onLongClick: () -> Unit) {
    val glass = LocalGlassScheme.current
    var expanded by remember(skill.id) { mutableStateOf(false) }
    val shape = RoundedCornerShape(GlassTokens.R_CARD.dp)
    Column(
        modifier = Modifier
            .fillMaxWidth()
            .clip(shape)
            .background(glass.glassBg)
            .opticalRim(shape)
            .combinedClickable(
                onClick = { expanded = !expanded },
                onLongClick = onLongClick,
            )
            .padding(14.dp),
        verticalArrangement = Arrangement.spacedBy(5.dp),
    ) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            StrokeCheckmark(progress = 1f, color = glass.okAccent, strokeWidth = 1.6.dp, modifier = Modifier.size(13.dp))
            Text(skill.name, fontSize = 15.5.sp, fontWeight = FontWeight.SemiBold, color = glass.textHi, modifier = Modifier.weight(1f), maxLines = 1, overflow = TextOverflow.Ellipsis)
            val badge = when {
                skill.builtin -> "内置"
                skill.source == AgentSkill.SOURCE_TRAJECTORY -> "SOP"
                else -> ""
            }
            if (badge.isNotEmpty()) {
                Text(
                    badge,
                    fontSize = 11.sp,
                    color = glass.accent,
                    modifier = Modifier
                        .background(glass.accentSoft, RoundedCornerShape(8.dp))
                        .padding(horizontal = 8.dp, vertical = 2.dp),
                )
            }
        }
        Text(skill.description, fontSize = 13.sp, color = glass.textMid, maxLines = if (expanded) Int.MAX_VALUE else 2, overflow = TextOverflow.Ellipsis)
        FluentAccordion(expanded = expanded && skill.content.isNotBlank()) {
            Text(
                skill.content.take(400),
                fontSize = 11.5.sp,
                lineHeight = 17.sp,
                color = glass.textLow,
                modifier = Modifier
                    .padding(top = 6.dp)
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(10.dp))
                    .background(glass.glassRail)
                    .padding(10.dp),
            )
        }
    }
}

@Composable
private fun PendingSopCard(draft: AgentSkill, onApprove: () -> Unit, onReject: () -> Unit) {
    val glass = LocalGlassScheme.current
    var expanded by remember(draft.id) { mutableStateOf(false) }
    val shape = RoundedCornerShape(GlassTokens.R_CARD.dp)
    Column(
        modifier = Modifier
            .fillMaxWidth()
            .clip(shape)
            .background(glass.glassBg)
            .border(GlassTokens.BORDER_W.dp, glass.warnAccent, shape)
            .padding(14.dp),
        verticalArrangement = Arrangement.spacedBy(6.dp),
    ) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(draft.name, fontSize = 15.5.sp, fontWeight = FontWeight.Bold, color = glass.textHi, modifier = Modifier.weight(1f), maxLines = 1, overflow = TextOverflow.Ellipsis)
            Text(
                "待审核",
                fontSize = 11.sp,
                color = glass.warnAccent,
                modifier = Modifier
                    .background(glass.glassRail, RoundedCornerShape(8.dp))
                    .padding(horizontal = 8.dp, vertical = 2.dp),
            )
        }
        if (draft.targetPkg.isNotEmpty()) {
            Text("适用应用：${draft.targetPkg}", fontSize = 12.sp, color = glass.textMid, maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
        if (draft.description.isNotEmpty()) {
            Text(draft.description, fontSize = 13.sp, color = glass.textHi, maxLines = 2, overflow = TextOverflow.Ellipsis)
        }
        FluentAccordion(expanded = expanded) {
            Text(
                draft.content,
                fontSize = 12.sp,
                color = glass.textMid,
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(10.dp))
                    .background(glass.glassRail)
                    .padding(10.dp),
            )
        }
        Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
            TextButton(onClick = { expanded = !expanded }) {
                Text(if (expanded) "收起 SOP" else "展开 SOP", color = glass.textMid)
            }
            Spacer(Modifier.weight(1f))
            TextButton(onClick = onReject) { Text("丢弃", color = glass.errorAccent) }
            Button(
                onClick = onApprove,
                colors = ButtonDefaults.buttonColors(containerColor = glass.accent, contentColor = glass.onAccent),
            ) { Text("通过启用") }
        }
    }
}

@Composable
private fun FormLabel(text: String) {
    Text(text, fontSize = 13.sp, color = MaterialTheme.colorScheme.onSurfaceVariant)
}
