package id.ekyc.sdk.core

import java.nio.charset.StandardCharsets
import java.security.MessageDigest
import javax.crypto.Mac
import javax.crypto.spec.SecretKeySpec
import kotlin.math.abs

/**
 * Cryptographic helpers matching `crates/ekyc-security` and `tests/vectors/hmac.json`.
 * Uses pure-Kotlin Base64URL so it runs identically on Android API 21+ and standard JVM.
 */
object EkycCrypto {
    private const val B64URL_ALPHABET =
        "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_"

    fun bytesToHex(bytes: ByteArray): String {
        val hexChars = "0123456789abcdef"
        val out = CharArray(bytes.size * 2)
        for (i in bytes.indices) {
            val v = bytes[i].toInt() and 0xFF
            out[i * 2] = hexChars[v ushr 4]
            out[i * 2 + 1] = hexChars[v and 0x0F]
        }
        return String(out)
    }

    fun base64UrlEncodeNoPad(data: ByteArray): String {
        if (data.isEmpty()) return ""
        val sb = StringBuilder((data.size * 4 + 2) / 3)
        var i = 0
        while (i < data.size) {
            val b0 = data[i].toInt() and 0xFF
            val b1 = if (i + 1 < data.size) data[i + 1].toInt() and 0xFF else 0
            val b2 = if (i + 2 < data.size) data[i + 2].toInt() and 0xFF else 0
            val triplet = (b0 shl 16) or (b1 shl 8) or b2

            sb.append(B64URL_ALPHABET[(triplet ushr 18) and 0x3F])
            sb.append(B64URL_ALPHABET[(triplet ushr 12) and 0x3F])
            if (i + 1 < data.size) sb.append(B64URL_ALPHABET[(triplet ushr 6) and 0x3F])
            if (i + 2 < data.size) sb.append(B64URL_ALPHABET[triplet and 0x3F])
            i += 3
        }
        return sb.toString()
    }

    fun base64UrlDecode(input: String): ByteArray {
        val clean = input.trim().trimEnd('=')
        if (clean.isEmpty()) return ByteArray(0)
        val out = ArrayList<Byte>((clean.length * 3) / 4)
        var buffer = 0
        var bits = 0
        for (ch in clean) {
            val value = when (ch) {
                in 'A'..'Z' -> ch - 'A'
                in 'a'..'z' -> ch - 'a' + 26
                in '0'..'9' -> ch - '0' + 52
                '-', '+' -> 62
                '_', '/' -> 63
                else -> throw IllegalArgumentException("Invalid base64url character: '$ch'")
            }
            buffer = (buffer shl 6) or value
            bits += 6
            if (bits >= 8) {
                bits -= 8
                out.add(((buffer ushr bits) and 0xFF).toByte())
            }
        }
        return out.toByteArray()
    }

    fun sha256(data: ByteArray): ByteArray =
        MessageDigest.getInstance("SHA-256").digest(data)

    fun sha256Hex(data: ByteArray): String = bytesToHex(sha256(data))

    fun sha256Hex(text: String): String =
        sha256Hex(text.toByteArray(StandardCharsets.UTF_8))

    fun hmacSha256Hex(key: ByteArray, message: ByteArray): String {
        val mac = Mac.getInstance("HmacSHA256")
        mac.init(SecretKeySpec(key, "HmacSHA256"))
        return bytesToHex(mac.doFinal(message))
    }

    /**
     * Compute `X-Capture-Mac` matching `crates/ekyc-security/src/hmac_sig.rs::sign_capture_mac`:
     * `hex(HMAC-SHA256(capture_key, nonce || utf8(hex(sha256(file))) || utf8(timestamp)))`.
     */
    fun signCaptureMac(
        captureKeyB64Url: String,
        nonceB64Url: String,
        fileBytes: ByteArray,
        timestampSec: Long,
    ): String {
        val keyBytes = base64UrlDecode(captureKeyB64Url)
        require(keyBytes.size == 32) {
            "Expected 32-byte capture_key, got ${keyBytes.size} bytes"
        }
        val nonceBytes = base64UrlDecode(nonceB64Url)
        val fileHashBytes = sha256Hex(fileBytes).toByteArray(StandardCharsets.UTF_8)
        val tsBytes = timestampSec.toString().toByteArray(StandardCharsets.UTF_8)

        val msg = ByteArray(nonceBytes.size + fileHashBytes.size + tsBytes.size)
        nonceBytes.copyInto(msg, destinationOffset = 0)
        fileHashBytes.copyInto(msg, destinationOffset = nonceBytes.size)
        tsBytes.copyInto(msg, destinationOffset = nonceBytes.size + fileHashBytes.size)
        return hmacSha256Hex(keyBytes, msg)
    }

    /**
     * Compute server-to-server request signature matching `tests/vectors/hmac.json`.
     */
    fun signRequest(
        secret: String,
        method: String,
        pathWithQuery: String,
        timestampSec: Long,
        body: String = "",
    ): String {
        val bodyHash = sha256Hex(body)
        val canonical = "$method\n$pathWithQuery\n$timestampSec\n$bodyHash"
        return hmacSha256Hex(
            secret.toByteArray(StandardCharsets.UTF_8),
            canonical.toByteArray(StandardCharsets.UTF_8),
        )
    }

    /**
     * Compute the Play Integrity nonce matching Rust
     * `ekyc_security::attestation::expected_play_integrity_nonce`:
     * `base64url_nopad(SHA-256("{sessionId}:{challengeNonce}"))`.
     */
    fun playIntegrityNonce(sessionId: String, challengeNonceB64Url: String): String {
        val material = "$sessionId:$challengeNonceB64Url".toByteArray(StandardCharsets.UTF_8)
        return base64UrlEncodeNoPad(sha256(material))
    }

    fun constantTimeEquals(a: String, b: String): Boolean {
        if (a.length != b.length) return false
        var diff = 0
        for (i in a.indices) {
            diff = diff or (a[i].code xor b[i].code)
        }
        return diff == 0
    }

    fun verifyWebhookSignature(
        secret: String,
        timestampSec: Long,
        rawBody: String,
        signatureHeader: String,
        nowUnixSec: Long? = null,
        maxSkewSec: Long = 300,
    ): Boolean {
        if (nowUnixSec != null && abs(timestampSec - nowUnixSec) > maxSkewSec) {
            return false
        }
        if (!signatureHeader.startsWith("v1=")) return false
        val provided = signatureHeader.substring(3).lowercase()
        val message = "$timestampSec.$rawBody".toByteArray(StandardCharsets.UTF_8)
        val expected = hmacSha256Hex(secret.toByteArray(StandardCharsets.UTF_8), message)
        return constantTimeEquals(expected, provided)
    }
}
