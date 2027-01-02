package com.zhuolin.yunkai.store

import com.zhuolin.yunkai.model.AgentSkill

// 技能库的只读接口面：AgentLoop 引擎与 BuiltinTools 只依赖它，不 import Room——
// 单测可注入 FakeSkillRepo（计划 Interfaces 注：SkillRepo 若对 Room DAO 强耦合则抽接口，以可测为准）
interface SkillSource {
    suspend fun list(): List<AgentSkill>
    suspend fun listActive(): List<AgentSkill> = list().filter { it.isActive }
    suspend fun getByName(name: String): AgentSkill?
}

// 技能仓库：skills 表增删查 + 首启播种内置 eli5 配方
class SkillRepo(private val dao: SkillDao) : SkillSource {
    // SELECT * FROM skills ORDER BY id ASC
    override suspend fun list(): List<AgentSkill> = dao.list().map { it.toSkill() }

    override suspend fun listActive(): List<AgentSkill> = list().filter { it.isActive }

    suspend fun listPending(): List<AgentSkill> = list().filter { it.status == AgentSkill.STATUS_PENDING }

    // SELECT * FROM skills WHERE name=?；无则 null
    override suspend fun getByName(name: String): AgentSkill? = dao.getByName(name)?.toSkill()

    // INSERT skills(name, description, content, builtin)；name UNIQUE 冲突收敛为 -1，
    // 下游 UI 依赖该契约判断重名（与鸿蒙版 insert 契约一致）
    suspend fun insert(
        name: String,
        description: String,
        content: String,
        builtin: Boolean,
        status: String = AgentSkill.STATUS_ACTIVE,
        source: String = if (builtin) AgentSkill.SOURCE_BUILTIN else AgentSkill.SOURCE_MANUAL,
        targetPkg: String = "",
    ): Long =
        try {
            dao.insert(
                SkillEntity(
                    name = name,
                    description = description,
                    content = content,
                    builtin = if (builtin) 1 else 0,
                    status = status,
                    source = source,
                    target_pkg = targetPkg,
                ),
            )
        } catch (e: Exception) {
            -1L
        }

    // 轨迹蒸馏生成的待审 SOP 草稿（重名自动加后缀防撞库；默认 Pending 不进自动路由）
    suspend fun insertDraft(name: String, description: String, content: String, targetPkg: String): Long {
        val base = name.trim().ifEmpty { "操作技巧" }
        var candidate = base
        for (attempt in 2..20) {
            val id = insert(
                name = candidate,
                description = description,
                content = content,
                builtin = false,
                status = AgentSkill.STATUS_PENDING,
                source = AgentSkill.SOURCE_TRAJECTORY,
                targetPkg = targetPkg,
            )
            if (id >= 0L) return id
            candidate = "$base-$attempt"
        }
        return -1L
    }

    suspend fun approve(id: Long) {
        dao.updateStatus(id, AgentSkill.STATUS_ACTIVE)
    }

    suspend fun reject(id: Long) {
        delete(id)
    }

    // 计划 Interfaces 契约：按实体写入（有 id 走更新，无 id 走插入）
    suspend fun upsert(skill: AgentSkill): Long = dao.upsert(SkillEntity(
        id = skill.id,
        name = skill.name,
        description = skill.description,
        content = skill.content,
        builtin = if (skill.builtin) 1 else 0,
        status = skill.status,
        source = skill.source,
        target_pkg = skill.targetPkg,
    ))

    // DELETE FROM skills WHERE id=?
    suspend fun delete(id: Long) {
        dao.delete(SkillEntity(id = id, name = "", description = null, content = null))
    }

    // 首启播种内置技能（幂等：无同名行则插；若已存在且为内置行且内容/描述变更则原地更新）
    suspend fun ensureBuiltin(expectedName: String, text: String) {
        val skill = com.zhuolin.yunkai.service.SkillImporter.parse(text) ?: return
        val existing = dao.getByName(expectedName)
        if (existing == null) {
            insert(skill.name, skill.description, skill.content, true)
        } else if (existing.builtin == 1 && (existing.description != skill.description || existing.content != skill.content)) {
            dao.upsert(existing.copy(description = skill.description, content = skill.content))
        }
    }

    private fun SkillEntity.toSkill() = AgentSkill(
        id = id,
        name = name,
        description = description ?: "",
        content = content ?: "",
        builtin = builtin == 1,
        status = status,
        source = source,
        targetPkg = target_pkg,
    )
}
