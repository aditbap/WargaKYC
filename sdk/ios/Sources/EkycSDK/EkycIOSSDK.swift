#if os(iOS)
import EkycCore
import SwiftUI

public struct EkycConfig: Sendable {
    public let apiBaseUrl: String
    public let sessionId: String
    public let sessionToken: String
    public let workflow: Workflow
    public let locale: EkycLocale
    public let appAttestTeamId: String?
    public let appAttestEnvironment: String

    public init(
        apiBaseUrl: String,
        sessionId: String,
        sessionToken: String,
        workflow: Workflow = .ktpSelfie,
        locale: EkycLocale = .idID,
        appAttestTeamId: String? = nil,
        appAttestEnvironment: String = "production"
    ) {
        self.apiBaseUrl = apiBaseUrl
        self.sessionId = sessionId
        self.sessionToken = sessionToken
        self.workflow = workflow
        self.locale = locale
        self.appAttestTeamId = appAttestTeamId
        self.appAttestEnvironment = appAttestEnvironment
    }
}

public enum EkycVerificationOutcome: Sendable, Equatable {
    case submitted(sessionId: String, status: String)
    case cancelled(sessionId: String)
    case failed(String)
}

/// SwiftUI wrapper around `EkycVerificationViewController`.
public struct EkycVerificationView: UIViewControllerRepresentable {
    private let config: EkycConfig
    private let onComplete: (EkycVerificationOutcome) -> Void

    public init(config: EkycConfig, onComplete: @escaping (EkycVerificationOutcome) -> Void) {
        self.config = config
        self.onComplete = onComplete
    }

    public func makeUIViewController(context: Context) -> EkycVerificationViewController {
        EkycVerificationViewController(config: config, onComplete: onComplete)
    }

    public func updateUIViewController(_ uiViewController: EkycVerificationViewController, context: Context) {}
}
#endif
