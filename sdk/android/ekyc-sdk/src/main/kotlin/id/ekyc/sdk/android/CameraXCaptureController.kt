package id.ekyc.sdk.android

import android.content.Context
import androidx.camera.core.CameraSelector
import androidx.camera.core.ImageAnalysis
import androidx.camera.core.ImageCapture
import androidx.camera.core.ImageCaptureException
import androidx.camera.core.ImageProxy
import androidx.camera.core.Preview
import androidx.camera.lifecycle.ProcessCameraProvider
import androidx.camera.view.PreviewView
import androidx.core.content.ContextCompat
import androidx.lifecycle.LifecycleOwner
import id.ekyc.sdk.core.CameraSignals
import id.ekyc.sdk.core.NativeCoreBridge
import id.ekyc.sdk.core.QualityAssessment
import id.ekyc.sdk.core.QualityEvaluator
import id.ekyc.sdk.core.QualityThresholds
import java.io.ByteArrayOutputStream
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors

/**
 * Manages CameraX Preview, real-time YUV->RGB frame quality analysis, camera lens
 * switching, and JPEG capture for KTP document and active liveness selfie frames.
 */
class CameraXCaptureController(
    private val context: Context,
    private val lifecycleOwner: LifecycleOwner,
    private val previewView: PreviewView,
    private val nativeBridge: NativeCoreBridge? = null,
) {
    private val analysisExecutor: ExecutorService = Executors.newSingleThreadExecutor()
    private var cameraProvider: ProcessCameraProvider? = null
    private var imageCapture: ImageCapture? = null
    private var lensFacing: Int = CameraSelector.LENS_FACING_BACK
    private var activeThresholds: QualityThresholds = QualityThresholds.DEFAULT_DOCUMENT
    private var onQuality: ((QualityAssessment) -> Unit)? = null
    @Volatile
    private var lastQualityCheckMs: Long = 0L

    fun start(
        useFrontCamera: Boolean,
        thresholds: QualityThresholds,
        onQualityUpdate: (QualityAssessment) -> Unit,
        onError: (Throwable) -> Unit,
    ) {
        lensFacing = if (useFrontCamera) {
            CameraSelector.LENS_FACING_FRONT
        } else {
            CameraSelector.LENS_FACING_BACK
        }
        activeThresholds = thresholds
        onQuality = onQualityUpdate

        val future = ProcessCameraProvider.getInstance(context)
        future.addListener({
            runCatching {
                cameraProvider = future.get()
                bindUseCases()
            }.onFailure(onError)
        }, ContextCompat.getMainExecutor(context))
    }

    fun switchCamera(onError: (Throwable) -> Unit) {
        lensFacing = if (lensFacing == CameraSelector.LENS_FACING_FRONT) {
            CameraSelector.LENS_FACING_BACK
        } else {
            CameraSelector.LENS_FACING_FRONT
        }
        runCatching { bindUseCases() }.onFailure(onError)
    }

    fun currentCameraSignals(): CameraSignals = CameraSignals(
        label = if (lensFacing == CameraSelector.LENS_FACING_FRONT) "Front Camera" else "Back Camera",
        facing = if (lensFacing == CameraSelector.LENS_FACING_FRONT) "user" else "environment",
    )

    fun captureJpeg(
        onCaptured: (ByteArray) -> Unit,
        onError: (Throwable) -> Unit,
    ) {
        val capture = imageCapture ?: run {
            onError(IllegalStateException("Camera is not ready"))
            return
        }
        val output = ByteArrayOutputStream()
        val options = ImageCapture.OutputFileOptions.Builder(output).build()
        capture.takePicture(
            options,
            ContextCompat.getMainExecutor(context),
            object : ImageCapture.OnImageSavedCallback {
                override fun onImageSaved(outputFileResults: ImageCapture.OutputFileResults) {
                    onCaptured(output.toByteArray())
                }

                override fun onError(exception: ImageCaptureException) {
                    onError(exception)
                }
            },
        )
    }

    fun stop() {
        cameraProvider?.unbindAll()
        analysisExecutor.shutdown()
    }

    private fun bindUseCases() {
        val provider = cameraProvider ?: return
        val selector = CameraSelector.Builder().requireLensFacing(lensFacing).build()
        val preview = Preview.Builder().build().also {
            it.surfaceProvider = previewView.surfaceProvider
        }
        val capture = ImageCapture.Builder()
            .setCaptureMode(ImageCapture.CAPTURE_MODE_MINIMIZE_LATENCY)
            .build()
        imageCapture = capture

        val analysis = ImageAnalysis.Builder()
            .setBackpressureStrategy(ImageAnalysis.STRATEGY_KEEP_ONLY_LATEST)
            .build()
            .also {
                it.setAnalyzer(analysisExecutor) { proxy -> analyzeFrame(proxy) }
            }

        provider.unbindAll()
        provider.bindToLifecycle(lifecycleOwner, selector, preview, capture, analysis)
    }

    private fun analyzeFrame(proxy: ImageProxy) {
        try {
            val now = System.currentTimeMillis()
            if (now - lastQualityCheckMs < 250L) return
            lastQualityCheckMs = now

            val rgb = yuv420ToSampledRgb(proxy, maxDim = 240) ?: return
            val assessment = QualityEvaluator.evaluateFrame(
                pixels = rgb.bytes,
                width = rgb.width,
                height = rgb.height,
                thresholds = activeThresholds,
                channels = 3,
                nativeBridge = nativeBridge,
                sourceWidth = proxy.width,
                sourceHeight = proxy.height,
            )
            onQuality?.invoke(assessment)
        } finally {
            proxy.close()
        }
    }

    private data class SampledRgb(val bytes: ByteArray, val width: Int, val height: Int)

    private fun yuv420ToSampledRgb(proxy: ImageProxy, maxDim: Int): SampledRgb? {
        if (proxy.planes.size < 3 || proxy.width <= 0 || proxy.height <= 0) return null
        val step = maxOf(1, maxOf(proxy.width, proxy.height) / maxDim)
        val outW = proxy.width / step
        val outH = proxy.height / step
        if (outW < 3 || outH < 3) return null

        val yPlane = proxy.planes[0]
        val uPlane = proxy.planes[1]
        val vPlane = proxy.planes[2]
        val yBuf = yPlane.buffer
        val uBuf = uPlane.buffer
        val vBuf = vPlane.buffer

        val out = ByteArray(outW * outH * 3)
        var dst = 0
        for (row in 0 until outH) {
            val srcY = row * step
            val uvRow = srcY / 2
            for (col in 0 until outW) {
                val srcX = col * step
                val uvCol = srcX / 2
                val yIdx = srcY * yPlane.rowStride + srcX * yPlane.pixelStride
                val uIdx = uvRow * uPlane.rowStride + uvCol * uPlane.pixelStride
                val vIdx = uvRow * vPlane.rowStride + uvCol * vPlane.pixelStride

                val y = (yBuf.get(yIdx).toInt() and 0xFF).toFloat()
                val u = (uBuf.get(uIdx).toInt() and 0xFF) - 128f
                val v = (vBuf.get(vIdx).toInt() and 0xFF) - 128f

                val r = (y + 1.402f * v).toInt().coerceIn(0, 255)
                val g = (y - 0.344136f * u - 0.714136f * v).toInt().coerceIn(0, 255)
                val b = (y + 1.772f * u).toInt().coerceIn(0, 255)
                out[dst++] = r.toByte()
                out[dst++] = g.toByte()
                out[dst++] = b.toByte()
            }
        }
        return SampledRgb(out, outW, outH)
    }
}
