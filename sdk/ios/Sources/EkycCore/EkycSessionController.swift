import Foundation

public struct PreparedCapture: Sendable, Equatable {
    public let challenge: ChallengeResponse
    public let clientDataHash: String
    public let signals: CaptureSignals

    public init(challenge: ChallengeResponse, clientDataHash: String, signals: CaptureSignals) {
        self.challenge = challenge
        self.clientDataHash = clientDataHash
        self.signals = signals
    }
}

/// Coordinates the end-to-end iOS verification flow:
/// challenge fetch -> App Attest attestation -> simulator/environment signals ->
/// signed document/selfie uploads -> session submit.
public final class EkycSessionController: Sendable {
    private let sessionId: String
    private let workflow: Workflow
    private let apiClient: EkycApiClient
    private let appAttestProvider: AppAttestTokenProvider
    private let environmentProvider: @Sendable () -> IOSEnvironmentSnapshot

    public init(
        sessionId: String,
        workflow: Workflow,
        apiClient: EkycApiClient,
        appAttestProvider: AppAttestTokenProvider = NoOpAppAttestProvider(),
        environmentProvider: @escaping @Sendable () -> IOSEnvironmentSnapshot
    ) {
        self.sessionId = sessionId
        self.workflow = workflow
        self.apiClient = apiClient
        self.appAttestProvider = appAttestProvider
        self.environmentProvider = environmentProvider
    }

    public func prepareCapture(
        camera: CameraSignals? = nil,
        extraEnvFlags: [String] = []
    ) throws -> PreparedCapture {
        let challenge = try apiClient.getChallenge()
        let clientDataHash = EkycCrypto.appAttestClientDataHash(
            sessionId: sessionId,
            challengeNonceB64Url: challenge.nonce
        )
        let attestationToken = appAttestProvider.requestToken(clientDataHash: clientDataHash)
        let signals = SimulatorDetector.buildCaptureSignals(
            env: environmentProvider(),
            camera: camera,
            attestationToken: attestationToken,
            extraEnvFlags: extraEnvFlags
        )
        return PreparedCapture(challenge: challenge, clientDataHash: clientDataHash, signals: signals)
    }

    public func submitPrepared(
        prepared: PreparedCapture,
        documentBytes: Data? = nil,
        documentContentType: String = "image/jpeg",
        selfieFrames: [CapturedSelfieFrame] = [],
        timestampSec: Int64 = Int64(Date().timeIntervalSince1970)
    ) throws -> EkycCompleteResult {
        var documentArtifactId: String?
        if workflow == .ktpSelfie || workflow == .ktpOnly || workflow == .passportSelfie {
            guard let doc = documentBytes else {
                throw EkycClientError.invalidConfiguration("documentBytes required for \(workflow.rawValue)")
            }
            let docResp = try apiClient.uploadDocument(
                challenge: prepared.challenge,
                fileBytes: doc,
                contentType: documentContentType,
                signals: prepared.signals,
                timestampSec: timestampSec
            )
            documentArtifactId = docResp.artifactId
        }

        var selfieArtifactIds = [String]()
        var faceFound: Bool?
        if workflow == .ktpSelfie || workflow == .selfieOnly || workflow == .passportSelfie {
            guard (3...30).contains(selfieFrames.count) else {
                throw EkycClientError.invalidFrameCount(selfieFrames.count)
            }
            let selfieResp = try apiClient.uploadSelfie(
                challenge: prepared.challenge,
                frames: selfieFrames,
                signals: prepared.signals,
                timestampSec: timestampSec
            )
            selfieArtifactIds = selfieResp.artifactIds
            faceFound = selfieResp.faceFound
        }

        let submitResp = try apiClient.submitSession()
        return EkycCompleteResult(
            sessionId: sessionId,
            status: submitResp.status,
            documentArtifactId: documentArtifactId,
            selfieArtifactIds: selfieArtifactIds,
            faceFound: faceFound,
            captureSignals: prepared.signals
        )
    }

    public func completeVerification(
        documentBytes: Data? = nil,
        documentContentType: String = "image/jpeg",
        selfieFrames: [CapturedSelfieFrame] = [],
        camera: CameraSignals? = nil,
        extraEnvFlags: [String] = [],
        timestampSec: Int64 = Int64(Date().timeIntervalSince1970)
    ) throws -> EkycCompleteResult {
        let prepared = try prepareCapture(camera: camera, extraEnvFlags: extraEnvFlags)
        return try submitPrepared(
            prepared: prepared,
            documentBytes: documentBytes,
            documentContentType: documentContentType,
            selfieFrames: selfieFrames,
            timestampSec: timestampSec
        )
    }
}
