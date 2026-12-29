import CryptoKit
import Foundation

public enum EkycCryptoError: Error, Sendable {
    case invalidCaptureKeyLength(Int)
    case invalidBase64Url
}

/// Cryptographic primitives matching `crates/ekyc-security` and `tests/vectors/hmac.json`.
public enum EkycCrypto {
    public static func bytesToHex(_ data: Data) -> String {
        let digits = Array("0123456789abcdef".utf8)
        var out = [UInt8]()
        out.reserveCapacity(data.count * 2)
        for byte in data {
            out.append(digits[Int(byte >> 4)])
            out.append(digits[Int(byte & 0x0F)])
        }
        return String(decoding: out, as: UTF8.self)
    }

    public static func base64UrlEncodeNoPad(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    public static func base64UrlDecode(_ input: String) throws -> Data {
        var normalized = input
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let rem = normalized.count % 4
        if rem > 0 {
            normalized.append(String(repeating: "=", count: 4 - rem))
        }
        guard let data = Data(base64Encoded: normalized) else {
            throw EkycCryptoError.invalidBase64Url
        }
        return data
    }

    public static func sha256(_ data: Data) -> Data {
        Data(SHA256.hash(data: data))
    }

    public static func sha256Hex(_ data: Data) -> String {
        bytesToHex(sha256(data))
    }

    public static func sha256Hex(_ text: String) -> String {
        sha256Hex(Data(text.utf8))
    }

    public static func hmacSha256Hex(key: Data, message: Data) -> String {
        let symKey = SymmetricKey(data: key)
        let mac = HMAC<SHA256>.authenticationCode(for: message, using: symKey)
        return bytesToHex(Data(mac))
    }

    /// Compute `X-Capture-Mac` matching `crates/ekyc-security/src/hmac_sig.rs::sign_capture_mac`.
    public static func signCaptureMac(
        captureKeyB64Url: String,
        nonceB64Url: String,
        fileBytes: Data,
        timestampSec: Int64
    ) throws -> String {
        let keyBytes = try base64UrlDecode(captureKeyB64Url)
        guard keyBytes.count == 32 else {
            throw EkycCryptoError.invalidCaptureKeyLength(keyBytes.count)
        }
        let nonceBytes = try base64UrlDecode(nonceB64Url)
        let fileHashBytes = Data(sha256Hex(fileBytes).utf8)
        let tsBytes = Data(String(timestampSec).utf8)

        var msg = Data(capacity: nonceBytes.count + fileHashBytes.count + tsBytes.count)
        msg.append(nonceBytes)
        msg.append(fileHashBytes)
        msg.append(tsBytes)
        return hmacSha256Hex(key: keyBytes, message: msg)
    }

    /// Compute server-to-server request signature matching `tests/vectors/hmac.json`.
    public static func signRequest(
        secret: String,
        method: String,
        pathWithQuery: String,
        timestampSec: Int64,
        body: String = ""
    ) -> String {
        let bodyHash = sha256Hex(body)
        let canonical = "\(method)\n\(pathWithQuery)\n\(timestampSec)\n\(bodyHash)"
        return hmacSha256Hex(key: Data(secret.utf8), message: Data(canonical.utf8))
    }

    /// Compute the App Attest client data hash matching Rust
    /// `ekyc_security::attestation::expected_app_attest_client_data_hash`:
    /// `base64url_nopad(SHA-256("{sessionId}:{challengeNonce}"))`.
    public static func appAttestClientDataHash(sessionId: String, challengeNonceB64Url: String) -> String {
        let material = Data("\(sessionId):\(challengeNonceB64Url)".utf8)
        return base64UrlEncodeNoPad(sha256(material))
    }

    public static func constantTimeEquals(_ a: String, _ b: String) -> Bool {
        let ab = Array(a.utf8)
        let bb = Array(b.utf8)
        guard ab.count == bb.count else { return false }
        var diff: UInt8 = 0
        for i in 0..<ab.count {
            diff |= ab[i] ^ bb[i]
        }
        return diff == 0
    }

    public static func verifyWebhookSignature(
        secret: String,
        timestampSec: Int64,
        rawBody: String,
        signatureHeader: String,
        nowUnixSec: Int64? = nil,
        maxSkewSec: Int64 = 300
    ) -> Bool {
        if let now = nowUnixSec, abs(timestampSec - now) > maxSkewSec {
            return false
        }
        guard signatureHeader.hasPrefix("v1=") else { return false }
        let provided = String(signatureHeader.dropFirst(3)).lowercased()
        let message = Data("\(timestampSec).\(rawBody)".utf8)
        let expected = hmacSha256Hex(key: Data(secret.utf8), message: message)
        return constantTimeEquals(expected, provided)
    }
}
