#if os(iOS)
import DeviceCheck
import EkycCore
import Foundation

/// Requests an Apple App Attest attestation bound to the server-derived `clientDataHash`.
/// Returns `nil` when running on the iOS Simulator or devices without App Attest support.
public final class AppleAppAttestProvider: AppAttestTokenProvider, @unchecked Sendable {
    private let teamId: String?
    private let bundleId: String
    private let environment: String
    private let timeoutSeconds: TimeInterval

    public init(
        bundleId: String = Bundle.main.bundleIdentifier ?? "id.ekyc.demo",
        teamId: String? = nil,
        environment: String = "production",
        timeoutSeconds: TimeInterval = 10
    ) {
        self.bundleId = bundleId
        self.teamId = teamId
        self.environment = environment
        self.timeoutSeconds = timeoutSeconds
    }

    public func requestToken(clientDataHash: String) -> String? {
        guard #available(iOS 14.0, *) else { return nil }
        let service = DCAppAttestService.shared
        guard service.isSupported else { return nil }
        guard let hashData = try? EkycCrypto.base64UrlDecode(clientDataHash) else { return nil }

        let keySem = DispatchSemaphore(value: 0)
        var generatedKeyId: String?
        service.generateKey { keyId, error in
            if error == nil {
                generatedKeyId = keyId
            }
            keySem.signal()
        }
        guard keySem.wait(timeout: .now() + timeoutSeconds) == .success,
              let keyId = generatedKeyId
        else { return nil }

        let attestSem = DispatchSemaphore(value: 0)
        var attestationData: Data?
        service.attestKey(keyId, clientDataHash: hashData) { data, error in
            if error == nil {
                attestationData = data
            }
            attestSem.signal()
        }
        guard attestSem.wait(timeout: .now() + timeoutSeconds) == .success,
              let attestation = attestationData
        else { return nil }

        let envelope = AppAttestTokenEnvelope(
            keyId: keyId,
            bundleId: bundleId,
            teamId: teamId,
            clientDataHash: clientDataHash,
            attestationObject: EkycCrypto.base64UrlEncodeNoPad(attestation),
            environment: environment
        )
        return try? envelope.encodeToken()
    }
}
#endif
