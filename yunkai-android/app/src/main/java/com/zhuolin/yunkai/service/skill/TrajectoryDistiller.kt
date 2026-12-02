package com.zhuolin.yunkai.service.skill

import com.zhuolin.yunkai.model.AppConfig
import com.zhuolin.yunkai.model.ChatMsg
import com.zhuolin.yunkai.service.OpenAiMessage
import com.zhuolin.yunkai.service.llm.ModelAdapters
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.TimeoutCancellationException
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withTimeoutOrNull
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import okhttp3.Call
import okhttp3.Callback
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.Response
import java.io.IOException
import java.util.concurrent.TimeUnit
import kotlin.coroutines.resumeWithException

data class DistilledSkillDraft(
    val name: String,
    val description: String,
    val content: String,
    val targetPkg: String,
)

object TrajectoryDistiller {
    private const val MODEL_TIMEOUT_MS = 30_000L
    private val modelClient by lazy {
        OkHttpClient.Builder()
            .callTimeout(MODEL_TIMEOUT_MS, TimeUnit.MILLISECONDS)
            .followRedirects(false)
            .followSslRedirects(false)
            .build()
    }

    private val pitfallOutcomes = setOf(
        ScreenStepOutcome.NO_EFFECT, ScreenStepOutcome.OVERLAY, ScreenStepOutcome.FAILED,
    )

    // Trajectories always use strict redaction, regardless of the caller's memory gear.
    @Suppress("UNUSED_PARAMETER")
    fun buildDeterministicDraft(
        goal: String,
        trace: TrajectorySnapshot,
        userBlacklist: Set<String> = emptySet(),
        privacyGear: String = "strict",
    ): DistilledSkillDraft? {
        if (!trace.canDistill(userBlacklist)) return null

        val verified = trace.steps.filter { it.outcome == ScreenStepOutcome.VERIFIED }
        val target = verified.lastOrNull { it.targetPkg.isNotBlank() && it.hasVerifiedWrite() }
            ?: verified.lastOrNull { it.targetPkg.isNotBlank() }
        fun clean(text: String): String = trace.redactText(singleLine(text))
        val targetPkg = cleanPackage(target?.targetPkg.orEmpty())
        val safeGoal = trace.redactText(singleLine(trace.redactGoal(goal))).ifBlank { "复用已验证的操作" }
        val instructions = verified.flatMap { step ->
            if (step.toolName == OPEN_APP) {
                val pkg = cleanPackage(step.targetPkg)
                if (pkg.isEmpty()) emptyList() else listOf("打开应用 $pkg")
            } else {
                val summary = clean(step.summary)
                val labels = step.actionLabels.map(::clean).filter(String::isNotBlank)
                labels.mapIndexed { index, label ->
                    if (index == 0 && summary.isNotEmpty()) "$label（$summary）" else label
                }
            }
        }
        val pitfalls = trace.steps.filter { it.outcome in pitfallOutcomes }
            .map { clean(it.pitfallNote) }
            .filter(String::isNotBlank)
        val content = buildString {
            appendLine("## 适用应用")
            appendLine(targetPkg.ifEmpty { "未指定" })
            appendLine()
            appendLine("## 任务目标")
            appendLine(safeGoal)
            appendLine()
            appendLine("## 操作骨架")
            instructions.forEachIndexed { index, action -> appendLine("${index + 1}. $action") }
            appendLine()
            appendLine("## 避坑经验")
            if (pitfalls.isEmpty()) appendLine("暂无")
            pitfalls.forEach { appendLine("- $it") }
        }.trimEnd()

        return DistilledSkillDraft(
            normalizeName(safeGoal, trace).ifEmpty { "屏幕操作技能" },
            safeGoal.take(120),
            content,
            targetPkg,
        )
    }

    suspend fun distillWithLightModel(
        cfg: AppConfig,
        goal: String,
        trace: TrajectorySnapshot,
        modelOverride: String = "",
        userBlacklist: Set<String> = emptySet(),
        chat: (suspend (List<ChatMsg>, String) -> OpenAiMessage)? = null,
    ): DistilledSkillDraft? {
        val fallback = buildDeterministicDraft(goal, trace, userBlacklist) ?: return null
        if (chat == null && (cfg.baseUrl.isEmpty() || cfg.apiKey.isEmpty())) return fallback

        val messages = listOf(
            ChatMsg(
                "system",
                """
                将已脱敏的任务目标、操作骨架和避坑经验整理为可复用的屏幕操作技能。
                保留适用应用、任务目标、操作骨架和避坑经验，保持操作顺序，保留输入占位符。
                不补写未经验证的动作，不写入输入值、凭据、证件号码、银行卡号或屏幕坐标。
                只返回 JSON 对象 {"name":"...","description":"...","content":"..."}。
                """.trimIndent(),
            ),
            ChatMsg("user", fallback.content),
        )
        val model = modelOverride.ifEmpty { cfg.model }
        return try {
            val message = withTimeoutOrNull(MODEL_TIMEOUT_MS) {
                if (chat != null) chat(messages, model) else requestDraft(cfg, messages, model)
            } ?: return fallback
            parseDraft(message.content, fallback.targetPkg, trace) ?: fallback
        } catch (e: TimeoutCancellationException) {
            currentCoroutineContext().ensureActive()
            fallback
        } catch (e: CancellationException) {
            throw e
        } catch (_: Exception) {
            fallback
        }
    }

    private fun parseDraft(
        raw: String,
        targetPkg: String,
        trace: TrajectorySnapshot,
    ): DistilledSkillDraft? {
        val jsonText = extractJsonObject(raw) ?: return null
        val obj = Json.parseToJsonElement(jsonText) as? JsonObject ?: return null
        fun readString(key: String): String =
            (obj[key] as? JsonPrimitive)?.takeIf { it.isString }?.content.orEmpty()

        val name = normalizeName(trace.redactText(readString("name")), trace)
        val description = singleLine(trace.redactText(readString("description"))).take(120)
        val content = trace.redactText(readString("content")).trim()
        if (name.isEmpty() || description.isEmpty() || content.isEmpty()) return null
        return DistilledSkillDraft(name, description, content, targetPkg)
    }

    private fun extractJsonObject(raw: String): String? {
        val fenced = Regex("```(?:json)?\\s*([\\s\\S]*?)```", RegexOption.IGNORE_CASE).find(raw)
        if (fenced != null) {
            val inner = fenced.groupValues[1].trim()
            val fs = inner.indexOf('{')
            val fe = inner.lastIndexOf('}')
            if (fs >= 0 && fe > fs) return inner.substring(fs, fe + 1)
        }
        val trimmed = raw.trim()
        val start = trimmed.indexOf('{')
        val end = trimmed.lastIndexOf('}')
        if (start < 0 || end <= start) return null
        return trimmed.substring(start, end + 1)
    }

    private suspend fun requestDraft(
        cfg: AppConfig,
        messages: List<ChatMsg>,
        model: String,
    ): OpenAiMessage = suspendCancellableCoroutine { continuation ->
        val adapter = ModelAdapters.forConfig(cfg)
        val request = adapter.buildChatRequest(cfg, model, messages, tools = null, stream = false)
        val call = modelClient.newCall(request)
        continuation.invokeOnCancellation { call.cancel() }
        call.enqueue(object : Callback {
            override fun onFailure(call: Call, e: IOException) {
                continuation.resumeWithException(e)
            }

            override fun onResponse(call: Call, response: Response) {
                val message = runCatching {
                    response.use {
                        if (!it.isSuccessful) throw IOException("LLM HTTP ${it.code}")
                        adapter.parseChatResponse(it.body?.string().orEmpty())
                    }
                }
                continuation.resumeWith(message)
            }
        })
    }

    private fun singleLine(text: String): String =
        text.lineSequence().joinToString(" ") { it.trim() }.trim()

    private fun cleanPackage(pkg: String): String = singleLine(redactTrajectoryText(pkg))

    private fun normalizeName(text: String, trace: TrajectorySnapshot): String {
        fun isNameChar(char: Char): Boolean = char.isLetterOrDigit() || char == '-' || char == '_'
        return trace.redactText(text.filter(::isNameChar)).filter(::isNameChar).take(32)
    }
}
