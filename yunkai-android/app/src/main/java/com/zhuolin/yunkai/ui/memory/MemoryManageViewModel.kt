package com.zhuolin.yunkai.ui.memory

import androidx.compose.runtime.mutableStateOf
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import com.zhuolin.yunkai.YunkaiApp
import com.zhuolin.yunkai.memory.ArchivalRow
import com.zhuolin.yunkai.memory.MemoryStore
import com.zhuolin.yunkai.service.AgentLoop
import kotlinx.coroutines.launch

class MemoryManageViewModel(private val app: YunkaiApp) : ViewModel() {
    val human = mutableStateOf("")
    val persona = mutableStateOf("")
    val archival = mutableStateOf<List<ArchivalRow>>(emptyList())
    val query = mutableStateOf("")

    val editingBlock = mutableStateOf("")
    val editText = mutableStateOf("")
    val editError = mutableStateOf<String?>(null)

    fun refresh() {
        viewModelScope.launch {
            human.value = app.memoryStore.getCoreBlock(MemoryStore.BLOCK_HUMAN)?.content ?: ""
            persona.value = app.memoryStore.getCoreBlock(MemoryStore.BLOCK_PERSONA)?.content ?: ""
            archival.value = app.memoryStore.allArchival()
        }
    }

    fun displayRows(): List<ArchivalRow> {
        val sorted = archival.value.sortedByDescending { it.createdAt }
        val q = query.value.trim()
        if (q.isEmpty()) return sorted
        return sorted.filter { it.content.contains(q, ignoreCase = true) }
    }

    fun beginEdit(block: String) {
        editingBlock.value = block
        editText.value = if (block == MemoryStore.BLOCK_HUMAN) human.value else persona.value
        editError.value = null
    }

    fun cancelEdit() {
        editingBlock.value = ""
        editError.value = null
    }

    fun saveEdit(onMsg: (String) -> Unit) {
        val block = editingBlock.value
        val limit = MemoryStore.coreLimitOf(block) ?: return
        val next = editText.value
        if (next.length > limit) {
            editError.value = "超出上限（${next.length}/$limit），请精简后再保存"
            return
        }
        viewModelScope.launch {
            app.memoryStore.putCoreBlock(block, next)
            editingBlock.value = ""
            editError.value = null
            onMsg("已保存")
            refresh()
        }
    }

    fun resetPersonaSeed(onMsg: (String) -> Unit) {
        viewModelScope.launch {
            app.memoryStore.putCoreBlock(MemoryStore.BLOCK_PERSONA, AgentLoop.DEFAULT_PERSONA_SEED)
            onMsg("已重置为初始种子")
            refresh()
        }
    }

    fun deleteOne(id: Long, onMsg: (String) -> Unit) {
        viewModelScope.launch {
            app.memoryStore.deleteArchival(id)
            onMsg("已删除")
            refresh()
        }
    }

    fun clearAll(onMsg: (String) -> Unit) {
        viewModelScope.launch {
            val n = app.memoryStore.clearArchival()
            onMsg("已清空 $n 条归档")
            refresh()
        }
    }
}
