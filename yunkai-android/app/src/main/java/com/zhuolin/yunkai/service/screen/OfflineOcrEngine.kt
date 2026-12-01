package com.zhuolin.yunkai.service.screen

import android.graphics.Bitmap
import android.util.Log
import com.google.android.gms.tasks.Task
import com.google.mlkit.vision.common.InputImage
import com.google.mlkit.vision.text.Text
import com.google.mlkit.vision.text.TextRecognition
import com.google.mlkit.vision.text.TextRecognizer
import com.google.mlkit.vision.text.chinese.ChineseTextRecognizerOptions
import com.google.mlkit.vision.text.latin.TextRecognizerOptions
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withTimeoutOrNull
import java.util.Collections
import java.util.concurrent.atomic.AtomicInteger
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException

// Bundled offline ML Kit text recognition (Chinese + Latin in one model, no GMS dependency).
// Caller retains ownership of the input Bitmap; recognizeCrop owns and recycles its temporary crop.
internal object OfflineOcrEngine {
    private const val TAG = "yunkai-ocr"
    private const val COLD_OCR_TIMEOUT_MS = 18_000L
    private const val WARM_OCR_TIMEOUT_MS = 4_500L
    @Volatile
    private var warmedUp = false

    private val chinese: TextRecognizer by lazy {
        TextRecognition.getClient(ChineseTextRecognizerOptions.Builder().build())
    }

    suspend fun recognize(bitmap: Bitmap): List<OcrTextLine> {
        if (bitmap.isRecycled || bitmap.width <= 0 || bitmap.height <= 0) return emptyList()
        // Dedicated immutable copy owned by ML Kit callbacks so timeout/cancellation never recycles under native readers.
        val ownedBitmap = bitmap.copy(Bitmap.Config.ARGB_8888, false) ?: return emptyList()
        val timeoutMs = if (warmedUp) WARM_OCR_TIMEOUT_MS else COLD_OCR_TIMEOUT_MS
        return try {
            val raw = withTimeoutOrNull(timeoutMs) { runBoth(ownedBitmap) }
            if (raw == null) {
                Log.w(TAG, "offline OCR timed out after ${timeoutMs}ms")
                emptyList()
            } else {
                warmedUp = true
                val merged = OcrSpatialMerger.dedupeOcrLines(raw)
                Log.i(TAG, "offline OCR ok: raw=${raw.size} merged=${merged.size}")
                merged
            }
        } catch (ce: CancellationException) {
            throw ce
        } catch (e: Exception) {
            Log.w(TAG, "offline OCR failed: ${e.message}")
            emptyList()
        }
    }

    suspend fun recognizeCrop(
        bitmap: Bitmap,
        left: Int,
        top: Int,
        right: Int,
        bottom: Int,
        padPx: Int = 24,
    ): List<OcrTextLine> {
        if (bitmap.isRecycled || bitmap.width <= 1 || bitmap.height <= 1) return emptyList()
        val cl = (left - padPx).coerceIn(0, bitmap.width - 1)
        val ct = (top - padPx).coerceIn(0, bitmap.height - 1)
        val cr = (right + padPx).coerceIn(cl + 1, bitmap.width)
        val cb = (bottom + padPx).coerceIn(ct + 1, bitmap.height)
        val cw = cr - cl
        val ch = cb - ct
        if (cw <= 1 || ch <= 1) return emptyList()
        val crop = Bitmap.createBitmap(bitmap, cl, ct, cw, ch)
        return try {
            recognize(crop).map { line ->
                line.copy(
                    left = line.left + cl,
                    top = line.top + ct,
                    right = line.right + cl,
                    bottom = line.bottom + ct,
                )
            }
        } finally {
            if (crop !== bitmap && !crop.isRecycled) crop.recycle()
        }
    }

    private suspend fun runBoth(bitmap: Bitmap): List<OcrTextLine> {
        val recognizers = listOf(chinese)
        val image = InputImage.fromBitmap(bitmap, 0)
        return suspendCancellableCoroutine { cont ->
            val remaining = AtomicInteger(recognizers.size)
            val succeeded = AtomicInteger(0)
            val lines = Collections.synchronizedList(mutableListOf<OcrTextLine>())

            fun finish(result: Text?) {
                if (result != null) {
                    succeeded.incrementAndGet()
                    for (block in result.textBlocks) {
                        for (line in block.lines) {
                            val box = line.boundingBox ?: continue
                            val txt = line.text.trim()
                            if (txt.isEmpty()) continue
                            lines += OcrTextLine(
                                text = txt,
                                left = box.left.coerceIn(0, bitmap.width),
                                top = box.top.coerceIn(0, bitmap.height),
                                right = box.right.coerceIn(0, bitmap.width),
                                bottom = box.bottom.coerceIn(0, bitmap.height),
                                confidence = line.confidence.takeIf { it > 0f },
                            )
                        }
                    }
                }
                if (remaining.decrementAndGet() == 0) {
                    if (!bitmap.isRecycled) bitmap.recycle()
                    if (cont.isActive) {
                        if (succeeded.get() == 0) {
                            cont.resumeWithException(IllegalStateException("both ML Kit recognizers failed"))
                        } else {
                            cont.resume(lines.toList())
                        }
                    }
                }
            }

            for (recognizer in recognizers) {
                try {
                    val task: Task<Text> = recognizer.process(image)
                    task.addOnCompleteListener { done ->
                        if (!done.isSuccessful) {
                            Log.w(TAG, "recognizer error: ${done.exception?.message}")
                        }
                        finish(if (done.isSuccessful) done.result else null)
                    }
                } catch (e: Exception) {
                    Log.w(TAG, "recognizer dispatch error: ${e.message}")
                    finish(null)
                }
            }
        }
    }
}
