import Foundation

/// Provides an Apple App Attest token bound to the server-derived `clientDataHash`.
public protocol AppAttestTokenProvider: Sendable {
    func requestToken(clientDataHash: String) -> String?
}

/// Fallback provider returning no attestation token (for local dev or simulator).
public struct NoOpAppAttestProvider: AppAttestTokenProvider, Sendable {
    public init() {}

    public func requestToken(clientDataHash: String) -> String? {
        nil
    }
}

/// Encodes Apple App Attest key/attestation fields into a compact URL-safe base64 JSON
/// envelope submitted as `capture_signals.attestation.token`.
public struct AppAttestTokenEnvelope: Codable, Sendable, Equatable {
    public let keyId: String
    public let bundleId: String
    public let teamId: String?
    public let clientDataHash: String
    public let attestationObject: String
    public let environment: String
    public let timestampMillis: Int64

    enum CodingKeys: String, CodingKey {
        case keyId = "key_id"
        case bundleId = "bundle_id"
        case teamId = "team_id"
        case clientDataHash = "client_data_hash"
        case attestationObject = "attestation_object"
        case environment
        case timestampMillis = "timestamp_millis"
    }

    public init(
        keyId: String,
        bundleId: String,
        teamId: String? = nil,
        clientDataHash: String,
        attestationObject: String,
        environment: String,
        timestampMillis: Int64 = Int64(Date().timeIntervalSince1970 * 1000.0)
    ) {
        self.keyId = keyId
        self.bundleId = bundleId
        self.teamId = teamId
        self.clientDataHash = clientDataHash
        self.attestationObject = attestationObject
        self.environment = environment
        self.timestampMillis = timestampMillis
    }

    public func encodeToken() throws -> String {
        let data = try JSONEncoder().encode(self)
        return EkycCrypto.base64UrlEncodeNoPad(data)
    }
}
