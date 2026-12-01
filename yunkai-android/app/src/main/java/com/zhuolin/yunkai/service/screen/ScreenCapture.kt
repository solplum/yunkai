package com.zhuolin.yunkai.service.screen

import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Rect
import android.util.Base64
import java.io.ByteArrayOutputStream

// Screenshot encoding, structured capture result (with FLAG_SECURE detection), and red-box crop helper.
sealed interface ScreenCaptureResult {
    data class Ok(val bitmap: Bitmap) : ScreenCaptureResult
    data class SecureBlocked(val reason: String) : ScreenCaptureResult
    data class Failed(val errorCode: Int, val reason: String) : ScreenCaptureResult
}

object ScreenCapture {
    data class Encoded(val b64: String, val scaledW: Int, val scaledH: Int)
    data class CroppedBox(
        val encoded: Encoded,
        val cropLeft: Int,
        val cropTop: Int,
        val cropW: Int,
        val cropH: Int,
    )

    fun toBase64(bmp: Bitmap, maxEdge: Int = 1280): String = encode(bmp, maxEdge).b64

    fun encode(bmp: Bitmap, maxEdge: Int = 1280): Encoded {
        val long = maxOf(bmp.width, bmp.height)
        val scaled = if (long <= maxEdge) bmp else run {
            val r = maxEdge.toFloat() / long
            Bitmap.createScaledBitmap(
                bmp,
                (bmp.width * r).toInt().coerceAtLeast(1),
                (bmp.height * r).toInt().coerceAtLeast(1),
                true,
            )
        }
        val out = ByteArrayOutputStream()
        return try {
            scaled.compress(Bitmap.CompressFormat.JPEG, 85, out)
            val b64 = Base64.encodeToString(out.toByteArray(), Base64.NO_WRAP)
            Encoded(b64, scaled.width, scaled.height)
        } finally {
            if (scaled !== bmp && !scaled.isRecycled) scaled.recycle()
        }
    }

    fun redactRects(bmp: Bitmap, rects: List<Rect>): Bitmap {
        if (rects.isEmpty() || bmp.isRecycled) return bmp
        val copy = bmp.copy(Bitmap.Config.ARGB_8888, true) ?: return bmp
        val canvas = Canvas(copy)
        val paint = Paint().apply {
            color = Color.BLACK
            style = Paint.Style.FILL
        }
        for (r in rects) {
            if (r.width() > 0 && r.height() > 0) {
                canvas.drawRect(r, paint)
            }
        }
        return copy
    }

    // Crop a padded region around candidate (cx, cy) and draw a red box + center crosshair for VLM verification.
    fun cropWithRedBox(bmp: Bitmap, cx: Int, cy: Int, w: Int, h: Int): CroppedBox? {
        if (bmp.isRecycled || bmp.width <= 1 || bmp.height <= 1) return null
        val win = computeCropWindow(cx, cy, w, h, bmp.width, bmp.height)
        val left = win[0]
        val top = win[1]
        val cw = (win[2] - left).coerceAtLeast(1)
        val ch = (win[3] - top).coerceAtLeast(1)
        val sub = Bitmap.createBitmap(bmp, left, top, cw, ch)
        val annotated = try {
            sub.copy(Bitmap.Config.ARGB_8888, true)
        } finally {
            if (sub !== bmp && !sub.isRecycled) sub.recycle()
        } ?: return null
        return try {
            val canvas = Canvas(annotated)
            val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
                color = Color.RED
                style = Paint.Style.STROKE
                strokeWidth = 4f
            }
            val bw = if (w > 12) w else 80
            val bh = if (h > 12) h else 48
            val rx = (cx - left).toFloat()
            val ry = (cy - top).toFloat()
            canvas.drawRect(rx - bw / 2f, ry - bh / 2f, rx + bw / 2f, ry + bh / 2f, paint)
            canvas.drawLine(rx - 14f, ry, rx + 14f, ry, paint)
            canvas.drawLine(rx, ry - 14f, rx, ry + 14f, paint)
            val enc = encode(annotated, maxEdge = maxOf(cw, ch))
            CroppedBox(enc, left, top, cw, ch)
        } finally {
            if (!annotated.isRecycled) annotated.recycle()
        }
    }
}
