package com.zhuolin.yunkai.screen

import com.zhuolin.yunkai.service.screen.WriteAction
import com.zhuolin.yunkai.service.screen.validate
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

// 写操作动作模型单测（M2a）：解析 / 缺省与钳制 / 非法输入收敛 / 越界校验
class WriteActionTest {

    // ── 解析 ──
    @Test fun parse_tap() {
        assertEquals(WriteAction.Tap(100, 200), WriteAction.fromJson("""{"type":"tap","x":100,"y":200}"""))
    }

    @Test fun parse_swipe_durDefaultAndCoerce() {
        assertEquals(
            WriteAction.Swipe(1, 2, 3, 4, 400),
            WriteAction.fromJson("""{"type":"swipe","x1":1,"y1":2,"x2":3,"y2":4}"""),
        )
        assertEquals(
            WriteAction.Swipe(1, 2, 3, 4, 5000),
            WriteAction.fromJson("""{"type":"swipe","x1":1,"y1":2,"x2":3,"y2":4,"durMs":5000}"""),
        )
        assertEquals(
            WriteAction.Swipe(1, 2, 3, 4, 200),
            WriteAction.fromJson("""{"type":"swipe","x1":1,"y1":2,"x2":3,"y2":4,"durMs":1}"""),
        )
    }

    @Test fun parse_input_emptyIsNull_andTruncatesTo200() {
        assertNull(WriteAction.fromJson("""{"type":"input","text":""}"""))
        val long = "字".repeat(201)
        val a = WriteAction.fromJson("""{"type":"input","text":"$long"}""")
        assertTrue(a is WriteAction.Input)
        assertEquals(200, (a as WriteAction.Input).text.length)
        assertEquals("字".repeat(200), a.text)
    }

    @Test fun parse_controlActions() {
        assertEquals(WriteAction.Back, WriteAction.fromJson("""{"type":"back"}"""))
        assertEquals(WriteAction.Home, WriteAction.fromJson("""{"type":"home"}"""))
        assertEquals(WriteAction.Finished, WriteAction.fromJson("""{"type":"finished"}"""))
    }

    // ── 非法输入收敛为 null ──
    @Test fun parse_unknownTypeIsNull() {
        assertNull(WriteAction.fromJson("""{"type":"shake"}"""))
        assertNull(WriteAction.fromJson("""{"x":1,"y":2}"""))
    }

    @Test fun parse_badJsonIsNull() {
        assertNull(WriteAction.fromJson("not-json"))
        assertNull(WriteAction.fromJson(""))
    }

    @Test fun parse_tapMissingCoordIsNull() {
        assertNull(WriteAction.fromJson("""{"type":"tap","x":100}"""))
        assertNull(WriteAction.fromJson("""{"type":"tap","x":"abc","y":200}"""))
    }

    // ── 校验 ──
    @Test fun validate_tapOutOfBounds() {
        val v = WriteAction.Tap(2000, 100).validate(1080, 2400)
        assertNotNull(v)
        assertTrue(v!!.contains("越界"))
    }

    @Test fun validate_tapInBounds() {
        assertNull(WriteAction.Tap(100, 100).validate(1080, 2400))
    }

    @Test fun validate_emptyInput() {
        assertEquals("input 文本为空", WriteAction.Input("").validate(1080, 2400))
        assertNull(WriteAction.Input("hi").validate(1080, 2400))
    }

    @Test fun parse_and_validate_new_primitives_and_landscape_bounds() {
        assertEquals(
            WriteAction.LongPress(300, 500, 800),
            WriteAction.fromJson("""{"type":"long_press","x":300,"y":500}"""),
        )
        assertEquals(
            WriteAction.LongPress(300, 500, 1200),
            WriteAction.fromJson("""{"type":"long_press","x":300.4,"y":500.9,"durMs":1200}"""),
        )
        assertEquals(
            WriteAction.ImeAction("search"),
            WriteAction.fromJson("""{"type":"ime_action"}"""),
        )
        assertEquals(
            WriteAction.ImeAction("done"),
            WriteAction.fromJson("""{"type":"ime_action","action":"DONE"}"""),
        )
        assertEquals(
            WriteAction.Wait(1500),
            WriteAction.fromJson("""{"type":"wait","durMs":1500}"""),
        )
        assertEquals(
            WriteAction.Input("周杰伦", submit = true),
            WriteAction.fromJson("""{"type":"input","text":"周杰伦","submit":true}"""),
        )
        // Landscape game/video screen (2400x1080) accepts x=2000, y=900
        assertNull(WriteAction.Tap(2000, 900).validate(2400, 1080))
        assertNull(WriteAction.LongPress(2000, 900, 800).validate(2400, 1080))
        assertNotNull(WriteAction.LongPress(2500, 900, 800).validate(2400, 1080))
    }

    @Test fun autonomous_defaults_and_agent_prompt() {
        assertEquals("free", com.zhuolin.yunkai.store.ConfigStore.PRIVACY_GEAR_DEFAULT)
        assertEquals(50, com.zhuolin.yunkai.store.ConfigStore.MAX_STEPS_DEFAULT)
        assertTrue(com.zhuolin.yunkai.store.ConfigStore.MAX_STEPS_OPTIONS.contains(100))
        val defaultCfg = com.zhuolin.yunkai.model.AppConfig()
        assertEquals("free", defaultCfg.memoryGear)
        assertEquals(50, defaultCfg.maxSteps)
        assertEquals(com.zhuolin.yunkai.store.ConfigStore.CONFIRM_FULL, com.zhuolin.yunkai.store.ConfigStore.CONFIRM_MODE_DEFAULT)
        val sys = com.zhuolin.yunkai.service.AgentLoop.AGENT_SYSTEM
        assertTrue(sys.contains("放我喜欢的音乐"))
        assertTrue(sys.contains("replay_skill"))
        assertTrue(sys.contains("list_apps"))
        assertTrue(sys.contains("core_memory_append"))
        assertTrue(!sys.contains("暂时无法操作微信/QQ"))
    }

    @Test fun parse_and_match_replay_skeleton_steps() {
        val md = """
            ## 适用应用
            com.tencent.qqmusic

            ## 操作骨架
            1. [打开应用]
            2. [点击:我喜欢]（进入收藏）
            3. [等待]
            4. [点击:播放全部]
            5. [返回]

            ## 避坑经验
            暂无
        """.trimIndent()
        val steps = com.zhuolin.yunkai.service.screen.parseReplaySkeletonSteps(md)
        assertEquals(5, steps.size)
        assertEquals("打开应用", steps[0].verb)
        assertEquals("点击", steps[1].verb)
        assertEquals("我喜欢", steps[1].label)
        assertEquals("等待", steps[2].verb)
        assertEquals("播放全部", steps[3].label)
        assertEquals("返回", steps[4].verb)

        val nodes = listOf(
            com.zhuolin.yunkai.service.screen.ScreenNode("首页", "TextView", 100, 200, clickable = false, isPassword = false),
            com.zhuolin.yunkai.service.screen.ScreenNode("我喜欢 128首", "Button", 300, 500, clickable = true, isPassword = false),
            com.zhuolin.yunkai.service.screen.ScreenNode("我喜欢", "TextView", 300, 600, clickable = false, isPassword = false),
        )
        val matched = com.zhuolin.yunkai.service.screen.matchNodeForReplayLabel(nodes, "我喜欢")
        assertNotNull(matched)
        assertEquals(300, matched!!.cx)
        assertEquals(600, matched.cy)
        val fuzzy = com.zhuolin.yunkai.service.screen.matchNodeForReplayLabel(nodes, "128首")
        assertNotNull(fuzzy)
        assertEquals(500, fuzzy!!.cy)
        assertNull(com.zhuolin.yunkai.service.screen.matchNodeForReplayLabel(nodes, "不存在"))
    }
}
