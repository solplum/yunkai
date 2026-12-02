package com.zhuolin.yunkai.service.skill

import com.zhuolin.yunkai.memory.PrivacyGate
import com.zhuolin.yunkai.service.screen.ScreenBlacklist
import com.zhuolin.yunkai.service.screen.WriteAction
import java.nio.ByteBuffer
import java.security.MessageDigest
import java.security.SecureRandom

enum class ScreenStepOutcome { VERIFIED, NO_EFFECT, OVERLAY, SECURE_BLOCKED, FAILED }

data class RecordedScreenStep(
    val toolName: String,
    val targetPkg: String,
    val summary: String,
    val actionLabels: List<String>,
    val outcome: ScreenStepOutcome,
    val pitfallNote: String = "",
    val extraPkgs: List<String> = emptyList(),
)

data class TrajectorySnapshot(val steps: List<RecordedScreenStep>)

class TrajectoryRecorder {
    private val lock = Any()
    private val steps = mutableListOf<RecordedScreenStep>()
    private var inputMask = InputMask()

    fun recordOpenApp(pkg: String) {
        synchronized(lock) {
            steps += RecordedScreenStep(
                OPEN_APP, pkg, "", listOf(OPEN_APP_LABEL), ScreenStepOutcome.VERIFIED,
            )
        }
    }

    fun recordPlanResult(
        targetPkg: String,
        summary: String,
        actions: List<WriteAction>,
        labels: List<String>,
        outcome: ScreenStepOutcome,
        pitfallNote: String = "",
    ) = synchronized(lock) {
        inputMask = inputMask.including(actions.filterIsInstance<WriteAction.Input>())
        val actionLabels = actions.mapIndexedNotNull { index, action ->
            val verb = when (action) {
                is WriteAction.Input -> return@mapIndexedNotNull INPUT_LABEL
                is WriteAction.OpenApp -> return@mapIndexedNotNull OPEN_APP_LABEL
                WriteAction.Finished -> return@mapIndexedNotNull null
                is WriteAction.Tap -> "点击"
                is WriteAction.Swipe -> "滑动"
                WriteAction.Back -> "返回"
                WriteAction.Home -> "回到桌面"
            }
            val label = inputMask.redact(labels.getOrNull(index).orEmpty()).trim()
            if (label.isEmpty()) "[$verb]" else "[$verb:$label]"
        }
        val nestedPkgs = actions.filterIsInstance<WriteAction.OpenApp>()
            .map { it.pkg.trim() }
            .filter { it.isNotEmpty() }
            .distinct()
        steps += RecordedScreenStep(
            "propose_plan", targetPkg, inputMask.redact(summary), actionLabels, outcome,
            inputMask.redact(pitfallNote), nestedPkgs,
        )
    }

    fun snapshot(): TrajectorySnapshot {
        val (recorded, mask) = synchronized(lock) { steps.toList() to inputMask }
        val redacted = recorded.map { step ->
            step.copy(
                summary = mask.redact(step.summary),
                actionLabels = step.actionLabels.map { label ->
                    if (label == INPUT_LABEL || label == OPEN_APP_LABEL) label else mask.redact(label)
                },
                pitfallNote = mask.redact(step.pitfallNote),
            )
        }
        return TrajectorySnapshot(RedactedSteps(redacted, mask))
    }

    fun isDistillable(userBlacklist: Set<String> = emptySet()): Boolean =
        snapshot().canDistill(userBlacklist)
}

internal const val OPEN_APP = "open_app"
internal const val OPEN_APP_LABEL = "[打开应用]"
private const val INPUT_PLACEHOLDER = "<用户输入>"
private const val INPUT_LABEL = "[输入:$INPUT_PLACEHOLDER]"

private class RedactedSteps(
    private val values: List<RecordedScreenStep>,
    val inputMask: InputMask,
) : AbstractList<RecordedScreenStep>() {
    override val size: Int get() = values.size
    override fun get(index: Int): RecordedScreenStep = values[index]
}

internal fun TrajectorySnapshot.redactText(text: String): String =
    (steps as? RedactedSteps)?.inputMask?.redact(text) ?: redactTrajectoryText(text)

internal fun TrajectorySnapshot.redactGoal(goal: String): String {
    // A manually assembled input trajectory does not carry input fingerprints.
    if (steps !is RedactedSteps && steps.any { step ->
            step.actionLabels.any { writtenInput.containsMatchIn(it) }
        }
    ) return ""
    return redactText(goal)
}

// Salted fingerprints recognize exact input echoed in later plans, goals or model responses.
// A snapshot keeps its own fingerprints without retaining the input strings.
private class InputMask(
    private val salt: ByteArray = ByteArray(16).also(SecureRandom()::nextBytes),
    private val fingerprints: Map<Int, Set<ByteBuffer>> = emptyMap(),
) {
    fun including(inputs: List<WriteAction.Input>): InputMask {
        if (inputs.isEmpty()) return this
        val digest = MessageDigest.getInstance("SHA-256")
        val updated = fingerprints.toMutableMap()
        val candidates = inputs.flatMap {
            val collapsed = it.text.replace(Regex("\\s+"), " ").trim()
            listOf(it.text, redactTrajectoryText(it.text), collapsed, redactTrajectoryText(collapsed))
        }.distinct()
        for (text in candidates.filter(String::isNotBlank)) {
            updated[text.length] = updated[text.length].orEmpty() + fingerprint(digest, text)
        }
        return InputMask(salt, updated)
    }

    fun redact(text: String): String {
        val redacted = redactTrajectoryText(text)
        if (fingerprints.isEmpty() || redacted.isEmpty()) return redacted
        val digest = MessageDigest.getInstance("SHA-256")
        return redacted.split(INPUT_LABEL).joinToString(INPUT_LABEL) { segment ->
            segment.split(INPUT_PLACEHOLDER).joinToString(INPUT_PLACEHOLDER) { redactPart(it, digest) }
        }
    }

    private fun redactPart(part: String, digest: MessageDigest): String {
        val masked = BooleanArray(part.length)
        for ((length, matches) in fingerprints) {
            for (start in 0..(part.length - length)) {
                val end = start + length
                if (fingerprint(digest, part.substring(start, end)) in matches) {
                    masked.fill(true, start, end)
                }
            }
        }
        return buildString {
            part.forEachIndexed { index, char ->
                if (!masked[index]) append(char)
                else if (index == 0 || !masked[index - 1]) append(INPUT_PLACEHOLDER)
            }
        }
    }

    private fun fingerprint(digest: MessageDigest, text: String): ByteBuffer {
        digest.update(salt)
        return ByteBuffer.wrap(digest.digest(text.toByteArray(Charsets.UTF_8)))
    }
}

internal fun RecordedScreenStep.hasVerifiedWrite(): Boolean =
    outcome == ScreenStepOutcome.VERIFIED && toolName != OPEN_APP &&
        actionLabels.any { it.isNotBlank() && it != OPEN_APP_LABEL }

internal fun TrajectorySnapshot.canDistill(userBlacklist: Set<String>): Boolean {
    if (steps.any {
            it.outcome == ScreenStepOutcome.SECURE_BLOCKED ||
                ScreenBlacklist.isBlocked(it.targetPkg, userBlacklist) ||
                it.extraPkgs.any { nested -> ScreenBlacklist.isBlocked(nested, userBlacklist) }
        }
    ) return false

    val effectiveActionCount = steps.filter { it.outcome == ScreenStepOutcome.VERIFIED }.sumOf {
        if (it.toolName == OPEN_APP) {
            if (it.targetPkg.isBlank()) 0 else 1
        } else {
            it.actionLabels.count(String::isNotBlank)
        }
    }
    return effectiveActionCount >= 2 && steps.any(RecordedScreenStep::hasVerifiedWrite)
}

private val quotedCredential = Regex(
    """(?i)(?:密码|口令|passwd|password|pwd|api[\s_-]?key|secret|密钥)[^\r\n]{0,20}?[:：=为是][ \t]*""" +
        """(?:"(?:\\.|[^"\\\r\n])*"|'(?:\\.|[^'\\\r\n])*'|“[^”\r\n]*”|‘[^’\r\n]*’|「[^」\r\n]*」)""",
)
private val standaloneCredential = Regex(
    """(?i)(?:\b(?:sk|rk|pk)-(?:[a-z0-9_-]+)|\bbearer[ \t]+[a-z0-9._~+/=-]+)""",
)
private val writtenInput = Regex("""\[输入[:：][^\]\r\n]*\]""")
private val coordinatePair = Regex(
    """(?<![\d.])[+-]?\d+(?:\.\d+)?[ \t]*[,，][ \t]*[+-]?\d+(?:\.\d+)?(?![\d.])""",
)
private const val COORDINATE_NUMBER = """[+-]?\d+(?:\.\d+)?"""
private const val BOUNDS_GROUP =
    """\[[ \t]*$COORDINATE_NUMBER(?:(?:[ \t]*[,，][ \t]*|[ \t]+)$COORDINATE_NUMBER)+[ \t]*\]"""
private val coordinateBounds = Regex(
    """(?i)(?<![a-z0-9_])bounds["']?[ \t]*[:：=]?[ \t]*(?:$BOUNDS_GROUP[ \t]*)+""",
)
private val coordinateField = Regex(
    """(?i)(?<![a-z0-9_])(?:[xy][12]?["']?(?:[ \t]*[:：=]|[ \t]+)|""" +
        """(?:[xy横纵]?坐标|bounds)["']?[ \t]*[:：=为是]?)[ \t]*[\[(（]?[ \t]*$COORDINATE_NUMBER""" +
        """(?:(?:[ \t]*(?:\.\.|[,，、~～–—-])[ \t]*|[ \t]+)$COORDINATE_NUMBER)*""",
)
private val formattedCard = Regex(
    """(?<![0-9A-Za-z_])\d{4}(?:[ -]\d{4}){2}[ -]\d{4,7}(?![0-9A-Za-z_])""",
)

internal fun redactTrajectoryText(text: String): String {
    val withoutQuotedCredentials = quotedCredential.replace(text, "[redacted-secret]")
    val gated = PrivacyGate.redact(withoutQuotedCredentials, PrivacyGate.Gear.STRICT)
    val withoutCredentials = standaloneCredential.replace(gated, "[redacted-secret]")
    val withoutInputs = writtenInput.replace(withoutCredentials, INPUT_LABEL)
    val withoutCards = formattedCard.replace(withoutInputs) { match ->
        val digits = match.value.filter(Char::isDigit)
        PrivacyGate.redact(digits, PrivacyGate.Gear.STRICT)
            .takeIf { it != digits } ?: match.value
    }
    val withoutBounds = coordinateBounds.replace(withoutCards, "[坐标]")
    return coordinatePair.replace(coordinateField.replace(withoutBounds, "[坐标]"), "[坐标]")
}
