package com.zhuolin.yunkai.service.screen.virtual

import android.graphics.Bitmap
import android.graphics.PixelFormat
import android.media.ImageReader
import android.os.Handler
import android.os.HandlerThread
import android.os.SystemClock
import android.util.Log
import kotlinx.coroutines.delay
import java.util.concurrent.atomic.AtomicLong

internal data class CapturedVirtualFrame(
    val seq: Long,
    val bitmap: Bitmap,
)

// Owns a VirtualDisplay backed by an ImageReader sharing device pixel dimensions (1:1 coordinates).
class VirtualDisplaySession(
    val shell: IVirtualScreenShell,
    val transport: ShellTransport,
    val generation: Long,
    val width: Int,
    val height: Int,
    val dpi: Int,
) {
    private val thread: HandlerThread
    private val handler: Handler
    private val reader: ImageReader
    private val frameLock = Any()
    private var fullFrame: Bitmap? = null
    private var hasFrame = false
    private val frameSeq = AtomicLong(0L)
    private val minRequiredSeq = AtomicLong(0L)
    private var lastProcessedAt = 0L
    private var pending = false

    @Volatile
    private var released = false

    val displayId: Int

    private val processLatestRunnable = Runnable {
        pending = false
        lastProcessedAt = SystemClock.uptimeMillis()
        acquireLatestFrame()
    }

    init {
        var startedThread: HandlerThread? = null
        var createdReader: ImageReader? = null
        var createdDisplayId = -1
        try {
            startedThread = HandlerThread("yunkai-vdisplay-$generation").apply { start() }
            val h = Handler(startedThread.looper)
            createdReader = ImageReader.newInstance(width, height, PixelFormat.RGBA_8888, 2)
            thread = startedThread
            handler = h
            reader = createdReader
            reader.setOnImageAvailableListener({ scheduleFrame() }, handler)
            createdDisplayId = shell.createDisplay(reader.surface, width, height, dpi)
            if (createdDisplayId <= 0) {
                throw IllegalStateException("createDisplay failed ($createdDisplayId)")
            }
            displayId = createdDisplayId
        } catch (t: Throwable) {
            released = true
            if (createdDisplayId > 0) {
                runCatching { shell.releaseDisplay(createdDisplayId) }
            }
            runCatching { createdReader?.close() }
            runCatching { startedThread?.quitSafely() }
            throw t
        }
    }

    private fun scheduleFrame() {
        if (pending || released) return
        pending = true
        val wait = lastProcessedAt + FRAME_INTERVAL_MS - SystemClock.uptimeMillis()
        if (wait > 0L) handler.postDelayed(processLatestRunnable, wait) else handler.post(processLatestRunnable)
    }

    private fun acquireLatestFrame() {
        if (released) return
        val image = runCatching { reader.acquireLatestImage() }.getOrNull() ?: return
        try {
            val plane = image.planes[0]
            val strideWidth = plane.rowStride / plane.pixelStride
            synchronized(frameLock) {
                var bmp = fullFrame
                if (bmp == null || bmp.width != strideWidth || bmp.height != height) {
                    bmp?.recycle()
                    bmp = Bitmap.createBitmap(strideWidth, height, Bitmap.Config.ARGB_8888)
                    fullFrame = bmp
                }
                bmp.copyPixelsFromBuffer(plane.buffer.rewind())
                hasFrame = true
                frameSeq.incrementAndGet()
            }
        } catch (t: Throwable) {
            Log.w(TAG, "acquireLatestFrame failed: ${t.message}")
        } finally {
            image.close()
        }
    }

    fun markTransition() {
        val cur = frameSeq.get()
        minRequiredSeq.updateAndGet { prev -> maxOf(prev, cur) }
    }

    fun isAlive(): Boolean = !released && runCatching { shell.asBinder().isBinderAlive }.getOrDefault(false)

    // Returns a cropped ARGB_8888 copy of the newest frame if seq > minSeq; caller recycles bitmap.
    internal fun latestFrameIfFresh(minSeq: Long = minRequiredSeq.get()): CapturedVirtualFrame? = synchronized(frameLock) {
        val bmp = fullFrame
        val seq = frameSeq.get()
        if (!hasFrame || bmp == null || bmp.isRecycled || seq <= minSeq) return null
        CapturedVirtualFrame(
            seq = seq,
            bitmap = Bitmap.createBitmap(bmp, 0, 0, width.coerceAtMost(bmp.width), height.coerceAtMost(bmp.height)),
        )
    }

    internal suspend fun waitForFreshFrame(
        minSeq: Long = minRequiredSeq.get(),
        timeoutMs: Long = 1_200L,
    ): CapturedVirtualFrame? {
        latestFrameIfFresh(minSeq)?.let { return it }
        val deadline = SystemClock.uptimeMillis() + timeoutMs
        while (!released && SystemClock.uptimeMillis() < deadline) {
            delay(50)
            latestFrameIfFresh(minSeq)?.let { return it }
        }
        return latestFrameIfFresh(minSeq)
    }

    fun release() {
        if (released) return
        released = true
        runCatching { shell.releaseDisplay(displayId) }
        closeLocal()
    }

    private fun closeLocal() {
        released = true
        handler.removeCallbacksAndMessages(null)
        handler.post {
            runCatching { reader.close() }
            synchronized(frameLock) {
                fullFrame?.takeIf { !it.isRecycled }?.recycle()
                fullFrame = null
                hasFrame = false
            }
        }
        thread.quitSafely()
    }

    private companion object {
        const val TAG = "yunkai-vdisplay"
        const val FRAME_INTERVAL_MS = 100L
    }
}
