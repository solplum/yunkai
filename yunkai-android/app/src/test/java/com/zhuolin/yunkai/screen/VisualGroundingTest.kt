package com.zhuolin.yunkai.screen

import com.zhuolin.yunkai.service.screen.extractElements
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class VisualGroundingTest {
    @Test fun centerCoordinatesAreScaledWithoutAddingHalfTheSize() {
        val raw = """页面[{"type":"按钮","text":"搜索","x":100,"y":200,"w":80,"h":40}]"""
        val item = extractElements(raw, 540, 960, 1080, 1920)!!.items.single()
        assertEquals(200, item.x)
        assertEquals(400, item.y)
    }

    @Test fun pasteMenuUsesSameCenterCoordinatesWithNonUniformScaling() {
        val raw = """[{"text":"粘贴","x":120.5,"y":40,"w":60,"h":20}]"""
        val item = extractElements(raw, 640, 360, 1280, 1080)!!.items.single()
        assertEquals("粘贴", item.text)
        assertEquals(241, item.x)
        assertEquals(120, item.y)
    }

    @Test fun outOfBoundsAndInvalidCoordinatesAreNotOfferedAsTapTargets() {
        val raw = """[{"x":-1,"y":10},{"x":540,"y":10},{"x":10,"y":960},
            {"x":"NaN","y":10},{"x":539,"y":959}]"""
        val items = extractElements(raw, 540, 960, 1080, 1920)!!.items
        assertEquals(1, items.size)
        assertEquals(1078, items.single().x)
        assertEquals(1918, items.single().y)
        assertNull(extractElements("""[{"x":-1,"y":10}]""", 540, 960, 1080, 1920))
        assertNull(extractElements("[]", 0, 960, 1080, 1920))
    }
}
