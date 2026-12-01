package com.zhuolin.yunkai.service.screen

// 视觉接地解析：从视觉模型输出里抠 JSON 元素数组，坐标按 缩放图→物理 比例换算
// x、y 已是缩放图中的元素中心点。
// 返回 null = 没抠到合法数组（调用方退回散文转述）。
internal data class GroundedElement(val type: String, val text: String, val x: Int, val y: Int)
internal data class GroundedPage(val pageSummary: String, val items: List<GroundedElement>)

internal fun extractElements(
    raw: String, scaledW: Int, scaledH: Int, physicalW: Int, physicalH: Int,
): GroundedPage? {
    if (scaledW <= 0 || scaledH <= 0 || physicalW <= 0 || physicalH <= 0) return null
    val arrStart = raw.indexOf('[')
    if (arrStart < 0) return null
    val arrEnd = raw.lastIndexOf(']')
    if (arrEnd <= arrStart) return null
    val arr = try {
        kotlinx.serialization.json.Json.parseToJsonElement(raw.substring(arrStart, arrEnd + 1))
            as? kotlinx.serialization.json.JsonArray ?: return null
    } catch (_: Exception) {
        return null
    }
    fun prim(v: kotlinx.serialization.json.JsonElement?): String? =
        (v as? kotlinx.serialization.json.JsonPrimitive)?.content
    fun num(v: kotlinx.serialization.json.JsonElement?): Double? =
        (v as? kotlinx.serialization.json.JsonPrimitive)?.content?.toDoubleOrNull()
    val items = arr.mapNotNull { el ->
        val o = el as? kotlinx.serialization.json.JsonObject ?: return@mapNotNull null
        val cx = num(o["x"]) ?: return@mapNotNull null
        val cy = num(o["y"]) ?: return@mapNotNull null
        if (!cx.isFinite() || !cy.isFinite() || cx < 0 || cy < 0 ||
            cx >= scaledW || cy >= scaledH) return@mapNotNull null
        GroundedElement(
            type = prim(o["type"]) ?: "元素",
            text = (prim(o["text"]) ?: "").take(40),
            x = (cx * physicalW / scaledW).toInt(),
            y = (cy * physicalH / scaledH).toInt(),
        )
    }
    if (items.isEmpty()) return null
    return GroundedPage(raw.substringBefore('[').trim().take(150), items)
}

