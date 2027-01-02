package com.zhuolin.yunkai.service.screen

import android.content.Context
import android.os.Build
import android.view.WindowManager
import com.zhuolin.yunkai.YunkaiApp
import com.zhuolin.yunkai.model.AgentSkill
import com.zhuolin.yunkai.service.tools.AgentTool
import kotlinx.coroutines.delay
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put

internal data class ReplaySkeletonStep(val verb: String, val label: String)

private val SKELETON_LINE_RE = Regex("^\\s*\\d+\\.\\s*\\[([^:\\]]+)(?::([^\\]]*))?]")

internal fun parseReplaySkeletonSteps(markdown: String): List<ReplaySkeletonStep> {
    val sectionIdx = markdown.indexOf("## 操作骨架")
    val body = if (sectionIdx >= 0) markdown.substring(sectionIdx) else markdown
    val out = mutableListOf<ReplaySkeletonStep>()
    for (rawLine in body.lineSequence()) {
        val line = rawLine.trim()
        if (line.startsWith("## ") && !line.startsWith("## 操作骨架")) break
        val m = SKELETON_LINE_RE.find(line) ?: continue
        val verb = m.groupValues[1].trim()
        val label = m.groupValues.getOrNull(2)?.trim().orEmpty()
        out.add(ReplaySkeletonStep(verb, label))
    }
    return out
}

internal fun matchNodeForReplayLabel(nodes: List<ScreenNode>, label: String): ScreenNode? {
    val needle = label.trim()
    if (needle.isEmpty()) return null
    val exact = nodes.firstOrNull { it.clickable && it.text.trim().equals(needle, ignoreCase = true) }
        ?: nodes.firstOrNull { it.text.trim().equals(needle, ignoreCase = true) }
    if (exact != null) return exact
    return nodes.firstOrNull { it.clickable && it.text.contains(needle, ignoreCase = true) }
        ?: nodes.firstOrNull { it.text.contains(needle, ignoreCase = true) }
}

internal fun currentScreenBounds(app: YunkaiApp): Pair<Int, Int> {
    val wm = app.getSystemService(Context.WINDOW_SERVICE) as? WindowManager
    if (wm != null && Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
        val b = wm.currentWindowMetrics.bounds
        if (b.width() > 0 && b.height() > 0) return b.width() to b.height()
    }
    val dm = app.resources.displayMetrics
    return dm.widthPixels to dm.heightPixels
}

internal val COMMON_ANDROID_PACKAGES = listOf(
    "QQ音乐" to "com.tencent.qqmusic",
    "网易云音乐" to "com.netease.cloudmusic",
    "酷狗音乐" to "com.kugou.android",
    "酷我音乐" to "cn.kuwo.player",
    "汽水音乐" to "com.luna.music",
    "小米音乐" to "com.miui.player",
    "Apple Music" to "com.apple.android.music",
    "微信" to "com.tencent.mm",
    "QQ" to "com.tencent.mobileqq",
    "抖音" to "com.ss.android.ugc.aweme",
    "哔哩哔哩" to "tv.danmaku.bili",
    "小红书" to "com.xingin.xhs",
    "快手" to "com.smile.gifmaker",
    "微博" to "com.sina.weibo",
    "设置" to "com.android.settings",
    "浏览器" to "com.android.browser",
    "计算器" to "com.miui.calculator",
    "时钟" to "com.android.deskclock",
    "日历" to "com.android.calendar",
    "支付宝" to "com.eg.android.AlipayGphone",
    "淘宝" to "com.taobao.taobao",
    "京东" to "com.jingdong.app.mall",
    "拼多多" to "com.xunmeng.pinduoduo",
)

class ReplaySkillTool(
    private val app: YunkaiApp,
    private val isRoundCancelled: () -> Boolean = { false },
) : AgentTool() {
    override val name = "replay_skill"
    override val description = "优先匹配并快速复放已学习/启用的操作技能（按 skill_name 或 target_pkg 检索，自动打开目标应用并按控件骨架直达执行）；未命中时返回 fallbackToReplan=true。"
    override val parametersJson =
        """{"type":"object","properties":{"skill_name":{"type":"string","description":"可选：指定技能名"},"target_pkg":{"type":"string","description":"可选：目标应用包名"}}}"""

    override suspend fun execute(argsJson: String): String {
        if (isRoundCancelled()) {
            return """{"ok":false,"fallbackToReplan":true,"reason":"cancelled"}"""
        }
        val obj = runCatching { Json.parseToJsonElement(argsJson) as? JsonObject }.getOrNull()
        val skillName = ((obj?.get("skill_name") as? JsonPrimitive)?.content ?: "").trim()
        val targetPkg = ((obj?.get("target_pkg") as? JsonPrimitive)?.content ?: "").trim()
        val active = app.skillRepo.listActive()
        val matched = active.firstOrNull { s ->
            val nameOk = skillName.isEmpty() || s.name.equals(skillName, ignoreCase = true) || s.name.contains(skillName, ignoreCase = true)
            val pkgOk = targetPkg.isEmpty() || s.targetPkg.equals(targetPkg, ignoreCase = true)
            val hasTrajectory = s.source == AgentSkill.SOURCE_TRAJECTORY || s.targetPkg.isNotBlank()
            nameOk && pkgOk && hasTrajectory
        } ?: return """{"ok":false,"fallbackToReplan":true,"reason":"no_matching_active_trajectory_skill"}"""

        val pkg = matched.targetPkg.ifBlank { targetPkg }
        if (pkg.isBlank()) {
            return buildJsonObject {
                put("ok", false)
                put("fallbackToReplan", true)
                put("skill", matched.name)
                put("reason", "missing_target_pkg")
            }.toString()
        }
        val openRes = OpenAppTool(app).execute(buildJsonObject { put("pkg", pkg) }.toString())
        if (openRes.contains("\"error\"")) {
            return buildJsonObject {
                put("ok", false)
                put("fallbackToReplan", true)
                put("skill", matched.name)
                put("target_pkg", pkg)
                put("reason", "open_app_failed")
            }.toString()
        }
        val skeletonSteps = parseReplaySkeletonSteps(matched.content).filter { it.verb != "打开应用" }
        val svc = ScreenSenseService.instance
        var replayed = 0
        var fallbackReason = ""
        if (svc != null && skeletonSteps.isNotEmpty()) {
            delay(500)
            for (step in skeletonSteps.take(8)) {
                if (isRoundCancelled()) {
                    fallbackReason = "cancelled"
                    break
                }
                when (step.verb) {
                    "等待" -> {
                        delay(800)
                        replayed++
                    }
                    "返回" -> {
                        if (!svc.pressBack()) {
                            fallbackReason = "back_failed"
                            break
                        }
                        replayed++
                        delay(350)
                    }
                    "键盘提交" -> {
                        if (svc.performImeAction("search") != ActionOutcome.COMPLETED) {
                            fallbackReason = "ime_action_failed"
                            break
                        }
                        replayed++
                        delay(350)
                    }
                    "点击", "长按" -> {
                        val fg = svc.readForeground()
                        val node = fg?.second?.let { matchNodeForReplayLabel(it, step.label) }
                        if (node == null) {
                            fallbackReason = "node_not_found:${step.label}"
                            break
                        }
                        ClickIndicator.show(svc, node.cx, node.cy)
                        val out = if (step.verb == "长按") {
                            svc.performLongPress(node.cx.toFloat(), node.cy.toFloat(), 800L)
                        } else {
                            svc.performTap(node.cx.toFloat(), node.cy.toFloat())
                        }
                        if (out != ActionOutcome.COMPLETED) {
                            fallbackReason = "gesture_failed:${step.label}"
                            break
                        }
                        replayed++
                        delay(450)
                    }
                    else -> {
                        fallbackReason = "dynamic_step_requires_replan:${step.verb}"
                        break
                    }
                }
            }
        } else if (skeletonSteps.isEmpty()) {
            fallbackReason = "no_structured_skeleton_steps"
        } else {
            fallbackReason = "accessibility_unavailable"
        }
        val screen = ReadScreenTool(app).execute("{}")
        val completedAll = skeletonSteps.isNotEmpty() && replayed == skeletonSteps.size && fallbackReason.isEmpty()
        return buildJsonObject {
            put("ok", completedAll)
            put("fallbackToReplan", !completedAll)
            put("skillUsed", matched.name)
            put("target_pkg", pkg)
            put("replayedSteps", replayed)
            put("totalSkeletonSteps", skeletonSteps.size)
            if (fallbackReason.isNotEmpty()) put("reason", fallbackReason)
            put("guide", matched.content.take(2000))
            put("latest_screen", screen.take(2000))
        }.toString()
    }
}
