package id.ekyc.sdk.core

data class EkycUiStrings(
    val title: String,
    val startVerification: String,
    val captureDocumentPrompt: String,
    val captureSelfiePrompt: String,
    val holdStill: String,
    val stepNeutral: String,
    val stepTurnLeft: String,
    val stepTurnRight: String,
    val stepLookUp: String,
    val stepBlink: String,
    val issueBlur: String,
    val issueGlare: String,
    val issueTooDark: String,
    val issueTooBright: String,
    val issueTooSmall: String,
    val submitting: String,
    val submitted: String,
    val retry: String,
    val cancel: String,
) {
    fun promptFor(step: FrameStep): String = when (step) {
        FrameStep.NEUTRAL -> stepNeutral
        FrameStep.TURN_LEFT -> stepTurnLeft
        FrameStep.TURN_RIGHT -> stepTurnRight
        FrameStep.LOOK_UP -> stepLookUp
        FrameStep.BLINK -> stepBlink
    }

    fun messageFor(issue: LocalQualityIssue): String = when (issue) {
        LocalQualityIssue.BLUR -> issueBlur
        LocalQualityIssue.GLARE -> issueGlare
        LocalQualityIssue.TOO_DARK -> issueTooDark
        LocalQualityIssue.TOO_BRIGHT -> issueTooBright
        LocalQualityIssue.TOO_SMALL -> issueTooSmall
    }
}

object EkycMessages {
    val ID_ID = EkycUiStrings(
        title = "Verifikasi Identitas",
        startVerification = "Mulai Verifikasi",
        captureDocumentPrompt = "Posisikan KTP-el di dalam bingkai",
        captureSelfiePrompt = "Posisikan wajah di dalam oval",
        holdStill = "Tahan sebentar...",
        stepNeutral = "Lihat lurus ke kamera",
        stepTurnLeft = "Tengok perlahan ke kiri",
        stepTurnRight = "Tengok perlahan ke kanan",
        stepLookUp = "Lihat sedikit ke atas",
        stepBlink = "Kedipkan mata Anda",
        issueBlur = "Gambar terlalu buram, tahan kamera lebih stabil",
        issueGlare = "Terlalu banyak pantulan cahaya, miringkan sedikit",
        issueTooDark = "Pencahayaan terlalu gelap",
        issueTooBright = "Pencahayaan terlalu terang",
        issueTooSmall = "Dekatkan kamera",
        submitting = "Mengirim data verifikasi...",
        submitted = "Data verifikasi terkirim",
        retry = "Ulangi",
        cancel = "Batal",
    )

    val EN_US = EkycUiStrings(
        title = "Identity Verification",
        startVerification = "Start Verification",
        captureDocumentPrompt = "Align your KTP-el inside the frame",
        captureSelfiePrompt = "Position your face inside the oval",
        holdStill = "Hold still...",
        stepNeutral = "Look straight at the camera",
        stepTurnLeft = "Slowly turn your head left",
        stepTurnRight = "Slowly turn your head right",
        stepLookUp = "Look slightly upward",
        stepBlink = "Blink your eyes",
        issueBlur = "Image is blurry, hold the camera steady",
        issueGlare = "Too much glare, tilt slightly",
        issueTooDark = "Lighting is too dark",
        issueTooBright = "Lighting is too bright",
        issueTooSmall = "Move the camera closer",
        submitting = "Submitting verification...",
        submitted = "Verification submitted",
        retry = "Retry",
        cancel = "Cancel",
    )

    fun forLocale(locale: EkycLocale): EkycUiStrings = when (locale) {
        EkycLocale.ID_ID -> ID_ID
        EkycLocale.EN_US -> EN_US
    }
}
