package com.zhuolin.yunkai.ui.theme

import android.animation.ValueAnimator
import androidx.compose.runtime.Composable
import androidx.compose.runtime.compositionLocalOf
import androidx.compose.runtime.remember
import com.zhuolin.yunkai.store.ConfigStore

val LocalReducedMotion = compositionLocalOf { false }

fun resolveReducedMotion(pref: String, animatorsEnabled: Boolean): Boolean = when (pref) {
    ConfigStore.REDUCE_MOTION_REDUCED -> true
    ConfigStore.REDUCE_MOTION_FULL -> false
    else -> !animatorsEnabled
}

@Composable
fun rememberReducedMotion(pref: String): Boolean {
    val animatorsEnabled = remember(pref) {
        runCatching { ValueAnimator.areAnimatorsEnabled() }.getOrDefault(true)
    }
    return resolveReducedMotion(pref, animatorsEnabled)
}
