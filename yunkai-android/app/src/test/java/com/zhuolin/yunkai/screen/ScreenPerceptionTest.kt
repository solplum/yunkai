package com.zhuolin.yunkai.screen

import com.zhuolin.yunkai.service.screen.FrameGrid
import com.zhuolin.yunkai.service.screen.OcrSpatialMerger
import com.zhuolin.yunkai.service.screen.OcrTextLine
import com.zhuolin.yunkai.service.screen.ScreenNode
import com.zhuolin.yunkai.service.screen.computeCropWindow
import com.zhuolin.yunkai.service.screen.extractElements
import com.zhuolin.yunkai.service.screen.parseVerifyResponse
import com.zhuolin.yunkai.service.screen.pickCandidateForHint
import com.zhuolin.yunkai.service.screen.reverifyCandidatesWithOcr
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Test

class ScreenPerceptionTest {

    @Test
    fun frameGrid_detectsDiffAndBlackFrame() {
        val black = FrameGrid.lumaGrid(120, 240) { _, _ -> 0xFF020202.toInt() }
        val white = FrameGrid.lumaGrid(120, 240) { _, _ -> 0xFFFFFFFF.toInt() }
        assertTrue(FrameGrid.differs(black, white))
        assertTrue(FrameGrid.pageChanged(black, white))
        assertFalse(FrameGrid.differs(black, black))
        assertTrue(FrameGrid.isMostlyBlack(120, 240) { _, _ -> 0xFF040404.toInt() })
        // Bright status/nav bars at top/bottom 6% must not mask a black FLAG_SECURE app body
        assertTrue(FrameGrid.isMostlyBlack(120, 240) { _, y -> if (y < 14 || y > 226) 0xFFFFFFFF.toInt() else 0xFF020202.toInt() })
        assertFalse(FrameGrid.isMostlyBlack(120, 240) { x, _ -> if (x < 60) 0xFF000000.toInt() else 0xFFFFFFFF.toInt() })

        // HyperOS OS4.0 FLAG_SECURE black frame with paper-texture grain (0..19) and an overlay covering >1% of body samples
        val overlayBounds = intArrayOf(4, 500, 220, 760)
        val secureWithOverlay: (Int, Int) -> Int = { x, y ->
            if (x in 20..204 && y in 516..744) {
                0xFFCCCCCC.toInt()
            } else {
                val v = (x * 7 + y * 13) % 20
                val b = minOf(24, v + 2)
                (0xFF shl 24) or (v shl 16) or (v shl 8) or b
            }
        }
        assertFalse(FrameGrid.isMostlyBlack(1280, 2772, secureWithOverlay))
        assertTrue(FrameGrid.isMostlyBlack(1280, 2772, overlayBounds, secureWithOverlay))

        // Real dark-theme screens (#16181B flat or #09090B with minimal UI card band) must NOT trigger FLAG_SECURE takeover
        assertFalse(FrameGrid.isMostlyBlack(1280, 2772, overlayBounds) { _, _ -> 0xFF16181B.toInt() })
        assertFalse(
            FrameGrid.isMostlyBlack(1280, 2772, overlayBounds) { _, y ->
                if (y in 320..560) 0xFF27272A.toInt() else 0xFF09090B.toInt()
            },
        )
    }

    @Test
    fun ocrDedupe_prefersChineseRichRecognitionOverDuplicateLatin() {
        val lines = listOf(
            OcrTextLine("Settings", 100, 200, 300, 260, confidence = 0.6f),
            OcrTextLine("Settings", 102, 202, 298, 258, confidence = 0.9f),
            OcrTextLine("网络与互联网", 100, 320, 400, 380, confidence = 0.85f),
            OcrTextLine("WLAN", 100, 420, 220, 470, confidence = 0.8f),
        )
        val deduped = OcrSpatialMerger.dedupeOcrLines(lines)
        assertEquals(3, deduped.size)
        assertEquals(0.9f, deduped.first { it.text == "Settings" }.confidence)
    }

    @Test
    fun mergeWithContainers_attachesToSmallestClickableContainerAndSkipsFullScreenContainer() {
        val nodes = listOf(
            ScreenNode("", "FrameLayout", 540, 1170, clickable = true, isPassword = false, left = 0, top = 0, right = 1080, bottom = 2340),
            ScreenNode("", "LinearLayout", 540, 500, clickable = true, isPassword = false, left = 40, top = 440, right = 1040, bottom = 560),
            ScreenNode("", "EditText", 540, 800, clickable = true, isPassword = true, left = 40, top = 740, right = 1040, bottom = 860),
        )
        val ocr = listOf(
            OcrTextLine("立即预约", 120, 480, 320, 520),
            OcrTextLine("顶部广告", 400, 120, 600, 170),
            OcrTextLine("123456", 100, 780, 300, 820),
            // Merged label + password spanning left of password box whose center falls outside bounds
            OcrTextLine("密码 secret99", 0, 780, 80, 820),
        )
        val merged = OcrSpatialMerger.mergeWithContainers(nodes, ocr, 1080, 2340)
        val button = merged.first { it.cls == "LinearLayout" }
        assertEquals("立即预约", button.text)
        assertEquals(540, button.cx)
        assertEquals(500, button.cy)
        assertTrue(merged.any { it.cls == "OcrText" && it.text == "顶部广告" && it.cx == 500 && it.cy == 145 })
        // Password node remains masked and does not absorb or emit intersecting password OCR digits
        val pwd = merged.first { it.isPassword }
        assertEquals("", pwd.text)
        assertFalse(merged.any { it.text.contains("123456") || it.text.contains("secret99") })
    }

    @Test
    fun visualGrounding_reverifySnapsToOcrAndCropMathMapsBackToPhysical() {
        val raw = """主页面 [{"type":"按钮","text":"提交","x":240,"y":500,"w":80,"h":30}]"""
        val page = extractElements(raw, scaledW = 540, scaledH = 1170, physicalW = 1080, physicalH = 2340)
        assertNotNull(page)
        val snapped = reverifyCandidatesWithOcr(
            page!!.items,
            listOf(OcrTextLine("提交", 470, 995, 550, 1045)),
            physicalW = 1080,
            physicalH = 2340,
        )
        assertTrue(snapped.first().verified)
        assertEquals(510, snapped.first().x)
        assertEquals(1020, snapped.first().y)

        val win = computeCropWindow(500, 1000, 160, 60, 1080, 2340)
        val mapped = parseVerifyResponse("""{"confirmed":false,"x":200,"y":150}""", win[0], win[1], win[2] - win[0], win[3] - win[1], 1080, 2340)
        assertNotNull(mapped)
        assertEquals(win[0] + 200, mapped!!.first)
        assertEquals(win[1] + 150, mapped.second)

        val edgeWin = computeCropWindow(40, 1000, 80, 40, 1080, 2340)
        val edgeConfirmed = parseVerifyResponse("""{"confirmed":true}""", edgeWin[0], edgeWin[1], edgeWin[2] - edgeWin[0], edgeWin[3] - edgeWin[1], 1080, 2340, origX = 40, origY = 1000)
        assertEquals(40 to 1000, edgeConfirmed)
        // target_hint must still pick an OCR-verified candidate for red-box crop recheck
        assertEquals(0, pickCandidateForHint(snapped, "提交"))
    }

    @Test
    fun needsOcrFallback_detectsChromeWebViewCanvasEvenWithFullToolbar() {
        val toolbarAndBlankWebView = listOf(
            ScreenNode("Web View", "FrameLayout", 540, 1205, clickable = false, isPassword = false, left = 0, top = 136, right = 1080, bottom = 2274),
            ScreenNode("Home", "ImageButton", 66, 213, clickable = true, isPassword = false, left = 0, top = 136, right = 132, bottom = 290),
            ScreenNode("URL", "EditText", 435, 213, clickable = true, isPassword = false, left = 220, top = 144, right = 651, bottom = 282),
            ScreenNode("New tab", "ImageButton", 744, 213, clickable = true, isPassword = false, left = 673, top = 136, right = 816, bottom = 290),
            ScreenNode("Switch", "ImageButton", 882, 213, clickable = true, isPassword = false, left = 816, top = 136, right = 948, bottom = 290),
            ScreenNode("More", "ImageButton", 1014, 213, clickable = true, isPassword = false, left = 948, top = 136, right = 1080, bottom = 290),
        )
        assertTrue(OcrSpatialMerger.needsOcrFallback(toolbarAndBlankWebView, screenH = 2340))

        val settingsStyle = listOf(
            ScreenNode("设置", "TextView", 200, 220, clickable = false, isPassword = false, left = 40, top = 180, right = 400, bottom = 260),
            ScreenNode("", "LinearLayout", 540, 680, clickable = true, isPassword = false, left = 0, top = 600, right = 1080, bottom = 760),
            ScreenNode("网络与互联网", "TextView", 400, 680, clickable = false, isPassword = false, left = 40, top = 620, right = 1000, bottom = 740),
            ScreenNode("", "LinearLayout", 540, 860, clickable = true, isPassword = false, left = 0, top = 780, right = 1080, bottom = 940),
            ScreenNode("已连接的设备", "TextView", 400, 860, clickable = false, isPassword = false, left = 40, top = 800, right = 1000, bottom = 920),
            ScreenNode("", "LinearLayout", 540, 1040, clickable = true, isPassword = false, left = 0, top = 960, right = 1080, bottom = 1120),
            ScreenNode("应用", "TextView", 400, 1040, clickable = false, isPassword = false, left = 40, top = 980, right = 1000, bottom = 1100),
            ScreenNode("", "LinearLayout", 540, 1220, clickable = true, isPassword = false, left = 0, top = 1140, right = 1080, bottom = 1300),
            ScreenNode("通知", "TextView", 400, 1220, clickable = false, isPassword = false, left = 40, top = 1160, right = 1000, bottom = 1280),
        )
        assertFalse(OcrSpatialMerger.needsOcrFallback(settingsStyle, screenH = 2340))
    }

    @Test
    fun ocrSummarySufficient_requiresNonEmptyOcrAndContentBandOnFullScreen() {
        val a11yOnly = listOf(
            ScreenNode("Home", "ImageButton", 66, 213, true, false),
            ScreenNode("Tabs", "ImageButton", 882, 213, true, false),
            ScreenNode("More", "ImageButton", 1014, 213, true, false),
        )
        assertFalse(OcrSpatialMerger.ocrSummarySufficient(a11yOnly, emptyList()))
        assertTrue(OcrSpatialMerger.ocrSummarySufficient(a11yOnly, listOf(OcrTextLine("立即预约", 100, 400, 300, 450))))
        // Full-screen check: toolbar-only OCR lines must escalate to route=vision when middle content band stays empty
        assertFalse(OcrSpatialMerger.ocrSummarySufficient(a11yOnly, listOf(OcrTextLine("Tabs", 850, 200, 910, 230)), screenH = 2340))
    }

    @Test
    fun secureScreenJson_requestsHumanTakeover() {
        val out = OcrSpatialMerger.secureScreenJson("com.bank.demo", "FLAG_SECURE")
        assertTrue(out.contains("\"secure_screen\":true"))
        assertTrue(out.contains("\"requires_human_takeover\":true"))
        assertTrue(out.contains("com.bank.demo"))
    }
}
