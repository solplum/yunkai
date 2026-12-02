package com.zhuolin.yunkai.service.screen.virtual

import java.nio.charset.StandardCharsets
import java.security.MessageDigest
import java.security.SecureRandom

enum class ExecutionTrack(val wire: String) {
    MAIN_A11Y("a11y"),
    BACKGROUND_VIRTUAL("virtual_display");

    companion object {
        fun fromWire(raw: String?): ExecutionTrack =
            values().firstOrNull { it.wire == raw } ?: MAIN_A11Y
    }
}

enum class ShellTransport {
    NONE,
    SHIZUKU,
    ADB_HELPER
}

enum class VirtualLaunchResult {
    OK,
    IN_USE_ON_MAIN,
    NOT_FOUND,
    IN_USE_BY_OTHER,
    UNAVAILABLE,
    ERROR;

    companion object {
        const val START_OK = 0
        const val START_IN_USE_ON_MAIN = 1
        const val START_NOT_FOUND = 2
        const val START_ERROR = 3
        const val START_IN_USE_BY_OTHER = 4

        fun fromWireCode(code: Int): VirtualLaunchResult = when (code) {
            START_OK -> OK
            START_IN_USE_ON_MAIN -> IN_USE_ON_MAIN
            START_NOT_FOUND -> NOT_FOUND
            START_IN_USE_BY_OTHER -> IN_USE_BY_OTHER
            START_ERROR -> ERROR
            else -> ERROR
        }
    }
}

data class MainTaskSummary(
    val packages: List<String>,
    val isVisible: Boolean
)

object VirtualDisplayPolicy {
    const val MIN_VIRTUAL_DISPLAY_API = 34

    const val FLAG_PUBLIC = 1 shl 0
    const val FLAG_OWN_CONTENT_ONLY = 1 shl 3
    const val FLAG_SUPPORTS_TOUCH = 1 shl 6
    const val FLAG_ROTATES_WITH_CONTENT = 1 shl 7
    const val FLAG_DESTROY_CONTENT_ON_REMOVAL = 1 shl 8
    const val FLAG_TRUSTED = 1 shl 10
    const val FLAG_OWN_DISPLAY_GROUP = 1 shl 11
    const val FLAG_ALWAYS_UNLOCKED = 1 shl 12
    const val FLAG_TOUCH_FEEDBACK_DISABLED = 1 shl 13
    const val FLAG_OWN_FOCUS = 1 shl 14
    const val FLAG_STEAL_TOP_FOCUS_DISABLED = 1 shl 16

    private val safeShellArgument = Regex("[A-Za-z0-9._-]+")

    fun canUseVirtualDisplay(
        track: ExecutionTrack,
        sdkInt: Int,
        shellAlive: Boolean
    ): Boolean =
        track == ExecutionTrack.BACKGROUND_VIRTUAL &&
            sdkInt >= MIN_VIRTUAL_DISPLAY_API &&
            shellAlive

    fun computeDisplayFlags(sdkInt: Int): Int {
        var flags = FLAG_PUBLIC or
            FLAG_OWN_CONTENT_ONLY or
            FLAG_SUPPORTS_TOUCH or
            FLAG_ROTATES_WITH_CONTENT or
            FLAG_DESTROY_CONTENT_ON_REMOVAL
        if (sdkInt >= 33) {
            flags = flags or FLAG_TRUSTED or
                FLAG_OWN_DISPLAY_GROUP or
                FLAG_ALWAYS_UNLOCKED or
                FLAG_TOUCH_FEEDBACK_DISABLED
        }
        if (sdkInt >= 34) {
            flags = flags or FLAG_OWN_FOCUS or FLAG_STEAL_TOP_FOCUS_DISABLED
        }
        return flags
    }

    fun hasMainScreenConflict(pkg: String, mainTasks: List<MainTaskSummary>): Boolean =
        pkg.isNotBlank() && mainTasks.withIndex().any { (index, task) ->
            (index == 0 || task.isVisible) && pkg in task.packages
        }

    fun isSecureBlackFrame(sample1Black: Boolean, sample2Black: Boolean, topPkg: String?): Boolean =
        sample1Black && sample2Black && !topPkg.isNullOrBlank()

    fun buildAdbLaunchCommand(packageName: String, nonce: String): String {
        if (!safeShellArgument.matches(packageName) || !safeShellArgument.matches(nonce)) return ""
        return "adb shell 'CLASSPATH=\$(pm path $packageName | head -n 1 | cut -d: -f2-) " +
            "app_process /system/bin " +
            "com.zhuolin.yunkai.service.screen.virtual.VirtualShellMain " +
            "$packageName $nonce'"
    }
}

object VirtualShellNonceGate {
    private val lock = Any()
    private val random = SecureRandom()
    private var activeNonce: String? = null

    fun currentOrIssue(): String = synchronized(lock) {
        activeNonce ?: issueNonce().also { activeNonce = it }
    }

    fun consume(candidate: String?): Boolean = synchronized(lock) {
        if (candidate.isNullOrBlank()) return@synchronized false
        val active = activeNonce ?: return@synchronized false
        val normalized = candidate.trim()
        val matches = MessageDigest.isEqual(
            active.toByteArray(StandardCharsets.UTF_8),
            normalized.toByteArray(StandardCharsets.UTF_8)
        )
        if (matches) activeNonce = null
        matches
    }

    private fun issueNonce(): String {
        val bytes = ByteArray(16)
        random.nextBytes(bytes)
        val digits = "0123456789abcdef"
        return buildString(32) {
            bytes.forEach { byte ->
                val unsigned = byte.toInt() and 0xff
                append(digits[unsigned ushr 4])
                append(digits[unsigned and 0x0f])
            }
        }
    }
}
