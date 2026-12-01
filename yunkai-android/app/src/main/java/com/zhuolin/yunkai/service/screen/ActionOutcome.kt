package com.zhuolin.yunkai.service.screen

import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.withTimeoutOrNull

/** A completed gesture is not proof that the target app performed the intended action. */
enum class ActionOutcome { COMPLETED, NOT_STARTED, INPUT_UNAVAILABLE, TARGET_UNAVAILABLE, UNKNOWN }

internal suspend fun awaitGestureResult(
    timeoutMs: Long,
    dispatch: ((Boolean) -> Unit) -> Boolean,
): ActionOutcome {
    val result = CompletableDeferred<ActionOutcome>()
    val accepted = try {
        dispatch { completed ->
            result.complete(if (completed) ActionOutcome.COMPLETED else ActionOutcome.UNKNOWN)
        }
    } catch (e: kotlinx.coroutines.CancellationException) {
        throw e
    } catch (_: Exception) {
        return ActionOutcome.UNKNOWN
    }
    if (!accepted) return ActionOutcome.NOT_STARTED
    return withTimeoutOrNull(timeoutMs) { result.await() } ?: ActionOutcome.UNKNOWN
}
