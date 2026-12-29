package id.ekyc.sdk.core

/**
 * Coordinates the end-to-end Android verification flow:
 * challenge fetch -> Play Integrity attestation -> environment/emulator signals ->
 * signed document/selfie uploads -> session submit.
 */
class EkycSessionController(
    private val sessionId: String,
    private val workflow: Workflow,
    private val apiClient: EkycApiClient,
    private val playIntegrityProvider: PlayIntegrityTokenProvider = NoOpPlayIntegrityProvider,
    private val environmentProvider: () -> DeviceEnvironmentSnapshot,
) {
    /**
     * Prepare a verification session by fetching a challenge, binding a Play Integrity
     * nonce, requesting an attestation token, and building untrusted capture signals.
     */
    fun prepareCapture(
        camera: CameraSignals? = null,
        extraEnvFlags: List<String> = emptyList(),
    ): PreparedCapture {
        val challenge = apiClient.getChallenge()
        val nonce = EkycCrypto.playIntegrityNonce(sessionId, challenge.nonce)
        val integrityToken = playIntegrityProvider.requestToken(nonce)
        val signals = EmulatorDetector.buildCaptureSignals(
            env = environmentProvider(),
            camera = camera,
            integrityToken = integrityToken,
            extraEnvFlags = extraEnvFlags,
        )
        return PreparedCapture(
            challenge = challenge,
            integrityNonce = nonce,
            signals = signals,
        )
    }

    /**
     * Execute the complete capture upload and submission flow for the configured workflow.
     */
    fun completeVerification(
        documentBytes: ByteArray? = null,
        documentContentType: String = "image/jpeg",
        selfieFrames: List<CapturedSelfieFrame> = emptyList(),
        camera: CameraSignals? = null,
        extraEnvFlags: List<String> = emptyList(),
        timestampSec: Long = System.currentTimeMillis() / 1000L,
    ): EkycCompleteResult {
        val prepared = prepareCapture(camera = camera, extraEnvFlags = extraEnvFlags)
        return submitPrepared(
            prepared = prepared,
            documentBytes = documentBytes,
            documentContentType = documentContentType,
            selfieFrames = selfieFrames,
            timestampSec = timestampSec,
        )
    }

    /**
     * Upload media and submit using an already-prepared challenge and Play Integrity attestation.
     */
    fun submitPrepared(
        prepared: PreparedCapture,
        documentBytes: ByteArray? = null,
        documentContentType: String = "image/jpeg",
        selfieFrames: List<CapturedSelfieFrame> = emptyList(),
        timestampSec: Long = System.currentTimeMillis() / 1000L,
    ): EkycCompleteResult {
        var documentArtifactId: String? = null
        if (workflow == Workflow.KTP_SELFIE || workflow == Workflow.KTP_ONLY || workflow == Workflow.PASSPORT_SELFIE) {
            requireNotNull(documentBytes) { "documentBytes required for workflow ${workflow.wireName}" }
            val docResp = apiClient.uploadDocument(
                challenge = prepared.challenge,
                fileBytes = documentBytes,
                contentType = documentContentType,
                signals = prepared.signals,
                timestampSec = timestampSec,
            )
            documentArtifactId = docResp.artifactId
        }

        var selfieArtifactIds: List<String> = emptyList()
        var faceFound: Boolean? = null
        if (workflow == Workflow.KTP_SELFIE || workflow == Workflow.SELFIE_ONLY || workflow == Workflow.PASSPORT_SELFIE) {
            require(selfieFrames.size in 3..30) {
                "selfieFrames must contain 3..30 frames for workflow ${workflow.wireName}"
            }
            val selfieResp = apiClient.uploadSelfie(
                challenge = prepared.challenge,
                frames = selfieFrames,
                signals = prepared.signals,
                timestampSec = timestampSec,
            )
            selfieArtifactIds = selfieResp.artifactIds
            faceFound = selfieResp.faceFound
        }

        val submitResp = apiClient.submitSession()
        return EkycCompleteResult(
            sessionId = sessionId,
            status = submitResp.status,
            documentArtifactId = documentArtifactId,
            selfieArtifactIds = selfieArtifactIds,
            faceFound = faceFound,
            captureSignals = prepared.signals,
        )
    }
}

data class PreparedCapture(
    val challenge: ChallengeResponse,
    val integrityNonce: String,
    val signals: CaptureSignals,
)
