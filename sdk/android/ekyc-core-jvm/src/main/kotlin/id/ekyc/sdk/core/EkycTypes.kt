package id.ekyc.sdk.core

enum class Workflow(val wireName: String) {
    KTP_SELFIE("ktp_selfie"),
    KTP_ONLY("ktp_only"),
    SELFIE_ONLY("selfie_only"),
    PASSPORT_SELFIE("passport_selfie");

    companion object {
        fun fromWireName(value: String): Workflow =
            entries.firstOrNull { it.wireName == value }
                ?: throw IllegalArgumentException("Unknown workflow: $value")
    }
}

enum class EkycLocale(val tag: String) {
    ID_ID("id-ID"),
    EN_US("en-US");

    companion object {
        fun fromTag(tag: String): EkycLocale =
            entries.firstOrNull { it.tag.equals(tag, ignoreCase = true) } ?: ID_ID
    }
}

enum class ChallengeStep(val wireName: String) {
    TURN_LEFT("turn_left"),
    TURN_RIGHT("turn_right"),
    LOOK_UP("look_up"),
    BLINK("blink");

    companion object {
        fun fromWireName(value: String): ChallengeStep =
            entries.firstOrNull { it.wireName == value }
                ?: throw IllegalArgumentException("Unknown challenge step: $value")
    }
}

enum class FrameStep(val wireName: String) {
    NEUTRAL("neutral"),
    TURN_LEFT("turn_left"),
    TURN_RIGHT("turn_right"),
    LOOK_UP("look_up"),
    BLINK("blink");

    companion object {
        fun fromChallengeStep(step: ChallengeStep): FrameStep = when (step) {
            ChallengeStep.TURN_LEFT -> TURN_LEFT
            ChallengeStep.TURN_RIGHT -> TURN_RIGHT
            ChallengeStep.LOOK_UP -> LOOK_UP
            ChallengeStep.BLINK -> BLINK
        }
    }
}

data class ChallengeResponse(
    val nonce: String,
    val captureKey: String,
    val steps: List<ChallengeStep>,
    val flashSequence: List<String>?,
    val expiresAt: String,
)

enum class DocumentQualityIssue(val wireName: String) {
    BLUR("blur"),
    GLARE("glare"),
    NOT_FOUND("not_found"),
    TOO_SMALL("too_small"),
}

data class DocumentQualityReport(
    val ok: Boolean,
    val issues: List<String>,
)

data class UploadDocumentResponse(
    val artifactId: String,
    val quality: DocumentQualityReport,
)

data class UploadSelfieResponse(
    val artifactIds: List<String>,
    val faceFound: Boolean,
)

data class SubmitSessionResponse(
    val status: String,
)

data class FrameMetaItem(
    val index: Int,
    val tsMs: Long,
    val step: FrameStep,
) {
    fun toJsonMap(): Map<String, Any?> = linkedMapOf(
        "index" to index,
        "ts_ms" to tsMs,
        "step" to step.wireName,
    )
}

data class CapturedSelfieFrame(
    val bytes: ByteArray,
    val meta: FrameMetaItem,
)

data class CameraSignals(
    val label: String? = null,
    val facing: String? = null,
    val settings: Map<String, Any?>? = null,
    val capabilities: Map<String, Any?>? = null,
) {
    fun toJsonMap(): Map<String, Any?> = buildMap {
        if (!label.isNullOrBlank()) put("label", label)
        if (!facing.isNullOrBlank()) put("facing", facing)
        if (settings != null) put("settings", settings)
        if (capabilities != null) put("capabilities", capabilities)
    }
}

data class AttestationSignals(
    val type: String,
    val token: String? = null,
) {
    fun toJsonMap(): Map<String, Any?> = buildMap {
        put("type", type)
        if (!token.isNullOrBlank()) put("token", token)
    }

    override fun toString(): String =
        "AttestationSignals(type=$type, token=${if (token == null) "null" else "[REDACTED]"})"
}

data class DeviceSignals(
    val model: String? = null,
    val os: String? = null,
) {
    fun toJsonMap(): Map<String, Any?> = buildMap {
        if (!model.isNullOrBlank()) put("model", model)
        if (!os.isNullOrBlank()) put("os", os)
    }
}

data class CaptureSignals(
    val channel: String = "android_native",
    val sdkVersion: String = "0.1.0",
    val device: DeviceSignals? = null,
    val camera: CameraSignals? = null,
    val attestation: AttestationSignals? = null,
    val envFlags: List<String> = emptyList(),
) {
    fun toJsonMap(): Map<String, Any?> = buildMap {
        put("channel", channel)
        put("sdk_version", sdkVersion)
        if (device != null) put("device", device.toJsonMap())
        if (camera != null) put("camera", camera.toJsonMap())
        if (attestation != null) put("attestation", attestation.toJsonMap())
        put("env_flags", envFlags)
    }
}

data class QualityMetrics(
    val blurLaplacianVar: Float,
    val glareRatio: Float,
    val meanLuminance: Float,
)

data class QualityThresholds(
    val minBlurLaplacianVar: Float,
    val maxGlareRatio: Float,
    val minMeanLuminance: Float,
    val maxMeanLuminance: Float,
    val minWidth: Int,
    val minHeight: Int,
) {
    companion object {
        val DEFAULT_DOCUMENT = QualityThresholds(
            minBlurLaplacianVar = 60f,
            maxGlareRatio = 0.15f,
            minMeanLuminance = 45f,
            maxMeanLuminance = 225f,
            minWidth = 480,
            minHeight = 300,
        )

        val DEFAULT_SELFIE = QualityThresholds(
            minBlurLaplacianVar = 40f,
            maxGlareRatio = 0.20f,
            minMeanLuminance = 45f,
            maxMeanLuminance = 225f,
            minWidth = 240,
            minHeight = 240,
        )
    }
}

enum class LocalQualityIssue(val code: String) {
    BLUR("blur"),
    GLARE("glare"),
    TOO_DARK("too_dark"),
    TOO_BRIGHT("too_bright"),
    TOO_SMALL("too_small"),
}

data class QualityAssessment(
    val ok: Boolean,
    val metrics: QualityMetrics,
    val issues: List<LocalQualityIssue>,
    val source: String,
)

data class ProblemFieldError(
    val field: String,
    val code: String,
)

data class ProblemDetails(
    val status: Int,
    val type: String? = null,
    val title: String? = null,
    val detail: String? = null,
    val traceId: String? = null,
    val errors: List<ProblemFieldError> = emptyList(),
)

data class EkycCompleteResult(
    val sessionId: String,
    val status: String,
    val documentArtifactId: String? = null,
    val selfieArtifactIds: List<String> = emptyList(),
    val faceFound: Boolean? = null,
    val captureSignals: CaptureSignals? = null,
)
