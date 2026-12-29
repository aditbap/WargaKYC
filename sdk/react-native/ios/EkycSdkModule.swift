#if os(iOS)
import EkycCore
import EkycSDK
import Foundation
import React
import UIKit

@objc(EkycSdk)
public final class EkycSdkModule: NSObject {
    @objc
    public static func requiresMainQueueSetup() -> Bool {
        true
    }

    @objc(startVerification:resolver:rejecter:)
    public func startVerification(
        _ options: NSDictionary,
        resolver resolve: @escaping RCTPromiseResolveBlock,
        rejecter reject: @escaping RCTPromiseRejectBlock
    ) {
        guard let apiBaseUrl = options["apiBaseUrl"] as? String,
              let sessionId = options["sessionId"] as? String,
              let sessionToken = options["sessionToken"] as? String,
              !apiBaseUrl.isEmpty,
              !sessionId.isEmpty,
              !sessionToken.isEmpty
        else {
            reject("INVALID_ARGS", "apiBaseUrl, sessionId, and sessionToken are required", nil)
            return
        }

        let workflowRaw = (options["workflow"] as? String) ?? "ktp_selfie"
        let workflow = Workflow(rawValue: workflowRaw) ?? .ktpSelfie
        let localeRaw = (options["locale"] as? String) ?? "id-ID"
        let locale = EkycLocale.from(tag: localeRaw)
        let teamId = options["appAttestTeamId"] as? String
        let environment = (options["appAttestEnvironment"] as? String) ?? "production"

        DispatchQueue.main.async {
            guard let root = Self.topViewController() else {
                reject("NO_VIEW_CONTROLLER", "Unable to find root UIViewController", nil)
                return
            }

            let config = EkycConfig(
                apiBaseUrl: apiBaseUrl,
                sessionId: sessionId,
                sessionToken: sessionToken,
                workflow: workflow,
                locale: locale,
                appAttestTeamId: teamId,
                appAttestEnvironment: environment
            )
            let vc = EkycVerificationViewController(config: config) { outcome in
                root.dismiss(animated: true) {
                    switch outcome {
                    case let .submitted(id, status):
                        resolve(["outcome": "submitted", "sessionId": id, "status": status])
                    case let .cancelled(id):
                        resolve(["outcome": "cancelled", "sessionId": id])
                    case let .failed(message):
                        resolve(["outcome": "failed", "sessionId": sessionId, "message": message])
                    }
                }
            }
            vc.modalPresentationStyle = .fullScreen
            root.present(vc, animated: true)
        }
    }

    private static func topViewController() -> UIViewController? {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap { $0.windows }
            .first { $0.isKeyWindow }?
            .rootViewController
    }
}
#endif
