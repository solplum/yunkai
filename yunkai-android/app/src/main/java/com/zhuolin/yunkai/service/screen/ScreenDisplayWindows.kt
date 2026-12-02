package com.zhuolin.yunkai.service.screen

import android.graphics.Rect
import android.view.Display
import android.view.accessibility.AccessibilityNodeInfo
import android.view.accessibility.AccessibilityWindowInfo
import java.util.ArrayDeque

internal data class DisplayPrivacyInspection(
    val available: Boolean,
    val visiblePkgs: Set<String> = emptySet(),
    val passwordRects: List<Rect> = emptyList(),
)

internal fun readDisplayWindow(svc: ScreenSenseService, displayId: Int): Pair<String, List<ScreenNode>>? {
    if (displayId == Display.DEFAULT_DISPLAY) return svc.readForeground()
    val windows = svc.windowsOnAllDisplays[displayId] ?: return null
    val chosen = windows.asSequence()
        .filter { it.type == AccessibilityWindowInfo.TYPE_APPLICATION && it.root != null }
        .sortedByDescending { (if (it.isFocused) 2 else if (it.isActive) 1 else 0) * 1_000 + it.layer }
        .firstOrNull()?.root
        ?: windows.firstOrNull { it.root != null }?.root
        ?: return null
    val pkg = chosen.packageName?.toString() ?: ""
    val out = mutableListOf<ScreenNode>()
    svc.collectNodesDfs(chosen, 0, out)
    return pkg to out
}

internal fun inspectDisplayPrivacy(svc: ScreenSenseService, displayId: Int): DisplayPrivacyInspection {
    if (displayId == Display.DEFAULT_DISPLAY) {
        return DisplayPrivacyInspection(
            available = true,
            visiblePkgs = svc.visibleAppPackages(),
            passwordRects = svc.collectVisiblePasswordRects(),
        )
    }
    val windows = svc.windowsOnAllDisplays[displayId] ?: return DisplayPrivacyInspection(available = false)
    val appWindows = windows.filter { it.type == AccessibilityWindowInfo.TYPE_APPLICATION }
    val roots = appWindows.mapNotNull { it.root }
    if (appWindows.isNotEmpty() && roots.isEmpty()) {
        return DisplayPrivacyInspection(available = false)
    }
    val pkgs = linkedSetOf<String>()
    val rects = mutableListOf<Rect>()
    val queue = ArrayDeque<AccessibilityNodeInfo>()
    for (r in roots) {
        r.packageName?.toString()?.takeIf { it.isNotBlank() }?.let { pkgs.add(it) }
        queue.clear()
        queue.add(r)
        var visited = 0
        while (queue.isNotEmpty() && visited < 400 && rects.size < 40) {
            val n = queue.removeFirst(); visited++
            if (n.isPassword) {
                val rect = Rect()
                n.getBoundsInScreen(rect)
                if (rect.width() > 0 && rect.height() > 0) rects.add(rect)
            }
            for (i in 0 until n.childCount) n.getChild(i)?.let { queue.add(it) }
        }
    }
    return DisplayPrivacyInspection(available = true, visiblePkgs = pkgs, passwordRects = rects)
}

internal fun visibleAppPackagesForDisplay(svc: ScreenSenseService, displayId: Int): Set<String> =
    inspectDisplayPrivacy(svc, displayId).visiblePkgs

internal fun collectPasswordRectsForDisplay(svc: ScreenSenseService, displayId: Int): List<Rect> =
    inspectDisplayPrivacy(svc, displayId).passwordRects

internal fun findFocusedEditableForVirtualDisplay(
    svc: ScreenSenseService,
    displayId: Int,
): ScreenSenseService.FocusedEditable? {
    if (displayId <= Display.DEFAULT_DISPLAY) return null
    val windows = svc.windowsOnAllDisplays[displayId] ?: return null
    val roots = windows.asSequence()
        .filter { it.type == AccessibilityWindowInfo.TYPE_APPLICATION && it.root != null }
        .sortedByDescending { (if (it.isFocused) 2 else if (it.isActive) 1 else 0) * 1_000 + it.layer }
        .mapNotNull { it.root }
        .toList()
    val queue = ArrayDeque<AccessibilityNodeInfo>()
    for (root in roots) {
        queue.clear()
        queue.add(root)
        var n = 0
        while (queue.isNotEmpty() && n < 600) {
            val cur = queue.removeFirst(); n++
            if (cur.isEditable && cur.isFocused) {
                val r = Rect()
                cur.getBoundsInScreen(r)
                val pwd = cur.isPassword
                val before = when {
                    pwd -> null
                    cur.isShowingHintText -> ""
                    else -> cur.text?.toString()
                }
                return ScreenSenseService.FocusedEditable(cur, before, r, pwd)
            }
            for (i in 0 until cur.childCount) cur.getChild(i)?.let { queue.add(it) }
        }
    }
    return null
}
