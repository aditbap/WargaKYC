import Foundation

public struct EkycUiStrings: Sendable, Equatable {
    public let title: String
    public let startVerification: String
    public let captureDocumentPrompt: String
    public let captureSelfiePrompt: String
    public let holdStill: String
    public let stepNeutral: String
    public let stepTurnLeft: String
    public let stepTurnRight: String
    public let stepLookUp: String
    public let stepBlink: String
    public let issueBlur: String
    public let issueGlare: String
    public let issueTooDark: String
    public let issueTooBright: String
    public let issueTooSmall: String
    public let submitting: String
    public let submitted: String
    public let retry: String
    public let cancel: String

    public func prompt(for step: FrameStep) -> String {
        switch step {
        case .neutral: return stepNeutral
        case .turnLeft: return stepTurnLeft
        case .turnRight: return stepTurnRight
        case .lookUp: return stepLookUp
        case .blink: return stepBlink
        }
    }

    public func message(for issue: LocalQualityIssue) -> String {
        switch issue {
        case .blur: return issueBlur
        case .glare: return issueGlare
        case .tooDark: return issueTooDark
        case .tooBright: return issueTooBright
        case .tooSmall: return issueTooSmall
        }
    }
}

public enum EkycMessages {
    public static let idID = EkycUiStrings(
        title: "Verifikasi Identitas",
        startVerification: "Mulai Verifikasi",
        captureDocumentPrompt: "Posisikan KTP-el di dalam bingkai",
        captureSelfiePrompt: "Posisikan wajah di dalam oval",
        holdStill: "Tahan sebentar...",
        stepNeutral: "Lihat lurus ke kamera",
        stepTurnLeft: "Tengok perlahan ke kiri",
        stepTurnRight: "Tengok perlahan ke kanan",
        stepLookUp: "Lihat sedikit ke atas",
        stepBlink: "Kedipkan mata Anda",
        issueBlur: "Gambar terlalu buram, tahan kamera lebih stabil",
        issueGlare: "Terlalu banyak pantulan cahaya, miringkan sedikit",
        issueTooDark: "Pencahayaan terlalu gelap",
        issueTooBright: "Pencahayaan terlalu terang",
        issueTooSmall: "Dekatkan kamera",
        submitting: "Mengirim data verifikasi...",
        submitted: "Data verifikasi terkirim",
        retry: "Ulangi",
        cancel: "Batal"
    )

    public static let enUS = EkycUiStrings(
        title: "Identity Verification",
        startVerification: "Start Verification",
        captureDocumentPrompt: "Align your KTP-el inside the frame",
        captureSelfiePrompt: "Position your face inside the oval",
        holdStill: "Hold still...",
        stepNeutral: "Look straight at the camera",
        stepTurnLeft: "Slowly turn your head left",
        stepTurnRight: "Slowly turn your head right",
        stepLookUp: "Look slightly upward",
        stepBlink: "Blink your eyes",
        issueBlur: "Image is blurry, hold the camera steady",
        issueGlare: "Too much glare, tilt slightly",
        issueTooDark: "Lighting is too dark",
        issueTooBright: "Lighting is too bright",
        issueTooSmall: "Move the camera closer",
        submitting: "Submitting verification...",
        submitted: "Verification submitted",
        retry: "Retry",
        cancel: "Cancel"
    )

    public static func forLocale(_ locale: EkycLocale) -> EkycUiStrings {
        switch locale {
        case .idID: return idID
        case .enUS: return enUS
        }
    }
}
