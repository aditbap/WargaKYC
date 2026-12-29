import Foundation

public enum QualityEvaluatorError: Error, Sendable {
    case invalidDimensions(Int, Int)
    case invalidChannels(Int)
    case bufferTooSmall(expected: Int, actual: Int)
}

/// Local frame quality assessment matching `crates/ekyc-imaging/src/quality.rs` and
/// `crates/ekyc-core-ffi/src/quality.rs`.
public enum QualityEvaluator {
    private static let glareLumaThreshold: Float = 250.0

    public static func computeMetricsFallback(
        pixels: Data,
        width: Int,
        height: Int,
        channels: Int = 3
    ) throws -> QualityMetrics {
        guard width > 0, height > 0 else {
            throw QualityEvaluatorError.invalidDimensions(width, height)
        }
        guard channels == 3 || channels == 4 else {
            throw QualityEvaluatorError.invalidChannels(channels)
        }
        let totalPixels = width * height
        let expectedLen = totalPixels * channels
        guard pixels.count >= expectedLen else {
            throw QualityEvaluatorError.bufferTooSmall(expected: expectedLen, actual: pixels.count)
        }

        let bytes = [UInt8](pixels)
        var luma = [Float](repeating: 0, count: totalPixels)
        var lumaSum: Double = 0
        var glareCount = 0

        for i in 0..<totalPixels {
            let offset = i * channels
            let r = Float(bytes[offset])
            let g = Float(bytes[offset + 1])
            let b = Float(bytes[offset + 2])
            let y = 0.299 * r + 0.587 * g + 0.114 * b
            luma[i] = y
            lumaSum += Double(y)
            if y >= glareLumaThreshold {
                glareCount += 1
            }
        }

        let meanLuminance = Float(lumaSum / Double(totalPixels))
        let glareRatio = Float(Double(glareCount) / Double(totalPixels))

        if width < 3 || height < 3 {
            return QualityMetrics(blurLaplacianVar: 0, glareRatio: glareRatio, meanLuminance: meanLuminance)
        }

        let interiorCount = (width - 2) * (height - 2)
        var responses = [Double]()
        responses.reserveCapacity(interiorCount)
        var lapSum: Double = 0

        for row in 1..<(height - 1) {
            let rowAbove = (row - 1) * width
            let rowCur = row * width
            let rowBelow = (row + 1) * width
            for col in 1..<(width - 1) {
                let center = Double(luma[rowCur + col])
                let up = Double(luma[rowAbove + col])
                let down = Double(luma[rowBelow + col])
                let left = Double(luma[rowCur + col - 1])
                let right = Double(luma[rowCur + col + 1])
                let resp = up + down + left + right - 4.0 * center
                responses.append(resp)
                lapSum += resp
            }
        }

        let lapMean = lapSum / Double(interiorCount)
        var varSum: Double = 0
        for v in responses {
            let d = v - lapMean
            varSum += d * d
        }
        let variance = Float(max(0.0, varSum / Double(interiorCount)))
        return QualityMetrics(blurLaplacianVar: variance, glareRatio: glareRatio, meanLuminance: meanLuminance)
    }

    public static func evaluateFrame(
        pixels: Data,
        width: Int,
        height: Int,
        thresholds: QualityThresholds = .defaultDocument,
        channels: Int = 3,
        nativeBridge: NativeCoreBridge? = nil,
        sourceWidth: Int? = nil,
        sourceHeight: Int? = nil
    ) throws -> QualityAssessment {
        let srcW = sourceWidth ?? width
        let srcH = sourceHeight ?? height
        let metrics: QualityMetrics
        let source: String

        if let bridge = nativeBridge {
            metrics = try bridge.computeQualityMetrics(pixels: pixels, width: width, height: height, channels: channels)
            source = "uniffi"
        } else {
            metrics = try computeMetricsFallback(pixels: pixels, width: width, height: height, channels: channels)
            source = "swift"
        }

        var issues = [LocalQualityIssue]()
        if srcW < thresholds.minWidth || srcH < thresholds.minHeight {
            issues.append(.tooSmall)
        }
        if metrics.meanLuminance < thresholds.minMeanLuminance {
            issues.append(.tooDark)
        } else if metrics.meanLuminance > thresholds.maxMeanLuminance {
            issues.append(.tooBright)
        }
        if metrics.glareRatio > thresholds.maxGlareRatio {
            issues.append(.glare)
        }
        if metrics.blurLaplacianVar < thresholds.minBlurLaplacianVar {
            issues.append(.blur)
        }

        return QualityAssessment(ok: issues.isEmpty, metrics: metrics, issues: issues, source: source)
    }
}
