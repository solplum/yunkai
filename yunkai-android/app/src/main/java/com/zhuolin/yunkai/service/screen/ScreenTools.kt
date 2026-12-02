package com.zhuolin.yunkai.service.screen

import android.graphics.Bitmap
import com.zhuolin.yunkai.YunkaiApp
import com.zhuolin.yunkai.model.ChatMsg
import com.zhuolin.yunkai.model.ContentImage
import com.zhuolin.yunkai.model.ContentPart
import com.zhuolin.yunkai.service.LlmClient
import com.zhuolin.yunkai.service.skill.TrajectoryRecorder
import com.zhuolin.yunkai.service.tools.AgentTool
import com.zhuolin.yunkai.service.tools.BuiltinTools
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive

private const val ELEMENTS_PROMPT =
    "这是手机屏幕截图。原图 \$PW x \$PH 物理像素，你看到的图像已缩放为 \$SW x \$SH——" +
    "下面要求的所有坐标一律用【缩放图像素】（相对你看到的这张图）。\n" +
    "任务：列出当前屏幕上所有可点击/可交互的元素（按钮、图标、列表项、输入框、开关、底部 tab 等），" +
    "输出一个 JSON 数组（不要包 markdown 代码块），每项格式：\n" +
    "{\"type\":\"元素类型(图标/按钮/列表项/输入框/tab/开关)\",\"text\":\"元素上可见的文字(无则留空)\",\"x\":中心x,\"y\":中心y,\"w\":宽,\"h\":高}\n" +
    "x,y 为元素中心的缩放图坐标，w,h 为元素尺寸。元素要全（含右上角搜索、底部 tab 这类小图标），最多 25 个，" +
    "按从上到下排序。数组前用一句话概述当前页面。只输出概述和 JSON，不要其他解释。"

private const val VERIFY_BOX_PROMPT =
    "这是局部放大截图（\$CW x \$CH 像素），红框标出了目标控件「\$HINT」的候选位置。\n" +
    "请判断红框中心是否准确落在该目标控件可点击区域内，只输出一行 JSON：\n" +
    "若准确：{\"confirmed\":true}；若偏离：{\"confirmed\":false,\"x\":该控件在该局部图中的准确中心x,\"y\":准确中心y}"

private suspend fun resolveForegroundPkg(
    svc: ScreenSenseService,
    app: YunkaiApp,
    virtualTrack: Boolean,
    snap: com.zhuolin.yunkai.service.screen.virtual.VirtualDisplaySession?,
): String {
    if (virtualTrack) {
        val s = snap ?: return ""
        if (!s.isAlive()) return ""
        return svc.readDisplay(s.displayId)?.first ?: app.virtualDisplayController.topPackage(s).orEmpty()
    }
    val p = withContext(Dispatchers.IO) { svc.readForeground() }?.first ?: ""
    if (com.zhuolin.yunkai.ui.flash.FlashActivity.panelForeground &&
        (p.isEmpty() || p == app.packageName)
    ) {
        return svc.panelTargetPkg() ?: ""
    }
    return p
}

private suspend fun inspectPrivacyAndBlock(
    svc: ScreenSenseService,
    app: YunkaiApp,
    displayId: Int,
): Pair<DisplayPrivacyInspection, String?> {
    val userBl = app.configStore.getUserBlacklist()
    val inspection = withContext(Dispatchers.IO) { svc.inspectDisplayPrivacy(displayId) }
    val blocked = inspection.visiblePkgs.firstOrNull { ScreenBlacklist.isBlocked(it, userBl) }
    return inspection to blocked
}

class ListAppsTool(private val app: YunkaiApp) : AgentTool() {
    override val name = "list_apps"
    override val description = "列出手机上已安装、可打开的应用（名称+包名）。打开应用前可先查询确认包名。"
    override val parametersJson = """{"type":"object","properties":{}}"""

    override suspend fun execute(argsJson: String): String = withContext(Dispatchers.IO) {
        val pm = app.packageManager
        val intent = android.content.Intent(android.content.Intent.ACTION_MAIN)
            .addCategory(android.content.Intent.CATEGORY_LAUNCHER)
        val acts = pm.queryIntentActivities(intent, 0)
        if (acts.isEmpty()) return@withContext BuiltinTools.err("未查询到可打开的应用")
        val userBl = app.configStore.getUserBlacklist()
        val rows = acts.mapNotNull { ai ->
            val label = ai.loadLabel(pm)?.toString() ?: ""
            val pkg = ai.activityInfo?.packageName ?: ""
            if (label.isEmpty() || pkg.isEmpty()) null else label to pkg
        }.distinctBy { it.second }.sortedBy { it.first }
        val sb = StringBuilder("已安装可打开应用 ").append(rows.size).append(" 个：\n")
        var i = 0
        for ((label, pkg) in rows) {
            i++
            if (i > 200) {
                sb.append("…（其余略，可让用户说应用名称再确认）")
                break
            }
            sb.append("- ").append(label).append(" | ").append(pkg)
            if (ScreenBlacklist.isBlocked(pkg, userBl)) sb.append(" [隐私黑名单]")
            sb.append('\n')
        }
        sb.toString().trimEnd()
    }
}

class OpenAppTool(
    private val app: YunkaiApp,
    private val recorder: TrajectoryRecorder? = null,
) : AgentTool() {
    override val name = "open_app"
    override val description = "打开手机上的某个应用。参数 pkg 填应用包名（可先 list_apps 查询）。" +
        "打开成功后应用到前台，随后的 read_screen/capture_screen 读到的就是它的页面。"
    override val parametersJson =
        """{"type":"object","properties":{"pkg":{"type":"string","description":"应用包名，如 com.tencent.mm"}},"required":["pkg"]}"""

    override suspend fun execute(argsJson: String): String = withContext(Dispatchers.IO) {
        val arg = parseOpenAppArg(argsJson)
        if (arg.isEmpty()) return@withContext BuiltinTools.err("缺少 pkg 参数")
        app.virtualDisplayController.refreshTrack()
        if (app.virtualDisplayController.isVirtualTrackSelected()) {
            if (!app.virtualDisplayController.isVirtualModeActive()) {
                return@withContext BuiltinTools.err("已开启后台独立屏增强模式，但 Shizuku / ADB 助手未连接（或系统低于 Android 14），已拒绝操作主屏")
            }
            return@withContext when (app.virtualDisplayController.openApp(arg)) {
                com.zhuolin.yunkai.service.screen.virtual.VirtualLaunchResult.IN_USE_ON_MAIN ->
                    BuiltinTools.err("应用 $arg 正在主屏前台使用，后台独立屏已拒绝抢占，请切离主屏该应用后重试")
                com.zhuolin.yunkai.service.screen.virtual.VirtualLaunchResult.IN_USE_BY_OTHER ->
                    BuiltinTools.err("应用 $arg 正在另一块独立屏使用中，请稍后重试")
                com.zhuolin.yunkai.service.screen.virtual.VirtualLaunchResult.NOT_FOUND ->
                    BuiltinTools.err("未找到可打开的应用: $arg（可先 list_apps 查包名）")
                com.zhuolin.yunkai.service.screen.virtual.VirtualLaunchResult.UNAVAILABLE,
                com.zhuolin.yunkai.service.screen.virtual.VirtualLaunchResult.ERROR ->
                    BuiltinTools.err("后台独立屏打开 $arg 失败，请检查 Shizuku/ADB 连接或重试")
                com.zhuolin.yunkai.service.screen.virtual.VirtualLaunchResult.OK -> {
                    val launched = app.virtualDisplayController.currentSession()
                    var taskReady = false
                    if (launched != null) {
                        val a11y = ScreenSenseService.instance
                        for (attempt in 0 until 16) {
                            kotlinx.coroutines.delay(250)
                            if (app.virtualDisplayController.isTargetReady(arg, launched.generation)) {
                                taskReady = true
                                val windowAttached = a11y == null || (
                                    a11y.readDisplay(launched.displayId)?.first == arg &&
                                        a11y.inspectDisplayPrivacy(launched.displayId).available
                                    )
                                if (windowAttached) break
                            }
                        }
                    }
                    if (!taskReady) {
                        val curPkg = app.virtualDisplayController.topPackage(launched) ?: "未知"
                        BuiltinTools.err("后台独立屏打开 $arg 超时，当前顶部应用为 $curPkg，请重试或读屏确认")
                    } else {
                        recorder?.recordOpenApp(arg)
                        "{\"opened\":\"$arg\",\"display\":\"virtual\",\"note\":\"已在后台独立屏打开，请用 read_screen 或 capture_screen 读取其当前页面\"}"
                    }
                }
            }
        }
        val pm = app.packageManager
        val launch = pm.getLaunchIntentForPackage(arg)
            ?: return@withContext BuiltinTools.err("未找到可打开的应用: $arg（可先 list_apps 查包名）")
        launch.addFlags(android.content.Intent.FLAG_ACTIVITY_NEW_TASK)
        return@withContext try {
            app.startActivity(launch)
            val svc = ScreenSenseService.instance
            if (svc != null) {
                var matched = false
                for (attempt in 0 until 12) {
                    kotlinx.coroutines.delay(250)
                    if (svc.activeActionPackage() == arg) {
                        matched = true
                        break
                    }
                }
                if (!matched) {
                    val curPkg = svc.activeActionPackage() ?: "未知"
                    return@withContext BuiltinTools.err("打开 $arg 超时，当前前台为 $curPkg，请重试或读屏确认")
                }
            } else {
                kotlinx.coroutines.delay(1500)
            }
            recorder?.recordOpenApp(arg)
            "{\"opened\":\"$arg\",\"note\":\"已打开，请用 read_screen 或 capture_screen 读取其当前页面\"}"
        } catch (e: Exception) {
            BuiltinTools.err("打开失败: " + (e.message ?: "未知错误"))
        }
    }
}

class ReadScreenTool(private val app: YunkaiApp) : AgentTool() {
    override val name = "read_screen"
    override val description = "读取手机当前前台页面的控件清单与坐标。内置三级感知漏斗：" +
        "先读无障碍节点树；节点贫瘠或无字图标过多时自动运行本地离线中英文 OCR 合并坐标；" +
        "仅本地 OCR 仍不足或需看图像内容时返回 route=vision 提示改用 capture_screen；" +
        "防截屏窗口 (FLAG_SECURE) 会直接提示人工接管。"
    override val parametersJson = """{"type":"object","properties":{}}"""

    override suspend fun execute(argsJson: String): String {
        val svc = ScreenSenseService.instance
            ?: return BuiltinTools.err("无障碍服务未开启：请在云开设置→屏幕感知中开启无障碍读屏")
        app.virtualDisplayController.refreshTrack()
        val virtualTrack = app.virtualDisplayController.isVirtualTrackSelected()
        val snap = if (virtualTrack) {
            app.virtualDisplayController.currentSession()
                ?: return BuiltinTools.err("后台独立屏尚未创建或已断开，请先调用 open_app 打开目标应用")
        } else {
            null
        }
        val displayId = snap?.displayId ?: android.view.Display.DEFAULT_DISPLAY
        var cur = withContext(Dispatchers.IO) {
            if (virtualTrack) svc.readDisplay(displayId) else svc.readForeground()
        }
        if (virtualTrack) {
            for (attempt in 0 until 8) {
                val priv = withContext(Dispatchers.IO) { svc.inspectDisplayPrivacy(displayId) }
                if (cur != null && priv.available) break
                kotlinx.coroutines.delay(250)
                cur = withContext(Dispatchers.IO) { svc.readDisplay(displayId) }
            }
        } else if (cur == null) {
            kotlinx.coroutines.delay(350)
            cur = withContext(Dispatchers.IO) { svc.readForeground() }
        }
        var pkg = cur?.first ?: if (virtualTrack) app.virtualDisplayController.topPackage(snap).orEmpty() else ""
        var nodes = cur?.second
        if (!virtualTrack && com.zhuolin.yunkai.ui.flash.FlashActivity.panelForeground &&
            (pkg.isEmpty() || pkg == app.packageName)
        ) {
            pkg = svc.panelTargetPkg() ?: ""
            nodes = null
        }
        if (pkg.isEmpty()) return BuiltinTools.err("读不到当前前台应用，拒绝读取（隐私保护）")
        val userBl = app.configStore.getUserBlacklist()
        if (ScreenBlacklist.isBlocked(pkg, userBl)) {
            return BuiltinTools.err("应用 $pkg 在隐私黑名单中，默认不读取其内容（如需放行请在设置中调整）")
        }
        val (privacyBefore, blockedVisible) = inspectPrivacyAndBlock(svc, app, displayId)
        blockedVisible?.let { blockedPkg ->
            return BuiltinTools.err("当前分屏或可见窗口包含隐私黑名单应用 $blockedPkg，拒绝读取（隐私保护）")
        }
        if (virtualTrack && !privacyBefore.available) {
            return BuiltinTools.err("无法读取后台独立屏无障碍窗口列表，拒绝跳过隐私校验")
        }
        val isVisionKnown = ScreenRouteTable.isVisionRoute(pkg, app.configStore.getVisionLearned())
        val screenH = app.resources.displayMetrics.heightPixels
        val preCapturedVirtualShot = if (virtualTrack) {
            val s = app.virtualDisplayController.captureScreenDetailed(snap)
            if (s is ScreenCaptureResult.SecureBlocked) {
                app.virtualDisplayController.handoffSecureToMainScreen(snap, pkg)
                return OcrSpatialMerger.secureScreenJson(pkg, s.reason)
            }
            s
        } else {
            null
        }
        if (!isVisionKnown && nodes != null && !OcrSpatialMerger.needsOcrFallback(nodes, screenH)) {
            (preCapturedVirtualShot as? ScreenCaptureResult.Ok)?.bitmap?.takeIf { !it.isRecycled }?.recycle()
            return ScreenFormat.format(pkg, nodes)
        }
        val shot = preCapturedVirtualShot ?: withContext(Dispatchers.IO) { svc.captureScreenDetailed() }
        when (shot) {
            is ScreenCaptureResult.SecureBlocked -> {
                if (virtualTrack) app.virtualDisplayController.handoffSecureToMainScreen(snap, pkg)
                return OcrSpatialMerger.secureScreenJson(pkg, shot.reason)
            }
            is ScreenCaptureResult.Ok -> {
                val bmp = shot.bitmap
                var workBmp: Bitmap? = null
                try {
                    val pkgAfter = resolveForegroundPkg(svc, app, virtualTrack, snap)
                    val (privacyAfter, blockedAfter) = inspectPrivacyAndBlock(svc, app, displayId)
                    if (pkgAfter != pkg || blockedAfter != null || (virtualTrack && !privacyAfter.available)) {
                        return BuiltinTools.err("读屏期间前台应用发生切换或出现隐私窗口，已丢弃本次识别，请重试")
                    }
                    val ocrBmp = ScreenCapture.redactRects(bmp, privacyAfter.passwordRects).also {
                        if (it !== bmp) workBmp = it
                    }
                    val ocrLines = OfflineOcrEngine.recognize(ocrBmp)
                    val merged = OcrSpatialMerger.mergeWithContainers(
                        nodes.orEmpty(), ocrLines, ocrBmp.width, ocrBmp.height,
                    )
                    if (OcrSpatialMerger.ocrSummarySufficient(merged, ocrLines, screenH)) {
                        return ScreenFormat.format(pkg, merged, "感知来源: A11y+本地OCR")
                    }
                } finally {
                    if (workBmp != null && workBmp !== bmp && !workBmp!!.isRecycled) workBmp!!.recycle()
                    if (!bmp.isRecycled) bmp.recycle()
                }
            }
            is ScreenCaptureResult.Failed -> {
                if (nodes != null && nodes.any { it.text.isNotEmpty() }) {
                    return ScreenFormat.format(pkg, nodes)
                }
            }
        }
        val textCount = nodes?.count { it.text.isNotEmpty() } ?: 0
        if (nodes != null && textCount < ScreenFormat.MIN_TEXT_NODES) {
            app.configStore.addVisionLearnedPkg(pkg)
        }
        return "{\"route\":\"vision\",\"pkg\":\"$pkg\",\"hint\":\"节点树与本地 OCR 有效文字不足，请改用 capture_screen 走视觉模型识别\"}"
    }
}

class CaptureScreenTool(private val app: YunkaiApp) : AgentTool() {
    override val name = "capture_screen"
    override val description = "截取当前手机屏幕并让视觉模型识别可点击元素，结合本地 OCR 对齐坐标；" +
        "传入 target_hint 可触发候选框局部红框二次复核。遇防截屏页面 (FLAG_SECURE) 会直接提示人工接管，不上传黑屏图。"
    override val parametersJson =
        """{"type":"object","properties":{"target_hint":{"type":"string","description":"可选：要重点定位并二次复核的目标控件文字"}}}"""

    override suspend fun execute(argsJson: String): String {
        val svc = ScreenSenseService.instance
            ?: return BuiltinTools.err("无障碍服务未开启：请在云开设置→屏幕感知中开启无障碍读屏")
        app.virtualDisplayController.refreshTrack()
        val virtualTrack = app.virtualDisplayController.isVirtualTrackSelected()
        val snap = if (virtualTrack) {
            app.virtualDisplayController.currentSession()
                ?: return BuiltinTools.err("后台独立屏尚未创建或已断开，请先调用 open_app 打开目标应用")
        } else {
            null
        }
        val displayId = snap?.displayId ?: android.view.Display.DEFAULT_DISPLAY
        val targetHint = parseTargetHint(argsJson)
        val userBl = app.configStore.getUserBlacklist()
        val pkg = resolveForegroundPkg(svc, app, virtualTrack, snap)
        if (pkg.isEmpty()) return BuiltinTools.err("读不到当前前台应用，拒绝截屏（隐私保护）")
        val (privacyBefore, blockedBefore) = inspectPrivacyAndBlock(svc, app, displayId)
        if (ScreenBlacklist.isBlocked(pkg, userBl) || blockedBefore != null || (virtualTrack && !privacyBefore.available)) {
            return BuiltinTools.err("当前屏幕含隐私黑名单应用或无法完成窗口隐私校验，拒绝截屏")
        }
        val shot = if (virtualTrack) {
            app.virtualDisplayController.captureScreenDetailed(snap)
        } else {
            withContext(Dispatchers.IO) { svc.captureScreenDetailed() }
        }
        val bmp = when (shot) {
            is ScreenCaptureResult.SecureBlocked -> {
                if (virtualTrack) app.virtualDisplayController.handoffSecureToMainScreen(snap, pkg)
                return OcrSpatialMerger.secureScreenJson(pkg, shot.reason)
            }
            is ScreenCaptureResult.Failed ->
                return BuiltinTools.err("截屏失败：${shot.reason}")
            is ScreenCaptureResult.Ok -> shot.bitmap
        }
        var redactedBmp: Bitmap? = null
        try {
            val pkgAfter = resolveForegroundPkg(svc, app, virtualTrack, snap)
            val (privacyAfter, blockedAfter) = inspectPrivacyAndBlock(svc, app, displayId)
            if (pkgAfter != pkg || blockedAfter != null || (virtualTrack && !privacyAfter.available)) {
                return BuiltinTools.err("截屏期间前台应用发生切换或出现隐私窗口，已丢弃本次截图，请重试")
            }
            val safeBmp = ScreenCapture.redactRects(bmp, privacyAfter.passwordRects).also {
                if (it !== bmp) redactedBmp = it
            }
            val physW = safeBmp.width
            val physH = safeBmp.height
            val enc = ScreenCapture.encode(safeBmp)
            val localOcr = OfflineOcrEngine.recognize(safeBmp)
            val (_, blockedBeforeSend) = inspectPrivacyAndBlock(svc, app, displayId)
            if (blockedBeforeSend != null || resolveForegroundPkg(svc, app, virtualTrack, snap) != pkg) {
                return BuiltinTools.err("发送视觉识别前检测到隐私黑名单或应用切换，已拦截图片外发")
            }
            val cfg = app.configStore.load()
            val visionModel = com.zhuolin.yunkai.service.llm.ModelRoleRouter.pick(
                cfg,
                com.zhuolin.yunkai.service.llm.ModelRole.VISION,
            )
            val llm = LlmClient(cfg)
            val prompt = ELEMENTS_PROMPT
                .replace("\$SW", enc.scaledW.toString())
                .replace("\$SH", enc.scaledH.toString())
                .replace("\$PW", physW.toString())
                .replace("\$PH", physH.toString())
            val resp = llm.chatMessage(
                listOf(ChatMsg(role = "user", contentParts = listOf(
                    ContentPart(type = "text", text = prompt),
                    ContentPart(type = "image_url", imageUrl = ContentImage("data:image/jpeg;base64,${enc.b64}")),
                ))),
                null,
                model = visionModel,
            )
            val raw = resp.content.trim().ifEmpty { return BuiltinTools.err("视觉模型返回空内容，请重试") }
            val elements = extractElements(raw, enc.scaledW, enc.scaledH, physW, physH)
                ?: return if ('[' in raw) BuiltinTools.err("无法可靠解析视觉坐标，请重新截图识别") else raw
            val verifiedList = reverifyCandidatesWithOcr(elements.items, localOcr, physW, physH).toMutableList()
            val (privacyRefine, blockedRefine) = inspectPrivacyAndBlock(svc, app, displayId)
            if (targetHint.isNotEmpty() && blockedRefine == null && (!virtualTrack || privacyRefine.available) &&
                resolveForegroundPkg(svc, app, virtualTrack, snap) == pkg
            ) {
                val candIdx = pickCandidateForHint(verifiedList, targetHint)
                if (candIdx >= 0) {
                    refineWithCropBox(svc, pkg, virtualTrack, snap, llm, visionModel, safeBmp, verifiedList[candIdx], targetHint)?.let { (rx, ry) ->
                        verifiedList[candIdx] = verifiedList[candIdx].copy(x = rx, y = ry, verified = true)
                    }
                }
            }
            return buildString {
                append("页面：").append(elements.pageSummary).append('\n')
                append("可点击元素（坐标已换算为屏幕物理像素，propose_plan 的 tap 直接使用）：\n")
                for (e in verifiedList) {
                    append("- [").append(e.type).append("] ").append(e.text)
                    if (e.verified) append(" [已复核]")
                    append(" → tap(").append(e.x).append(", ").append(e.y).append(")\n")
                }
            }
        } catch (ce: CancellationException) {
            throw ce
        } catch (e: Exception) {
            return BuiltinTools.err("视觉转述失败: " + (e.message ?: "未知错误"))
        } finally {
            if (redactedBmp != null && redactedBmp !== bmp && !redactedBmp!!.isRecycled) redactedBmp!!.recycle()
            if (!bmp.isRecycled) bmp.recycle()
        }
    }

    private suspend fun refineWithCropBox(
        svc: ScreenSenseService,
        expectedPkg: String,
        virtualTrack: Boolean,
        snap: com.zhuolin.yunkai.service.screen.virtual.VirtualDisplaySession?,
        llm: LlmClient,
        visionModel: String,
        bmp: Bitmap,
        cand: GroundedElement,
        targetHint: String,
    ): Pair<Int, Int>? {
        val cropped = ScreenCapture.cropWithRedBox(bmp, cand.x, cand.y, cand.w, cand.h) ?: return null
        val displayId = snap?.displayId ?: android.view.Display.DEFAULT_DISPLAY
        val (_, blocked) = inspectPrivacyAndBlock(svc, app, displayId)
        if (blocked != null || resolveForegroundPkg(svc, app, virtualTrack, snap) != expectedPkg) {
            return null
        }
        val prompt = VERIFY_BOX_PROMPT
            .replace("\$CW", cropped.cropW.toString())
            .replace("\$CH", cropped.cropH.toString())
            .replace("\$HINT", targetHint)
        val verifyResp = runCatching {
            llm.chatMessage(
                listOf(ChatMsg(role = "user", contentParts = listOf(
                    ContentPart(type = "text", text = prompt),
                    ContentPart(type = "image_url", imageUrl = ContentImage("data:image/jpeg;base64,${cropped.encoded.b64}")),
                ))),
                null,
                model = visionModel,
            )
        }.getOrNull() ?: return null
        return parseVerifyResponse(
            verifyResp.content,
            cropped.cropLeft,
            cropped.cropTop,
            cropped.cropW,
            cropped.cropH,
            bmp.width,
            bmp.height,
            origX = cand.x,
            origY = cand.y,
        )
    }

    private fun parseTargetHint(argsJson: String): String = try {
        val obj = Json.parseToJsonElement(argsJson) as? JsonObject
        ((obj?.get("target_hint") as? JsonPrimitive)?.content ?: "").trim()
    } catch (_: Exception) {
        ""
    }
}

fun createScreenTools(
    app: YunkaiApp,
    recorder: TrajectoryRecorder? = null,
    isRoundCancelled: () -> Boolean = { false },
): List<AgentTool> = listOf(
    ListAppsTool(app),
    OpenAppTool(app, recorder),
    ReadScreenTool(app),
    CaptureScreenTool(app),
    PlanTool(app, isRoundCancelled, recorder),
)
