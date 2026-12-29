package id.ekyc.sdk.android

import android.content.Context
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Path
import android.graphics.RectF
import android.util.AttributeSet
import android.view.View

/**
 * Draws a translucent framing mask for either an ID-1 KTP card (85.6:53.98)
 * or a portrait face oval during active liveness capture.
 */
class EkycOverlayView @JvmOverloads constructor(
    context: Context,
    attrs: AttributeSet? = null,
) : View(context, attrs) {
    enum class Mode { DOCUMENT, SELFIE }

    private var mode: Mode = Mode.DOCUMENT
    private val maskPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        color = Color.argb(140, 0, 0, 0)
        style = Paint.Style.FILL
    }
    private val strokePaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        color = Color.WHITE
        style = Paint.Style.STROKE
        strokeWidth = 6f
    }
    private val cutoutPath = Path()
    private val frameRect = RectF()

    fun setMode(newMode: Mode) {
        mode = newMode
        contentDescription = when (newMode) {
            Mode.DOCUMENT -> "KTP card framing guide"
            Mode.SELFIE -> "Face framing oval"
        }
        invalidate()
    }

    fun setQualityReady(ready: Boolean) {
        strokePaint.color = if (ready) Color.rgb(34, 197, 94) else Color.WHITE
        invalidate()
    }

    override fun onDraw(canvas: Canvas) {
        super.onDraw(canvas)
        val w = width.toFloat()
        val h = height.toFloat()
        if (w <= 0f || h <= 0f) return

        cutoutPath.reset()
        cutoutPath.addRect(0f, 0f, w, h, Path.Direction.CW)
        cutoutPath.fillType = Path.FillType.EVEN_ODD

        if (mode == Mode.DOCUMENT) {
            val rectW = w * 0.86f
            val rectH = rectW / 1.585f
            val left = (w - rectW) / 2f
            val top = (h - rectH) / 2f
            frameRect.set(left, top, left + rectW, top + rectH)
            cutoutPath.addRoundRect(frameRect, 24f, 24f, Path.Direction.CCW)
            canvas.drawPath(cutoutPath, maskPaint)
            canvas.drawRoundRect(frameRect, 24f, 24f, strokePaint)
        } else {
            val ovalW = w * 0.64f
            val ovalH = ovalW * 1.28f
            val left = (w - ovalW) / 2f
            val top = (h - ovalH) / 2f
            frameRect.set(left, top, left + ovalW, top + ovalH)
            cutoutPath.addOval(frameRect, Path.Direction.CCW)
            canvas.drawPath(cutoutPath, maskPaint)
            canvas.drawOval(frameRect, strokePaint)
        }
    }
}
