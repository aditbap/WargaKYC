package id.ekyc.sdk.core

/**
 * Provides a Google Play Integrity token bound to a server-derived session nonce.
 */
fun interface PlayIntegrityTokenProvider {
    /**
     * Request a Play Integrity token for [nonce] (43-char URL-safe base64 SHA-256).
     * Returns `null` when Play Services or attestation is unavailable.
     */
    fun requestToken(nonce: String): String?
}

/**
 * Fallback provider returning no attestation token (for local dev or unsupported devices).
 */
object NoOpPlayIntegrityProvider : PlayIntegrityTokenProvider {
    override fun requestToken(nonce: String): String? = null
}
