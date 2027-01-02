package com.zhuolin.yunkai.ui.skills

import androidx.compose.runtime.mutableStateOf
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import com.zhuolin.yunkai.YunkaiApp
import com.zhuolin.yunkai.model.AgentSkill
import com.zhuolin.yunkai.service.SkillImporter
import kotlinx.coroutines.launch

class SkillManageViewModel(private val app: YunkaiApp) : ViewModel() {
    val skills = mutableStateOf<List<AgentSkill>>(emptyList())
    val pendingSkills = mutableStateOf<List<AgentSkill>>(emptyList())
    val mode = mutableStateOf("none")
    val formName = mutableStateOf("")
    val formDesc = mutableStateOf("")
    val formContent = mutableStateOf("")
    val importText = mutableStateOf("")

    fun refresh() {
        viewModelScope.launch {
            skills.value = app.skillRepo.listActive()
            pendingSkills.value = app.skillRepo.listPending()
        }
    }

    fun approveDraft(id: Long, onMsg: (String) -> Unit) {
        viewModelScope.launch {
            app.skillRepo.approve(id)
            onMsg("已启用 SOP 技能")
            refresh()
        }
    }

    fun rejectDraft(id: Long, onMsg: (String) -> Unit) {
        viewModelScope.launch {
            app.skillRepo.reject(id)
            onMsg("已丢弃草稿")
            refresh()
        }
    }

    fun closeForms() {
        mode.value = "none"
        formName.value = ""
        formDesc.value = ""
        formContent.value = ""
        importText.value = ""
    }

    fun openCreate() {
        formName.value = ""
        formDesc.value = ""
        formContent.value = ""
        mode.value = "create"
    }

    fun openImport() {
        importText.value = ""
        mode.value = "import"
    }

    fun saveNew(onMsg: (String) -> Unit) {
        val name = formName.value.trim()
        if (name.isEmpty()) {
            onMsg("请填写技能名")
            return
        }
        val content = formContent.value.trim()
        if (content.isEmpty()) {
            onMsg("技能内容为空")
            return
        }
        viewModelScope.launch {
            val id = app.skillRepo.insert(name, formDesc.value.trim(), content, false)
            if (id < 0) {
                onMsg("技能名已存在")
                return@launch
            }
            closeForms()
            onMsg("已保存")
            refresh()
        }
    }

    fun doImport(onMsg: (String) -> Unit) {
        val skill = SkillImporter.parse(importText.value)
        if (skill == null) {
            onMsg("无法识别的格式")
            return
        }
        if (skill.content.trim().isEmpty()) {
            onMsg("技能内容为空")
            return
        }
        viewModelScope.launch {
            val id = app.skillRepo.insert(skill.name, skill.description, skill.content, false)
            if (id < 0) {
                onMsg("技能名已存在")
                return@launch
            }
            closeForms()
            onMsg("已导入")
            refresh()
        }
    }

    fun doDelete(id: Long, onMsg: (String) -> Unit) {
        viewModelScope.launch {
            app.skillRepo.delete(id)
            onMsg("已删除")
            refresh()
        }
    }
}
