#if os(iOS)
import EkycCore
import EkycSDK
import Flutter
import UIKit

public final class EkycSdkPlugin: NSObject, FlutterPlugin {
    public static func register(with registrar: FlutterPluginRegistrar) {
        let channel = FlutterMethodChannel(name: "id.ekyc/sdk", binaryMessenger: registrar.messenger())
        let instance = EkycSdkPlugin()
        registrar.addMethodCallDelegate(instance, channel: channel)
    }

    public func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
        guard call.method == "startVerification" else {
            result(FlutterMethodNotImplemented)
            return
        }
        guard let args = call.arguments as? [String: Any],
              let apiBaseUrl = args["apiBaseUrl"] as? String,
              let sessionId = args["sessionId"] as? String,
              let sessionToken = args["sessionToken"] as? String,
              !apiBaseUrl.isEmpty,
              !sessionId.isEmpty,
              !sessionToken.isEmpty
        else {
            result(FlutterError(code: "INVALID_ARGS", message: "apiBaseUrl, sessionId, and sessionToken are required", details: nil))
            return
        }

        let workflowRaw = (args["workflow"] as? String) ?? "ktp_selfie"
        let workflow = Workflow(rawValue: workflowRaw) ?? .ktpSelfie
        let localeRaw = (args["locale"] as? String) ?? "id-ID"
        let locale = EkycLocale.from(tag: localeRaw)
        let teamId = args["appAttestTeamId"] as? String
        let environment = (args["appAttestEnvironment"] as? String) ?? "production"

        DispatchQueue.main.async {
            guard let root = Self.topViewController() else {
                result(FlutterError(code: "NO_VIEW_CONTROLLER", message: "Unable to find root UIViewController", details: nil))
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
                        result(["outcome": "submitted", "sessionId": id, "status": status])
                    case let .cancelled(id):
                        result(["outcome": "cancelled", "sessionId": id])
                    case let .failed(message):
                        result(["outcome": "failed", "sessionId": sessionId, "message": message])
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
