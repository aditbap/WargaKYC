package id.ekyc.sdk.core

import kotlin.math.max

/**
 * Local frame quality assessment matching `crates/ekyc-imaging/src/quality.rs` and
 * `crates/ekyc-core-ffi/src/quality.rs`. Delegates to Rust UniFFI when a
 * [NativeCoreBridge] is provided and falls back to an identical pure-Kotlin loop otherwise.
 */
object QualityEvaluator {
    private const val GLARE_LUMA_THRESHOLD = 250.0f

    fun computeMetricsFallback(
        pixels: ByteArray,
        width: Int,
        height: Int,
        channels: Int = 3,
    ): QualityMetrics {
        require(width > 0 && height > 0) { "Invalid image dimensions: ${width}x$height" }
        require(channels == 3 || channels == 4) { "Unsupported channel count: $channels" }
        val totalPixels = width * height
        val expectedLen = totalPixels * channels
        require(pixels.size >= expectedLen) {
            "Pixel buffer too small: expected $expectedLen bytes, got ${pixels.size}"
        }

        val luma = FloatArray(totalPixels)
        var lumaSum = 0.0
        var glareCount = 0

        for (i in 0 until totalPixels) {
            val offset = i * channels
            val r = (pixels[offset].toInt() and 0xFF).toFloat()
            val g = (pixels[offset + 1].toInt() and 0xFF).toFloat()
            val b = (pixels[offset + 2].toInt() and 0xFF).toFloat()
            val y = 0.299f * r + 0.587f * g + 0.114f * b
            luma[i] = y
            lumaSum += y.toDouble()
            if (y >= GLARE_LUMA_THRESHOLD) {
                glareCount++
            }
        }

        val meanLuminance = (lumaSum / totalPixels.toDouble()).toFloat()
        val glareRatio = (glareCount.toDouble() / totalPixels.toDouble()).toFloat()

        if (width < 3 || height < 3) {
            return QualityMetrics(0f, glareRatio, meanLuminance)
        }

        val interiorCount = (width - 2) * (height - 2)
        val responses = DoubleArray(interiorCount)
        var lapSum = 0.0
        var rIdx = 0

        for (row in 1 until height - 1) {
            val rowAbove = (row - 1) * width
            val rowCur = row * width
            val rowBelow = (row + 1) * width
            for (col in 1 until width - 1) {
                val center = luma[rowCur + col].toDouble()
                val up = luma[rowAbove + col].toDouble()
                val down = luma[rowBelow + col].toDouble()
                val left = luma[rowCur + col - 1].toDouble()
                val right = luma[rowCur + col + 1].toDouble()
                val resp = up + down + left + right - 4.0 * center
                responses[rIdx++] = resp
                lapSum += resp
            }
        }

        val lapMean = lapSum / interiorCount.toDouble()
        var varSum = 0.0
        for (v in responses) {
            val d = v - lapMean
            varSum += d * d
        }
        val variance = max(0.0, varSum / interiorCount.toDouble()).toFloat()

        return QualityMetrics(variance, glareRatio, meanLuminance)
    }

    fun evaluateFrame(
        pixels: ByteArray,
        width: Int,
        height: Int,
        thresholds: QualityThresholds = QualityThresholds.DEFAULT_DOCUMENT,
        channels: Int = 3,
        nativeBridge: NativeCoreBridge? = null,
        sourceWidth: Int = width,
        sourceHeight: Int = height,
    ): QualityAssessment {
        val metrics: QualityMetrics
        val source: String
        if (nativeBridge != null) {
            metrics = nativeBridge.computeQualityMetrics(pixels, width, height, channels)
            source = "uniffi"
        } else {
            metrics = computeMetricsFallback(pixels, width, height, channels)
            source = "kotlin"
        }

        val issues = ArrayList<LocalQualityIssue>()
        if (sourceWidth < thresholds.minWidth || sourceHeight < thresholds.minHeight) {
            issues.add(LocalQualityIssue.TOO_SMALL)
        }
        if (metrics.meanLuminance < thresholds.minMeanLuminance) {
            issues.add(LocalQualityIssue.TOO_DARK)
        } else if (metrics.meanLuminance > thresholds.maxMeanLuminance) {
            issues.add(LocalQualityIssue.TOO_BRIGHT)
        }
        if (metrics.glareRatio > thresholds.maxGlareRatio) {
            issues.add(LocalQualityIssue.GLARE)
        }
        if (metrics.blurLaplacianVar < thresholds.minBlurLaplacianVar) {
            issues.add(LocalQualityIssue.BLUR)
        }

        return QualityAssessment(
            ok = issues.isEmpty(),
            metrics = metrics,
            issues = issues,
            source = source,
        )
    }
}
