package com.azx8788.opencode.mini

import android.graphics.BitmapFactory
import android.graphics.Color
import android.graphics.PorterDuff
import android.graphics.Rect
import android.os.Build
import android.os.CancellationSignal
import android.view.ScrollCaptureCallback
import android.view.ScrollCaptureSession
import android.view.View
import android.view.ViewGroup
import androidx.annotation.RequiresApi
import io.flutter.embedding.android.FlutterView
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.util.function.Consumer

/** Explicit Android scroll-capture target for the Flutter chat viewport. */
@RequiresApi(Build.VERSION_CODES.S)
internal class ChatScrollCapture(private val view: FlutterView, messenger: BinaryMessenger) : ScrollCaptureCallback {
    private val channel = MethodChannel(messenger, "oc/scroll_capture")
    private var generation = 0

    init { view.setScrollCaptureCallback(this) }

    override fun onScrollCaptureSearch(signal: CancellationSignal, onReady: Consumer<Rect>) {
        channel.invokeMethod("search", null, reply { value ->
            if (signal.isCanceled) return@reply
            val map = value as? Map<*, *>
            if (map == null) { onReady.accept(Rect()); return@reply }
            val screen = IntArray(2).also(view::getLocationOnScreen)
            val bounds = Rect(
                number(map, "left") - screen[0],
                number(map, "top") - screen[1],
                number(map, "right") - screen[0],
                number(map, "bottom") - screen[1],
            )
            onReady.accept(if (bounds.width() > 0 && bounds.height() > 0) bounds else Rect())
        })
    }

    override fun onScrollCaptureStart(session: ScrollCaptureSession, signal: CancellationSignal, onReady: Runnable) {
        generation++
        channel.invokeMethod("start", null, reply { if (!signal.isCanceled) onReady.run() })
    }

    override fun onScrollCaptureImageRequest(session: ScrollCaptureSession, signal: CancellationSignal,
        captureArea: Rect, onComplete: Consumer<Rect>) {
        val epoch = generation
        val request = Rect(captureArea)
        channel.invokeMethod("capture", mapOf("top" to request.top, "bottom" to request.bottom), reply { value ->
            if (signal.isCanceled || epoch != generation) return@reply
            val map = value as? Map<*, *>
            val png = map?.get("png") as? ByteArray
            if (map == null || png == null) { onComplete.accept(Rect()); return@reply }
            val bitmap = BitmapFactory.decodeByteArray(png, 0, png.size)
            if (bitmap == null) { onComplete.accept(Rect()); return@reply }
            try {
                val width = minOf(number(map, "width"), bitmap.width)
                val top = number(map, "top")
                val bottom = number(map, "bottom")
                val sourceTop = number(map, "sourceTop")
                val source = Rect(0, sourceTop, width, sourceTop + bottom - top)
                if (source.isEmpty || source.top < 0 || source.bottom > bitmap.height) {
                    onComplete.accept(Rect())
                } else {
                    val canvas = session.surface.lockCanvas(null)
                    try {
                        canvas.drawColor(Color.TRANSPARENT, PorterDuff.Mode.CLEAR)
                        canvas.drawBitmap(bitmap, source, Rect(0, 0, source.width(), source.height()), null)
                    } finally { session.surface.unlockCanvasAndPost(canvas) }
                    onComplete.accept(Rect(0, top, width, bottom))
                }
            } catch (_: RuntimeException) { onComplete.accept(Rect()) }
            finally { bitmap.recycle() }
        })
    }

    override fun onScrollCaptureEnd(onReady: Runnable) {
        generation++
        channel.invokeMethod("end", null, reply { onReady.run() })
    }

    fun dispose() {
        generation++
        view.setScrollCaptureCallback(null)
        channel.invokeMethod("end", null)
    }

    private fun reply(done: (Any?) -> Unit) = object : MethodChannel.Result {
        override fun success(result: Any?) = done(result)
        override fun error(code: String, message: String?, details: Any?) = done(null)
        override fun notImplemented() = done(null)
    }

    companion object {
        private fun number(map: Map<*, *>, key: String) = (map[key] as? Number)?.toInt() ?: 0
        fun find(view: View): FlutterView? {
            if (view is FlutterView) return view
            if (view is ViewGroup) for (index in 0 until view.childCount) {
                find(view.getChildAt(index))?.let { return it }
            }
            return null
        }
    }
}
