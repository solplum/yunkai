package com.zhuolin.yunkai.service.screen

import android.view.Display
import com.zhuolin.yunkai.YunkaiApp
import com.zhuolin.yunkai.service.screen.virtual.VirtualDisplaySession
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.withContext

// Android implementation of post-action page diff verification.
internal class AndroidPostActionVerifier(
    private val app: YunkaiApp,
) : PostActionVerifier {

    private suspend fun isVirtualTrack(): Boolean {
        app.virtualDisplayController.refreshTrack()
        return app.virtualDisplayController.isVirtualTrackSelected()
    }

    private suspend fun readForSession(
        svc: ScreenSenseService,
        virtualTrack: Boolean,
        snap: VirtualDisplaySession?,
    ): Pair<String, List<ScreenNode>>? {
        if (!virtualTrack) return withContext(Dispatchers.IO) { svc.readForeground() }
        val s = snap ?: return null
        if (!s.isAlive()) return null
        val nodes = withContext(Dispatchers.IO) { svc.readDisplay(s.displayId) }
        if (nodes != null && nodes.first.isNotEmpty()) return nodes
        val topPkg = app.virtualDisplayController.topPackage(s) ?: return nodes
        return topPkg to nodes?.second.orEmpty()
    }

    override suspend fun captureBefore(action: WriteAction): PageFingerprint? {
        val virtualTrack = isVirtualTrack()
        val snap = if (virtualTrack) app.virtualDisplayController.currentSession() else null
        if (action is WriteAction.OpenApp || action is WriteAction.Home || action is WriteAction.Finished) {
            val svc = ScreenSenseService.instance
            val pkg = if (svc != null && (!virtualTrack || snap != null)) {
                readForSession(svc, virtualTrack, snap)?.first ?: ""
            } else {
                ""
            }
            return PageFingerprint(
                pkg = pkg,
                nodeHash = 0L,
                nodeCount = 0,
                textCount = 0,
                displayId = snap?.displayId ?: if (virtualTrack) -1 else Display.DEFAULT_DISPLAY,
                sessionGen = snap?.generation ?: 0L,
            )
        }
        if (virtualTrack && snap == null) return null
        val svc = ScreenSenseService.instance ?: return null
        return captureFingerprint(
            svc, virtualTrack, snap,
            needLuma = false, autoLumaWhenSparse = true, includeSnapshot = false, checkVirtualSecure = virtualTrack,
        )
    }

    override suspend fun verifyAfter(
        action: WriteAction,
        targetPkg: String,
        before: PageFingerprint?,
    ): StepVerifyResult {
        val svc = ScreenSenseService.instance
            ?: return StepVerifyResult.NoEffect("无障碍服务不可用，无法确认动作后页面状态", "")
        val virtualTrack = isVirtualTrack()
        if (action is WriteAction.OpenApp) {
            val snap = if (virtualTrack) app.virtualDisplayController.currentSession() else null
            if (virtualTrack && snap == null) {
                return StepVerifyResult.NoEffect("后台独立屏未连接或已释放，无法确认打开状态", "")
            }
            val activeDisplayId = snap?.displayId ?: Display.DEFAULT_DISPLAY
            var lastNodes: List<ScreenNode> = emptyList()
            var lastBlocked = false
            val stabilized = PageDiffEvaluator.awaitWindowStable(
                now = { System.currentTimeMillis() },
                sleep = { ms -> if (ms > 0) delay(ms) },
                sample = {
                    val userBl = app.configStore.getUserBlacklist()
                    val fg = readForSession(svc, virtualTrack, snap)
                    val pkg = fg?.first ?: ""
                    val nodes = fg?.second.orEmpty()
                    val privacy = withContext(Dispatchers.IO) { svc.inspectDisplayPrivacy(activeDisplayId) }
                    val visibleBlocked = privacy.visiblePkgs.firstOrNull { ScreenBlacklist.isBlocked(it, userBl) }
                    val blocked = visibleBlocked != null || ScreenBlacklist.isBlocked(pkg, userBl)
                    val blockedPkg = visibleBlocked ?: pkg
                    lastNodes = nodes
                    lastBlocked = blocked
                    PageFingerprint(
                        pkg = if (blocked) blockedPkg else pkg,
                        nodeHash = if (blocked) 0L else PageFingerprintCalc.nodeHash(pkg, nodes),
                        nodeCount = if (blocked) 0 else nodes.size,
                        textCount = if (blocked) 0 else nodes.count { it.text.isNotEmpty() },
                        summary = if (blocked) "[隐私黑名单应用 ($blockedPkg)，已屏蔽页面快照]" else "",
                        secureBlocked = blocked,
                        displayId = activeDisplayId,
                        sessionGen = snap?.generation ?: 0L,
                    )
                },
                expectedPkg = action.pkg,
            )
            val after = if (stabilized != null && !lastBlocked &&
                stabilized.pkg.isNotEmpty() && stabilized.pkg != action.pkg &&
                stabilized.summary.isEmpty()
            ) {
                stabilized.copy(summary = ScreenFormat.format(stabilized.pkg, lastNodes))
            } else {
                stabilized
            }
            val openVerdict = PageDiffEvaluator.evaluate(action, targetPkg, before, after)
            android.util.Log.i("yunkai-diff", "verifyAfter action=OpenApp expected=${action.pkg} settledPkg=${after?.pkg} nodes=${after?.nodeCount} verdict=${openVerdict.javaClass.simpleName}")
            return openVerdict
        }

        val snap = if (virtualTrack) {
            val s = app.virtualDisplayController.sessionForGeneration(before?.sessionGen ?: 0L)
            if (s == null) {
                return StepVerifyResult.NoEffect("后台独立屏会话已变更或断开，已中止后续步骤", "")
            }
            s
        } else {
            null
        }

        if (action is WriteAction.Input) {
            delay(150)
            val after = captureFingerprint(
                svc, virtualTrack, snap,
                needLuma = virtualTrack, autoLumaWhenSparse = true, includeSnapshot = true, checkVirtualSecure = virtualTrack,
            ) ?: return StepVerifyResult.NoEffect("输入后无法采集页面指纹，已中止后续步骤，请重新读取页面后继续", "")
            if (after.secureBlocked) {
                if (virtualTrack) app.virtualDisplayController.handoffSecureToMainScreen(snap, after.pkg.ifEmpty { targetPkg })
                return StepVerifyResult.SecureBlocked(
                    pkg = after.pkg.ifEmpty { targetPkg },
                    reason = "输入后进入防截屏或隐私保护页面，已中止后续步骤并等待人工接管",
                    latestSnapshot = after.summary,
                )
            }
            if (after.pkg.isNotEmpty() && before != null && before.pkg.isNotEmpty() &&
                after.pkg != before.pkg && after.pkg != targetPkg
            ) {
                return StepVerifyResult.UnexpectedOverlay(
                    overlayPkg = after.pkg,
                    reason = "输入后弹出意外窗口 (${after.pkg})，已中止剩余旧坐标并回传最新快照",
                    latestSnapshot = after.summary,
                )
            }
            return StepVerifyResult.Verified("输入结果已通过回读/局部OCR核验")
        }

        val needLuma = before?.lumaGrid != null
        val verdict = PageDiffEvaluator.awaitSettledDiff(
            now = { System.currentTimeMillis() },
            sleep = { ms -> if (ms > 0) delay(ms) },
            captureAfter = { includeSnapshot ->
                captureFingerprint(
                    svc, virtualTrack, snap,
                    needLuma = needLuma, autoLumaWhenSparse = includeSnapshot, includeSnapshot = includeSnapshot, checkVirtualSecure = virtualTrack,
                )
            },
            action = action,
            targetPkg = targetPkg,
            before = before,
            capMs = if (virtualTrack) 6_500L else PageDiffEvaluator.CAP_MS,
        )
        if (verdict is StepVerifyResult.SecureBlocked && virtualTrack) {
            app.virtualDisplayController.handoffSecureToMainScreen(snap, verdict.pkg.ifEmpty { targetPkg })
        }
        val detail = when (verdict) {
            is StepVerifyResult.Verified -> verdict.detail
            is StepVerifyResult.NoEffect -> verdict.reason
            is StepVerifyResult.UnexpectedOverlay -> "${verdict.overlayPkg}: ${verdict.reason}"
            is StepVerifyResult.SecureBlocked -> "${verdict.pkg}: ${verdict.reason}"
        }
        android.util.Log.i("yunkai-diff", "verifyAfter action=${action.javaClass.simpleName} beforePkg=${before?.pkg} verdict=${verdict.javaClass.simpleName} detail=$detail")
        return verdict
    }

    private suspend fun captureFingerprint(
        svc: ScreenSenseService,
        virtualTrack: Boolean,
        snap: VirtualDisplaySession?,
        needLuma: Boolean,
        autoLumaWhenSparse: Boolean = false,
        includeSnapshot: Boolean,
        checkVirtualSecure: Boolean = false,
    ): PageFingerprint? {
        if (virtualTrack && (snap == null || !snap.isAlive())) return null
        val displayId = snap?.displayId ?: Display.DEFAULT_DISPLAY
        val fg = readForSession(svc, virtualTrack, snap) ?: return null
        val pkg = fg.first
        val nodes = fg.second
        val userBl = app.configStore.getUserBlacklist()
        val privacy = withContext(Dispatchers.IO) { svc.inspectDisplayPrivacy(displayId) }
        val visibleBlocked = privacy.visiblePkgs.firstOrNull { ScreenBlacklist.isBlocked(it, userBl) }
        if (visibleBlocked != null || ScreenBlacklist.isBlocked(pkg, userBl)) {
            val blockedPkg = visibleBlocked ?: pkg
            return PageFingerprint(
                pkg = blockedPkg,
                nodeHash = 0L,
                nodeCount = 0,
                textCount = 0,
                summary = "[隐私黑名单应用 ($blockedPkg)，已屏蔽页面快照]",
                secureBlocked = true,
                displayId = displayId,
                sessionGen = snap?.generation ?: 0L,
            )
        }
        val screenH = app.resources.displayMetrics.heightPixels
        val hash = PageFingerprintCalc.nodeHash(pkg, nodes)
        val textCount = nodes.count { it.text.isNotEmpty() }
        val sparseTree = OcrSpatialMerger.needsOcrFallback(nodes, screenH)
        val shouldCapturePixels = (needLuma || checkVirtualSecure || (autoLumaWhenSparse && sparseTree)) &&
            pkg.isNotEmpty()

        var lumaGrid: IntArray? = null
        var secureBlocked = false
        var summary = if (includeSnapshot && nodes.isNotEmpty()) ScreenFormat.format(pkg, nodes) else ""

        if (shouldCapturePixels) {
            if (virtualTrack && !privacy.available) {
                android.util.Log.d(
                    "yunkai-diff",
                    "virtual display #$displayId privacy unavailable during transition; deferring pixel capture",
                )
                return null
            }
            if (!virtualTrack && ClickIndicator.hideNow()) delay(60)
            val shot = if (virtualTrack) {
                app.virtualDisplayController.captureScreenDetailed(snap)
            } else {
                withContext(Dispatchers.IO) { svc.captureScreenDetailed() }
            }
            when (shot) {
                is ScreenCaptureResult.SecureBlocked -> {
                    secureBlocked = true
                    summary = OcrSpatialMerger.secureScreenJson(pkg, shot.reason)
                }
                is ScreenCaptureResult.Ok -> {
                    val bmp = shot.bitmap
                    var workBmp: android.graphics.Bitmap? = null
                    try {
                        val latestBl = app.configStore.getUserBlacklist()
                        val pkgAfter = readForSession(svc, virtualTrack, snap)?.first ?: ""
                        val latestPrivacy = withContext(Dispatchers.IO) { svc.inspectDisplayPrivacy(displayId) }
                        if (virtualTrack && !latestPrivacy.available) {
                            return null
                        }
                        val visibleBlockedAfter = latestPrivacy.visiblePkgs.firstOrNull { ScreenBlacklist.isBlocked(it, latestBl) }
                        if (visibleBlockedAfter != null || ScreenBlacklist.isBlocked(pkgAfter, latestBl)) {
                            val bp = visibleBlockedAfter ?: pkgAfter
                            return PageFingerprint(
                                pkg = bp,
                                nodeHash = 0L,
                                nodeCount = 0,
                                textCount = 0,
                                summary = "[隐私黑名单应用 ($bp)，已屏蔽页面快照]",
                                secureBlocked = true,
                                displayId = displayId,
                                sessionGen = snap?.generation ?: 0L,
                            )
                        }
                        if (pkgAfter == pkg && pkg.isNotEmpty()) {
                            lumaGrid = FrameGrid.lumaGrid(bmp.width, bmp.height) { x, y -> bmp.getPixel(x, y) }
                            if (includeSnapshot && OcrSpatialMerger.needsOcrFallback(nodes, screenH)) {
                                val ocrBmp = ScreenCapture.redactRects(bmp, latestPrivacy.passwordRects).also {
                                    if (it !== bmp) workBmp = it
                                }
                                val ocr = OfflineOcrEngine.recognize(ocrBmp)
                                val merged = OcrSpatialMerger.mergeWithContainers(nodes, ocr, ocrBmp.width, ocrBmp.height)
                                if (merged.isNotEmpty()) {
                                    summary = ScreenFormat.format(pkg, merged, "感知来源: A11y+本地OCR")
                                }
                            }
                        }
                    } finally {
                        if (workBmp != null && workBmp !== bmp && !workBmp!!.isRecycled) workBmp!!.recycle()
                        if (!bmp.isRecycled) bmp.recycle()
                    }
                }
                is ScreenCaptureResult.Failed -> Unit
            }
        }
        return PageFingerprint(
            pkg = pkg,
            nodeHash = hash,
            nodeCount = nodes.size,
            textCount = textCount,
            lumaGrid = lumaGrid,
            summary = summary,
            secureBlocked = secureBlocked,
            displayId = displayId,
            sessionGen = snap?.generation ?: 0L,
        )
    }
}
