import Foundation

public enum Workflow: String, Codable, Sendable, CaseIterable {
    case ktpSelfie = "ktp_selfie"
    case ktpOnly = "ktp_only"
    case selfieOnly = "selfie_only"
    case passportSelfie = "passport_selfie"
}

public enum EkycLocale: String, Codable, Sendable, CaseIterable {
    case idID = "id-ID"
    case enUS = "en-US"

    public static func from(tag: String) -> EkycLocale {
        allCases.first { $0.rawValue.caseInsensitiveCompare(tag) == .orderedSame } ?? .idID
    }
}

public enum ChallengeStep: String, Codable, Sendable, CaseIterable {
    case turnLeft = "turn_left"
    case turnRight = "turn_right"
    case lookUp = "look_up"
    case blink = "blink"
}

public enum FrameStep: String, Codable, Sendable {
    case neutral = "neutral"
    case turnLeft = "turn_left"
    case turnRight = "turn_right"
    case lookUp = "look_up"
    case blink = "blink"

    public static func from(challengeStep: ChallengeStep) -> FrameStep {
        switch challengeStep {
        case .turnLeft: return .turnLeft
        case .turnRight: return .turnRight
        case .lookUp: return .lookUp
        case .blink: return .blink
        }
    }
}

public struct ChallengeResponse: Codable, Sendable, Equatable {
    public let nonce: String
    public let captureKey: String
    public let steps: [ChallengeStep]
    public let flashSequence: [String]?
    public let expiresAt: String

    enum CodingKeys: String, CodingKey {
        case nonce
        case captureKey = "capture_key"
        case steps
        case flashSequence = "flash_sequence"
        case expiresAt = "expires_at"
    }

    public init(
        nonce: String,
        captureKey: String,
        steps: [ChallengeStep],
        flashSequence: [String]? = nil,
        expiresAt: String
    ) {
        self.nonce = nonce
        self.captureKey = captureKey
        self.steps = steps
        self.flashSequence = flashSequence
        self.expiresAt = expiresAt
    }
}

public struct DocumentQualityReport: Codable, Sendable, Equatable {
    public let ok: Bool
    public let issues: [String]

    public init(ok: Bool, issues: [String]) {
        self.ok = ok
        self.issues = issues
    }
}

public struct UploadDocumentResponse: Codable, Sendable, Equatable {
    public let artifactId: String
    public let quality: DocumentQualityReport

    enum CodingKeys: String, CodingKey {
        case artifactId = "artifact_id"
        case quality
    }
}

public struct UploadSelfieResponse: Codable, Sendable, Equatable {
    public let artifactIds: [String]
    public let faceFound: Bool

    enum CodingKeys: String, CodingKey {
        case artifactIds = "artifact_ids"
        case faceFound = "face_found"
    }
}

public struct SubmitSessionResponse: Codable, Sendable, Equatable {
    public let status: String
}

public struct FrameMetaItem: Codable, Sendable, Equatable {
    public let index: Int
    public let tsMs: Int64
    public let step: FrameStep

    enum CodingKeys: String, CodingKey {
        case index
        case tsMs = "ts_ms"
        case step
    }

    public init(index: Int, tsMs: Int64, step: FrameStep) {
        self.index = index
        self.tsMs = tsMs
        self.step = step
    }
}

public struct CapturedSelfieFrame: Sendable, Equatable {
    public let bytes: Data
    public let meta: FrameMetaItem

    public init(bytes: Data, meta: FrameMetaItem) {
        self.bytes = bytes
        self.meta = meta
    }
}

public struct CameraSignals: Codable, Sendable, Equatable {
    public let label: String?
    public let facing: String?

    public init(label: String? = nil, facing: String? = nil) {
        self.label = label
        self.facing = facing
    }
}

public struct AttestationSignals: Codable, Sendable, Equatable, CustomStringConvertible {
    public let type: String
    public let token: String?

    public init(type: String, token: String? = nil) {
        self.type = type
        self.token = token
    }

    public var description: String {
        "AttestationSignals(type: \(type), token: \(token == nil ? "nil" : "[REDACTED]"))"
    }
}

public struct DeviceSignals: Codable, Sendable, Equatable {
    public let model: String?
    public let os: String?

    public init(model: String? = nil, os: String? = nil) {
        self.model = model
        self.os = os
    }
}

public struct CaptureSignals: Codable, Sendable, Equatable {
    public let channel: String
    public let sdkVersion: String
    public let device: DeviceSignals?
    public let camera: CameraSignals?
    public let attestation: AttestationSignals?
    public let envFlags: [String]

    enum CodingKeys: String, CodingKey {
        case channel
        case sdkVersion = "sdk_version"
        case device
        case camera
        case attestation
        case envFlags = "env_flags"
    }

    public init(
        channel: String = "ios_native",
        sdkVersion: String = "0.1.0",
        device: DeviceSignals? = nil,
        camera: CameraSignals? = nil,
        attestation: AttestationSignals? = nil,
        envFlags: [String] = []
    ) {
        self.channel = channel
        self.sdkVersion = sdkVersion
        self.device = device
        self.camera = camera
        self.attestation = attestation
        self.envFlags = envFlags
    }
}

public struct QualityMetrics: Sendable, Equatable {
    public let blurLaplacianVar: Float
    public let glareRatio: Float
    public let meanLuminance: Float

    public init(blurLaplacianVar: Float, glareRatio: Float, meanLuminance: Float) {
        self.blurLaplacianVar = blurLaplacianVar
        self.glareRatio = glareRatio
        self.meanLuminance = meanLuminance
    }
}

public struct QualityThresholds: Sendable, Equatable {
    public let minBlurLaplacianVar: Float
    public let maxGlareRatio: Float
    public let minMeanLuminance: Float
    public let maxMeanLuminance: Float
    public let minWidth: Int
    public let minHeight: Int

    public init(
        minBlurLaplacianVar: Float,
        maxGlareRatio: Float,
        minMeanLuminance: Float,
        maxMeanLuminance: Float,
        minWidth: Int,
        minHeight: Int
    ) {
        self.minBlurLaplacianVar = minBlurLaplacianVar
        self.maxGlareRatio = maxGlareRatio
        self.minMeanLuminance = minMeanLuminance
        self.maxMeanLuminance = maxMeanLuminance
        self.minWidth = minWidth
        self.minHeight = minHeight
    }

    public static let defaultDocument = QualityThresholds(
        minBlurLaplacianVar: 60,
        maxGlareRatio: 0.15,
        minMeanLuminance: 45,
        maxMeanLuminance: 225,
        minWidth: 480,
        minHeight: 300
    )

    public static let defaultSelfie = QualityThresholds(
        minBlurLaplacianVar: 40,
        maxGlareRatio: 0.20,
        minMeanLuminance: 45,
        maxMeanLuminance: 225,
        minWidth: 240,
        minHeight: 240
    )
}

public enum LocalQualityIssue: String, Sendable, Equatable {
    case blur
    case glare
    case tooDark = "too_dark"
    case tooBright = "too_bright"
    case tooSmall = "too_small"
}

public struct QualityAssessment: Sendable, Equatable {
    public let ok: Bool
    public let metrics: QualityMetrics
    public let issues: [LocalQualityIssue]
    public let source: String

    public init(ok: Bool, metrics: QualityMetrics, issues: [LocalQualityIssue], source: String) {
        self.ok = ok
        self.metrics = metrics
        self.issues = issues
        self.source = source
    }
}

public struct ProblemFieldError: Codable, Sendable, Equatable {
    public let field: String
    public let code: String
}

public struct ProblemDetails: Codable, Sendable, Equatable {
    public let status: Int
    public let type: String?
    public let title: String?
    public let detail: String?
    public let traceId: String?
    public let errors: [ProblemFieldError]?

    enum CodingKeys: String, CodingKey {
        case status, type, title, detail, errors
        case traceId = "trace_id"
    }

    public init(
        status: Int,
        type: String? = nil,
        title: String? = nil,
        detail: String? = nil,
        traceId: String? = nil,
        errors: [ProblemFieldError]? = nil
    ) {
        self.status = status
        self.type = type
        self.title = title
        self.detail = detail
        self.traceId = traceId
        self.errors = errors
    }
}

public struct EkycCompleteResult: Sendable, Equatable {
    public let sessionId: String
    public let status: String
    public let documentArtifactId: String?
    public let selfieArtifactIds: [String]
    public let faceFound: Bool?
    public let captureSignals: CaptureSignals?

    public init(
        sessionId: String,
        status: String,
        documentArtifactId: String? = nil,
        selfieArtifactIds: [String] = [],
        faceFound: Bool? = nil,
        captureSignals: CaptureSignals? = nil
    ) {
        self.sessionId = sessionId
        self.status = status
        self.documentArtifactId = documentArtifactId
        self.selfieArtifactIds = selfieArtifactIds
        self.faceFound = faceFound
        self.captureSignals = captureSignals
    }
}
