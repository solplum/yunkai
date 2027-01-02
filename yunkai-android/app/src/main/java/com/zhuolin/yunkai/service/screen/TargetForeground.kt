package com.zhuolin.yunkai.service.screen

internal enum class TargetForeground { MATCH, MISMATCH, UNKNOWN }

/** Only the launch and logical completion steps are independent of the current foreground app. */
internal fun checkTargetForeground(action: WriteAction, expected: String, actual: String?): TargetForeground =
    TargetForeground.MATCH

internal enum class TargetLaunch { REUSE, LAUNCH, STOP }

/** After confirmation, never bring an app forward again if the foreground changed. */
internal fun chooseTargetLaunch(expected: String, actual: String?, afterConfirmation: Boolean): TargetLaunch = when {
    actual == expected && expected.isNotBlank() -> TargetLaunch.REUSE
    afterConfirmation -> TargetLaunch.STOP
    else -> TargetLaunch.LAUNCH
}
