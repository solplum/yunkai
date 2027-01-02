package com.zhuolin.yunkai.service.screen

// Pure-JVM post-action page fingerprint and diff evaluation (Mika Phase 1 closed loop).
data class PageFingerprint(
    val pkg: String,
    val nodeHash: Long,
    val nodeCount: Int,
    val textCount: Int,
    val lumaGrid: IntArray? = null,
    val summary: String = "",
    val secureBlocked: Boolean = false,
    val displayId: Int = 0,
    val sessionGen: Long = 0L,
)

sealed class StepVerifyResult {
    data class Verified(val detail: String) : StepVerifyResult()
    data class NoEffect(val reason: String, val latestSnapshot: String) : StepVerifyResult()
    data class UnexpectedOverlay(
        val overlayPkg: String,
        val reason: String,
        val latestSnapshot: String,
    ) : StepVerifyResult()
    data class SecureBlocked(
        val pkg: String,
        val reason: String,
        val latestSnapshot: String = "",
    ) : StepVerifyResult()
}

interface PostActionVerifier {
    suspend fun captureBefore(action: WriteAction): PageFingerprint?
    suspend fun verifyAfter(
        action: WriteAction,
        targetPkg: String,
        before: PageFingerprint?,
    ): StepVerifyResult
}

internal object PageFingerprintCalc {
    private const val FNV_OFFSET = -0x340d631b7bdddcdbL
    private const val FNV_PRIME = 0x100000001b3L

    fun nodeHash(pkg: String, nodes: List<ScreenNode>): Long {
        var h = mixStr(FNV_OFFSET, pkg)
        for (i in nodes.indices) {
            val n = nodes[i]
            h = mixStr(h, n.cls)
            h = mixStr(h, if (n.isPassword) "[PWD]" else n.text)
            h = mixBool(h, n.clickable)
            h = mixBool(h, n.editable)
            h = mixBool(h, n.focused)
            h = mixBool(h, n.checked)
            h = mixBool(h, n.selected)
            h = mixInt(h, n.left)
            h = mixInt(h, n.top)
            h = mixInt(h, n.right)
            h = mixInt(h, n.bottom)
        }
        return h
    }

    private fun mixStr(h0: Long, s: String): Long {
        var h = h0
        for (i in s.indices) {
            h = (h xor s[i].code.toLong()) * FNV_PRIME
        }
        return (h xor 0x1fL) * FNV_PRIME
    }

    private fun mixBool(h0: Long, b: Boolean): Long {
        val h = (h0 xor (if (b) 0x74L else 0x66L)) * FNV_PRIME
        return (h xor 0x1fL) * FNV_PRIME
    }

    private fun mixInt(h0: Long, v: Int): Long {
        var h = h0
        var n = v.toLong()
        if (n < 0) {
            h = (h xor 0x2dL) * FNV_PRIME
            n = -n
        }
        if (n == 0L) {
            h = (h xor 0x30L) * FNV_PRIME
            return (h xor 0x1fL) * FNV_PRIME
        }
        var div = 1L
        var tmp = n
        while (tmp >= 10L) {
            tmp /= 10L
            div *= 10L
        }
        while (div > 0L) {
            val d = n / div
            h = (h xor (0x30L + d)) * FNV_PRIME
            n -= d * div
            div /= 10L
        }
        return (h xor 0x1fL) * FNV_PRIME
    }
}

internal object PageDiffEvaluator {
    const val POLL_MS = 200L
    const val CAP_MS = 1_800L

    fun evaluate(
        action: WriteAction,
        targetPkg: String,
        before: PageFingerprint?,
        after: PageFingerprint?,
    ): StepVerifyResult {
        if (after?.secureBlocked == true) {
            return StepVerifyResult.SecureBlocked(
                pkg = after.pkg.ifEmpty { targetPkg },
                reason = "操作后进入防截屏保护或黑名单页面，已中止后续步骤并等待人工接管",
                latestSnapshot = after.summary,
            )
        }
        if (action is WriteAction.OpenApp) {
            return when {
                after == null || after.pkg.isEmpty() -> StepVerifyResult.NoEffect(
                    reason = "打开目标应用 (${action.pkg}) 后无法确认前台窗口，已中止后续动作",
                    latestSnapshot = after?.summary ?: "",
                )
                after.pkg != action.pkg -> StepVerifyResult.UnexpectedOverlay(
                    overlayPkg = after.pkg,
                    reason = "打开目标应用后被意外窗口 (${after.pkg}) 抢占，已中止并回传最新快照",
                    latestSnapshot = after.summary,
                )
                else -> StepVerifyResult.Verified("目标应用已在前台")
            }
        }
        if (action is WriteAction.Home || action is WriteAction.Finished || action is WriteAction.Wait) {
            return StepVerifyResult.Verified("动作已完成")
        }
        if (before == null || after == null) {
            return StepVerifyResult.NoEffect(
                reason = "操作前后无法采集完整页面指纹，已中止剩余旧坐标，请重新读取页面后规划",
                latestSnapshot = after?.summary ?: "",
            )
        }
        if (after.pkg.isNotEmpty() && before.pkg.isNotEmpty() &&
            after.pkg != before.pkg && after.pkg != targetPkg
        ) {
            return StepVerifyResult.UnexpectedOverlay(
                overlayPkg = after.pkg,
                reason = "动作执行后弹出意外窗口或切换至 (${after.pkg})，已中止剩余旧坐标并回传最新快照",
                latestSnapshot = after.summary,
            )
        }
        if (before.nodeHash != after.nodeHash) {
            return StepVerifyResult.Verified("控件树指纹已变化")
        }
        if (before.pkg != after.pkg && after.pkg == targetPkg) {
            return StepVerifyResult.Verified("前台应用已回到目标页面")
        }
        if (FrameGrid.differs(before.lumaGrid, after.lumaGrid)) {
            return StepVerifyResult.Verified("屏幕画面像素网格已变化")
        }
        return StepVerifyResult.NoEffect(
            reason = "动作执行后页面无变化 (no_effect)，已中止剩余旧坐标，请基于最新页面快照重规划",
            latestSnapshot = after.summary,
        )
    }

    suspend fun awaitWindowStable(
        now: () -> Long,
        sleep: suspend (Long) -> Unit,
        sample: suspend () -> PageFingerprint?,
        expectedPkg: String,
        pollMs: Long = POLL_MS,
        capMs: Long = 1_200L,
    ): PageFingerprint? {
        val deadline = now() + capMs
        var prev: PageFingerprint? = null
        while (true) {
            val cur = sample()
            if (cur != null && cur.secureBlocked) return cur
            if (cur != null && cur.pkg == expectedPkg && cur.nodeCount > 0 &&
                prev != null && prev.pkg == cur.pkg && prev.nodeHash == cur.nodeHash
            ) {
                return cur
            }
            prev = cur
            val remaining = (deadline - now()).coerceAtLeast(0L)
            if (remaining == 0L) return cur
            sleep(minOf(pollMs, remaining))
        }
    }

    suspend fun awaitSettledDiff(
        now: () -> Long,
        sleep: suspend (Long) -> Unit,
        captureAfter: suspend (includeSnapshot: Boolean) -> PageFingerprint?,
        action: WriteAction,
        targetPkg: String,
        before: PageFingerprint?,
        pollMs: Long = POLL_MS,
        capMs: Long = CAP_MS,
    ): StepVerifyResult {
        if (action is WriteAction.Home || action is WriteAction.Finished || action is WriteAction.Wait) {
            return StepVerifyResult.Verified("动作已完成")
        }
        val deadline = now() + capMs
        var lastFp: PageFingerprint? = null
        while (true) {
            val remaining = (deadline - now()).coerceAtLeast(0L)
            sleep(minOf(pollMs, remaining))
            val atDeadline = now() >= deadline
            val cur = captureAfter(atDeadline)
            if (cur != null) lastFp = cur
            val eval = evaluate(action, targetPkg, before, cur)
            when (eval) {
                is StepVerifyResult.Verified -> return eval
                is StepVerifyResult.SecureBlocked -> {
                    if (eval.latestSnapshot.isNotEmpty()) return eval
                    val snap = captureAfter(true) ?: cur
                    return if (snap?.summary.isNullOrEmpty()) eval else eval.copy(latestSnapshot = snap!!.summary)
                }
                is StepVerifyResult.UnexpectedOverlay -> {
                    if (eval.latestSnapshot.isNotEmpty()) return eval
                    val snap = captureAfter(true) ?: cur
                    return if (snap != null && snap.secureBlocked) {
                        StepVerifyResult.SecureBlocked(snap.pkg.ifEmpty { eval.overlayPkg }, eval.reason, snap.summary)
                    } else if (snap?.summary.isNullOrEmpty()) {
                        eval
                    } else {
                        eval.copy(latestSnapshot = snap!!.summary)
                    }
                }
                is StepVerifyResult.NoEffect -> {
                    if (atDeadline) {
                        val finalFp = if (lastFp?.summary.isNullOrEmpty()) captureAfter(true) ?: lastFp else lastFp
                        return evaluate(action, targetPkg, before, finalFp)
                    }
                }
            }
        }
    }
}
