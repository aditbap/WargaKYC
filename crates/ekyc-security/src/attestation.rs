//! Server-side Google Play Integrity attestation token verification (`T3.4`).
//!
//! Validates decoded Play Integrity verdicts (package name, session-bound nonce,
//! token freshness, app recognition, signing certificate digest allowlist, and
//! device integrity verdicts). Raw integrity tokens and OAuth bearer tokens are
//! never included in debug output or error messages.

use crate::error::SecurityError;
use async_trait::async_trait;
use base64::Engine;
use base64::engine::general_purpose::URL_SAFE_NO_PAD;
use ekyc_core::{Redacted, SessionId};
use serde::{Deserialize, Serialize};
use sha2::{Digest, Sha256};
use subtle::ConstantTimeEq;
use time::OffsetDateTime;

/// Default Google Play Integrity API base URL.
pub const DEFAULT_PLAY_INTEGRITY_API_URL: &str = "https://playintegrity.googleapis.com";

/// Default maximum accepted age for a Play Integrity token (`5` minutes).
pub const DEFAULT_MAX_TOKEN_AGE_SECS: u64 = 300;

/// Compute the expected Play Integrity nonce binding a verification session and
/// its active challenge nonce.
///
/// Output is 43 URL-safe base64 characters (SHA-256 digest without padding),
/// satisfying Google Play Integrity's 16..500 byte web-safe base64 requirement.
#[must_use]
pub fn expected_play_integrity_nonce(session_id: &SessionId, challenge_nonce_b64: &str) -> String {
    let mut hasher = Sha256::new();
    hasher.update(session_id.to_string().as_bytes());
    hasher.update(b":");
    hasher.update(challenge_nonce_b64.as_bytes());
    URL_SAFE_NO_PAD.encode(hasher.finalize())
}

/// Configuration for [`HttpPlayIntegrityVerifier`] and [`evaluate_play_integrity_payload`].
#[derive(Debug, Clone)]
pub struct PlayIntegrityConfig {
    /// Expected Android application package name (e.g. `"id.ekyc.demo"`).
    pub package_name: String,
    /// Base URL for the Play Integrity API (overrideable for testing).
    pub api_base_url: String,
    /// OAuth 2.0 bearer access token for calling `v1:decodeIntegrityToken`.
    pub access_token: Redacted<String>,
    /// Optional allowlist of Base64URL/Base64 SHA-256 app signing certificate digests.
    pub allowed_cert_sha256_digests: Vec<String>,
    /// Maximum allowed age (in seconds) of `requestDetails.timestampMillis`.
    pub max_token_age_secs: u64,
    /// When `true`, requires `MEETS_STRONG_INTEGRITY` instead of `MEETS_DEVICE_INTEGRITY`.
    pub require_strong_integrity: bool,
}

impl PlayIntegrityConfig {
    /// Create a default configuration targeting the official Google Play Integrity API.
    #[must_use]
    pub fn new(package_name: impl Into<String>, access_token: Redacted<String>) -> Self {
        Self {
            package_name: package_name.into(),
            api_base_url: DEFAULT_PLAY_INTEGRITY_API_URL.to_owned(),
            access_token,
            allowed_cert_sha256_digests: Vec::new(),
            max_token_age_secs: DEFAULT_MAX_TOKEN_AGE_SECS,
            require_strong_integrity: false,
        }
    }
}

/// Outer JSON response returned by `POST /v1/{package}:decodeIntegrityToken`.
#[derive(Debug, Clone, Deserialize, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct DecodeIntegrityTokenResponse {
    /// Decoded token payload containing request, app, device, and account verdicts.
    pub token_payload_external: PlayIntegrityPayload,
}

/// Decoded Google Play Integrity token payload.
#[derive(Debug, Clone, Default, Deserialize, Serialize)]
#[serde(rename_all = "camelCase", default)]
pub struct PlayIntegrityPayload {
    /// Request binding metadata (package name, nonce, timestamp).
    pub request_details: RequestDetails,
    /// Application identity and signing certificate verdict.
    pub app_integrity: AppIntegrity,
    /// Device hardware/OS integrity verdict.
    pub device_integrity: DeviceIntegrity,
    /// Play Store licensing account details (optional).
    pub account_details: Option<AccountDetails>,
}

/// Request metadata inside [`PlayIntegrityPayload`].
#[derive(Debug, Clone, Default, Deserialize, Serialize)]
#[serde(rename_all = "camelCase", default)]
pub struct RequestDetails {
    /// Package name of the requesting Android app.
    pub request_package_name: Option<String>,
    /// Client-supplied web-safe base64 nonce.
    pub nonce: Option<String>,
    /// Server-side request timestamp in milliseconds since Unix epoch (JSON string per Google API).
    pub timestamp_millis: Option<String>,
}

/// Application integrity section inside [`PlayIntegrityPayload`].
#[derive(Debug, Clone, Default, Deserialize, Serialize)]
#[serde(rename_all = "camelCase", default)]
pub struct AppIntegrity {
    /// Verdict (`PLAY_RECOGNIZED`, `UNRECOGNIZED_VERSION`, `UNEVALUATED`).
    pub app_recognition_verdict: Option<String>,
    /// Package name observed by Play Integrity.
    pub package_name: Option<String>,
    /// Base64/Base64URL SHA-256 digests of the app signing certificates.
    pub certificate_sha256_digest: Vec<String>,
}

/// Device integrity section inside [`PlayIntegrityPayload`].
#[derive(Debug, Clone, Default, Deserialize, Serialize)]
#[serde(rename_all = "camelCase", default)]
pub struct DeviceIntegrity {
    /// Verdicts such as `MEETS_BASIC_INTEGRITY`, `MEETS_DEVICE_INTEGRITY`, `MEETS_STRONG_INTEGRITY`.
    pub device_recognition_verdict: Vec<String>,
}

/// Account licensing section inside [`PlayIntegrityPayload`].
#[derive(Debug, Clone, Default, Deserialize, Serialize)]
#[serde(rename_all = "camelCase", default)]
pub struct AccountDetails {
    /// Licensing verdict (`LICENSED`, `UNLICENSED`, `UNEVALUATED`).
    pub app_licensing_verdict: Option<String>,
}

/// Normalized server-side verification verdict for a Play Integrity token.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct PlayIntegrityVerdict {
    /// `true` only when every configured integrity check passed.
    pub attested: bool,
    /// Package name echoed from the decoded payload, if present.
    pub package_name: Option<String>,
    /// App recognition verdict string, if present.
    pub app_recognition_verdict: Option<String>,
    /// Device recognition verdicts reported by Google Play.
    pub device_recognition_verdicts: Vec<String>,
    /// Machine-readable rejection reasons when `attested == false`.
    pub rejection_reasons: Vec<String>,
}

/// Evaluate a decoded [`PlayIntegrityPayload`] against `config`, optional `expected_nonce`,
/// and current Unix timestamp in milliseconds (`now_millis`).
#[must_use]
pub fn evaluate_play_integrity_payload(
    payload: &PlayIntegrityPayload,
    config: &PlayIntegrityConfig,
    expected_nonce: Option<&str>,
    now_millis: i64,
) -> PlayIntegrityVerdict {
    let mut rejection_reasons = Vec::new();
    let expected_pkg = config.package_name.trim();

    let req_pkg = payload
        .request_details
        .request_package_name
        .as_deref()
        .map(str::trim);
    let app_pkg = payload.app_integrity.package_name.as_deref().map(str::trim);

    if expected_pkg.is_empty() || req_pkg != Some(expected_pkg) {
        rejection_reasons.push("package_name_mismatch".to_owned());
    } else if let Some(pkg) = app_pkg
        && pkg != expected_pkg
    {
        rejection_reasons.push("app_package_name_mismatch".to_owned());
    }

    if let Some(expected) = expected_nonce {
        let actual = payload.request_details.nonce.as_deref().unwrap_or("");
        let matches = actual.len() == expected.len()
            && bool::from(actual.as_bytes().ct_eq(expected.as_bytes()));
        if !matches {
            rejection_reasons.push("nonce_mismatch".to_owned());
        }
    }

    match payload
        .request_details
        .timestamp_millis
        .as_deref()
        .and_then(|raw| raw.trim().parse::<i64>().ok())
    {
        Some(ts_ms) => {
            let max_age_ms = i64::try_from(config.max_token_age_secs)
                .unwrap_or(i64::MAX / 1_000)
                .saturating_mul(1_000);
            let delta = now_millis.saturating_sub(ts_ms).abs();
            if delta > max_age_ms {
                rejection_reasons.push("token_expired".to_owned());
            }
        }
        None => {
            rejection_reasons.push("missing_timestamp".to_owned());
        }
    }

    let app_verdict = payload
        .app_integrity
        .app_recognition_verdict
        .as_deref()
        .map(str::trim);
    if app_verdict != Some("PLAY_RECOGNIZED") {
        rejection_reasons.push("app_not_play_recognized".to_owned());
    }

    if !config.allowed_cert_sha256_digests.is_empty() {
        let normalized_allowed: Vec<String> = config
            .allowed_cert_sha256_digests
            .iter()
            .map(|d| normalize_cert_digest(d))
            .collect();
        let cert_ok = payload
            .app_integrity
            .certificate_sha256_digest
            .iter()
            .any(|d| normalized_allowed.contains(&normalize_cert_digest(d)));
        if !cert_ok {
            rejection_reasons.push("certificate_digest_mismatch".to_owned());
        }
    }

    let device_verdicts = &payload.device_integrity.device_recognition_verdict;
    let has_strong = device_verdicts
        .iter()
        .any(|v| v == "MEETS_STRONG_INTEGRITY");
    let has_device = device_verdicts
        .iter()
        .any(|v| v == "MEETS_DEVICE_INTEGRITY");

    let device_ok = if config.require_strong_integrity {
        has_strong
    } else {
        has_strong || has_device
    };
    if !device_ok {
        rejection_reasons.push("device_integrity_failed".to_owned());
    }

    PlayIntegrityVerdict {
        attested: rejection_reasons.is_empty(),
        package_name: req_pkg.map(str::to_owned),
        app_recognition_verdict: app_verdict.map(str::to_owned),
        device_recognition_verdicts: device_verdicts.clone(),
        rejection_reasons,
    }
}

fn normalize_cert_digest(raw: &str) -> String {
    raw.trim().replace('+', "-").replace('/', "_")
}

/// Server-side verifier trait for Google Play Integrity tokens.
#[async_trait]
pub trait PlayIntegrityVerifier: Send + Sync {
    /// Decode and validate `token` against the configured package/certificate policy and
    /// optional `expected_nonce`.
    async fn verify(
        &self,
        token: &str,
        expected_nonce: Option<&str>,
    ) -> Result<PlayIntegrityVerdict, SecurityError>;
}

/// HTTP-backed [`PlayIntegrityVerifier`] calling Google Play Integrity's
/// `v1/{package_name}:decodeIntegrityToken` endpoint.
#[derive(Clone)]
pub struct HttpPlayIntegrityVerifier {
    config: PlayIntegrityConfig,
    client: reqwest::Client,
}

impl HttpPlayIntegrityVerifier {
    /// Build a new verifier with a bounded 10-second HTTP timeout.
    pub fn new(config: PlayIntegrityConfig) -> Result<Self, SecurityError> {
        if config.package_name.trim().is_empty() {
            return Err(SecurityError::Attestation(
                "play integrity package_name must not be empty".to_owned(),
            ));
        }
        if config.access_token.expose().trim().is_empty() {
            return Err(SecurityError::Attestation(
                "play integrity access_token must not be empty".to_owned(),
            ));
        }
        let client = reqwest::Client::builder()
            .timeout(std::time::Duration::from_secs(10))
            .build()
            .map_err(|_| {
                SecurityError::Attestation("failed to construct HTTP client".to_owned())
            })?;
        Ok(Self { config, client })
    }
}

#[async_trait]
impl PlayIntegrityVerifier for HttpPlayIntegrityVerifier {
    async fn verify(
        &self,
        token: &str,
        expected_nonce: Option<&str>,
    ) -> Result<PlayIntegrityVerdict, SecurityError> {
        let trimmed = token.trim();
        if trimmed.is_empty() {
            return Err(SecurityError::Attestation(
                "empty play integrity token".to_owned(),
            ));
        }

        let base = self.config.api_base_url.trim_end_matches('/');
        let pkg = self.config.package_name.trim();
        let url = format!("{base}/v1/{pkg}:decodeIntegrityToken");

        let resp = self
            .client
            .post(&url)
            .bearer_auth(self.config.access_token.expose())
            .json(&serde_json::json!({ "integrity_token": trimmed }))
            .send()
            .await
            .map_err(|_| {
                SecurityError::Attestation("play integrity decode request failed".to_owned())
            })?;

        let status = resp.status();
        if !status.is_success() {
            return Err(SecurityError::Attestation(format!(
                "play integrity API returned HTTP {}",
                status.as_u16()
            )));
        }

        let decoded: DecodeIntegrityTokenResponse = resp.json().await.map_err(|_| {
            SecurityError::Attestation("invalid play integrity response payload".to_owned())
        })?;

        let now_millis =
            i64::try_from(OffsetDateTime::now_utc().unix_timestamp_nanos() / 1_000_000)
                .unwrap_or(i64::MAX);
        Ok(evaluate_play_integrity_payload(
            &decoded.token_payload_external,
            &self.config,
            expected_nonce,
            now_millis,
        ))
    }
}

/// Default maximum accepted age for an Apple App Attest token (`5` minutes).
pub const DEFAULT_APP_ATTEST_MAX_AGE_SECS: u64 = 300;

/// Compute the expected Apple App Attest client data hash binding a verification
/// session and its active challenge nonce.
///
/// Output is 43 URL-safe base64 characters (SHA-256 digest without padding).
#[must_use]
pub fn expected_app_attest_client_data_hash(
    session_id: &SessionId,
    challenge_nonce_b64: &str,
) -> String {
    let mut hasher = Sha256::new();
    hasher.update(session_id.to_string().as_bytes());
    hasher.update(b":");
    hasher.update(challenge_nonce_b64.as_bytes());
    URL_SAFE_NO_PAD.encode(hasher.finalize())
}

/// Configuration for [`HttpAppAttestVerifier`] and [`evaluate_app_attest_payload`].
#[derive(Debug, Clone)]
pub struct AppAttestConfig {
    /// Apple Developer Team ID (10-character prefix in `appID`).
    pub team_id: String,
    /// iOS application bundle identifier (e.g. `"id.ekyc.demo"`).
    pub bundle_id: String,
    /// Base URL for the backend App Attest CBOR/X.509 verification endpoint.
    pub verifier_api_url: String,
    /// Optional OAuth/API bearer token sent to `verifier_api_url`.
    pub bearer_token: Option<Redacted<String>>,
    /// Allow Apple App Attest `"development"` environment (MUST be `false` in `prod`).
    pub allow_development_environment: bool,
    /// Maximum allowed age (in seconds) of the decoded attestation timestamp.
    pub max_token_age_secs: u64,
}

impl AppAttestConfig {
    /// Expected Apple App ID (`"{team_id}.{bundle_id}"`).
    #[must_use]
    pub fn expected_app_id(&self) -> String {
        format!("{}.{}", self.team_id.trim(), self.bundle_id.trim())
    }
}

/// Decoded Apple App Attest verification payload returned by an App Attest decoder service.
#[derive(Debug, Clone, Default, Deserialize, Serialize)]
#[serde(default)]
pub struct AppAttestDecodedPayload {
    /// App ID (`"{team_id}.{bundle_id}"`) extracted from the attestation.
    pub app_id: Option<String>,
    /// Base64URL SHA-256 hash of the Relying Party ID (`app_id`) from `authenticatorData`.
    pub rp_id_hash_b64: Option<String>,
    /// Client data hash (43-char URL-safe base64 SHA-256) bound to session + challenge.
    pub client_data_hash: Option<String>,
    /// Environment reported by AAGUID (`"production"`, `"development"`, or `"simulator"`).
    pub environment: Option<String>,
    /// Whether the Apple App Attest X.509 certificate chain validated against Apple Root CA.
    pub certificate_chain_valid: bool,
    /// Whether the attestation/assertion signature validated over `authenticatorData || clientDataHash`.
    pub signature_valid: bool,
    /// Whether a non-empty App Attest `key_id` was present.
    pub key_id_present: bool,
    /// Attestation creation/assertion timestamp in Unix milliseconds.
    pub timestamp_millis: Option<i64>,
}

/// Normalized server-side verification verdict for an Apple App Attest token.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct AppAttestVerdict {
    /// `true` only when every configured App Attest check passed.
    pub attested: bool,
    /// App ID echoed from the decoded payload, if present.
    pub app_id: Option<String>,
    /// Whether a key ID was present.
    pub key_id_present: bool,
    /// Environment reported by the decoded payload, if present.
    pub environment: Option<String>,
    /// Machine-readable rejection reasons when `attested == false`.
    pub rejection_reasons: Vec<String>,
}

/// Evaluate a decoded [`AppAttestDecodedPayload`] against `config`, optional
/// `expected_client_data_hash`, and current Unix timestamp in milliseconds (`now_millis`).
#[must_use]
pub fn evaluate_app_attest_payload(
    payload: &AppAttestDecodedPayload,
    config: &AppAttestConfig,
    expected_client_data_hash: Option<&str>,
    now_millis: i64,
) -> AppAttestVerdict {
    let mut rejection_reasons = Vec::new();
    let expected_app_id = config.expected_app_id();
    let actual_app_id = payload.app_id.as_deref().map(str::trim);

    if config.team_id.trim().is_empty()
        || config.bundle_id.trim().is_empty()
        || actual_app_id != Some(expected_app_id.as_str())
    {
        rejection_reasons.push("app_id_mismatch".to_owned());
    }

    if let Some(rp_hash) = payload.rp_id_hash_b64.as_deref().map(str::trim) {
        let expected_rp_hash = URL_SAFE_NO_PAD.encode(Sha256::digest(expected_app_id.as_bytes()));
        let trimmed = rp_hash.trim_end_matches('=');
        let matches = trimmed.len() == expected_rp_hash.len()
            && bool::from(trimmed.as_bytes().ct_eq(expected_rp_hash.as_bytes()));
        if !matches {
            rejection_reasons.push("rp_id_hash_mismatch".to_owned());
        }
    }

    if let Some(expected_hash) = expected_client_data_hash {
        let actual = payload
            .client_data_hash
            .as_deref()
            .map(|s| s.trim().trim_end_matches('='))
            .unwrap_or("");
        let expected = expected_hash.trim().trim_end_matches('=');
        let matches = actual.len() == expected.len()
            && bool::from(actual.as_bytes().ct_eq(expected.as_bytes()));
        if !matches {
            rejection_reasons.push("client_data_hash_mismatch".to_owned());
        }
    }

    if !payload.key_id_present {
        rejection_reasons.push("missing_key_id".to_owned());
    }
    if !payload.certificate_chain_valid {
        rejection_reasons.push("invalid_certificate_chain".to_owned());
    }
    if !payload.signature_valid {
        rejection_reasons.push("invalid_signature".to_owned());
    }

    let env = payload
        .environment
        .as_deref()
        .map(str::trim)
        .map(str::to_ascii_lowercase);
    match env.as_deref() {
        Some("production") => {}
        Some("development") if config.allow_development_environment => {}
        Some("development") => {
            rejection_reasons.push("development_environment_rejected".to_owned())
        }
        Some("simulator") => rejection_reasons.push("simulator_environment_rejected".to_owned()),
        _ => rejection_reasons.push("invalid_environment".to_owned()),
    }

    match payload.timestamp_millis {
        Some(ts_ms) => {
            let max_age_ms = i64::try_from(config.max_token_age_secs)
                .unwrap_or(i64::MAX / 1_000)
                .saturating_mul(1_000);
            let delta = now_millis.saturating_sub(ts_ms).abs();
            if delta > max_age_ms {
                rejection_reasons.push("token_expired".to_owned());
            }
        }
        None => rejection_reasons.push("missing_timestamp".to_owned()),
    }

    AppAttestVerdict {
        attested: rejection_reasons.is_empty(),
        app_id: actual_app_id.map(str::to_owned),
        key_id_present: payload.key_id_present,
        environment: env,
        rejection_reasons,
    }
}

/// Server-side verifier trait for Apple App Attest tokens.
#[async_trait]
pub trait AppAttestVerifier: Send + Sync {
    /// Verify `token` against the configured Apple app policy and optional
    /// `expected_client_data_hash`.
    async fn verify(
        &self,
        token: &str,
        expected_client_data_hash: Option<&str>,
    ) -> Result<AppAttestVerdict, SecurityError>;
}

/// HTTP-backed [`AppAttestVerifier`] calling `POST {verifier_api_url}/v1/app-attest/verify`.
#[derive(Clone)]
pub struct HttpAppAttestVerifier {
    config: AppAttestConfig,
    client: reqwest::Client,
}

impl HttpAppAttestVerifier {
    /// Build a new verifier with a bounded 10-second HTTP timeout.
    pub fn new(config: AppAttestConfig) -> Result<Self, SecurityError> {
        if config.team_id.trim().is_empty() {
            return Err(SecurityError::Attestation(
                "app attest team_id must not be empty".to_owned(),
            ));
        }
        if config.bundle_id.trim().is_empty() {
            return Err(SecurityError::Attestation(
                "app attest bundle_id must not be empty".to_owned(),
            ));
        }
        if config.verifier_api_url.trim().is_empty() {
            return Err(SecurityError::Attestation(
                "app attest verifier_api_url must not be empty".to_owned(),
            ));
        }
        let client = reqwest::Client::builder()
            .timeout(std::time::Duration::from_secs(10))
            .build()
            .map_err(|_| {
                SecurityError::Attestation("failed to construct HTTP client".to_owned())
            })?;
        Ok(Self { config, client })
    }
}

#[async_trait]
impl AppAttestVerifier for HttpAppAttestVerifier {
    async fn verify(
        &self,
        token: &str,
        expected_client_data_hash: Option<&str>,
    ) -> Result<AppAttestVerdict, SecurityError> {
        let trimmed = token.trim();
        if trimmed.is_empty() {
            return Err(SecurityError::Attestation(
                "empty app attest token".to_owned(),
            ));
        }

        let base = self.config.verifier_api_url.trim_end_matches('/');
        let url = format!("{base}/v1/app-attest/verify");
        let mut req = self.client.post(&url).json(&serde_json::json!({
            "attestation_token": trimmed,
            "expected_app_id": self.config.expected_app_id(),
            "expected_client_data_hash": expected_client_data_hash,
        }));
        if let Some(bearer) = &self.config.bearer_token
            && !bearer.expose().trim().is_empty()
        {
            req = req.bearer_auth(bearer.expose());
        }

        let resp = req.send().await.map_err(|_| {
            SecurityError::Attestation("app attest verify request failed".to_owned())
        })?;

        let status = resp.status();
        if !status.is_success() {
            return Err(SecurityError::Attestation(format!(
                "app attest verifier API returned HTTP {}",
                status.as_u16()
            )));
        }

        let decoded: AppAttestDecodedPayload = resp.json().await.map_err(|_| {
            SecurityError::Attestation("invalid app attest response payload".to_owned())
        })?;

        let now_millis =
            i64::try_from(OffsetDateTime::now_utc().unix_timestamp_nanos() / 1_000_000)
                .unwrap_or(i64::MAX);
        Ok(evaluate_app_attest_payload(
            &decoded,
            &self.config,
            expected_client_data_hash,
            now_millis,
        ))
    }
}

#[cfg(test)]
#[allow(clippy::unwrap_used)]
mod tests {
    use super::*;
    use tokio::io::{AsyncReadExt, AsyncWriteExt};
    use tokio::net::TcpListener;

    fn sample_config() -> PlayIntegrityConfig {
        PlayIntegrityConfig {
            package_name: "id.ekyc.demo".to_owned(),
            api_base_url: DEFAULT_PLAY_INTEGRITY_API_URL.to_owned(),
            access_token: Redacted::new("oauth-secret-token".to_owned()),
            allowed_cert_sha256_digests: vec!["cert-digest-abc".to_owned()],
            max_token_age_secs: 300,
            require_strong_integrity: false,
        }
    }

    fn valid_payload(nonce: &str, now_ms: i64) -> PlayIntegrityPayload {
        PlayIntegrityPayload {
            request_details: RequestDetails {
                request_package_name: Some("id.ekyc.demo".to_owned()),
                nonce: Some(nonce.to_owned()),
                timestamp_millis: Some(now_ms.to_string()),
            },
            app_integrity: AppIntegrity {
                app_recognition_verdict: Some("PLAY_RECOGNIZED".to_owned()),
                package_name: Some("id.ekyc.demo".to_owned()),
                certificate_sha256_digest: vec!["cert-digest-abc".to_owned()],
            },
            device_integrity: DeviceIntegrity {
                device_recognition_verdict: vec!["MEETS_DEVICE_INTEGRITY".to_owned()],
            },
            account_details: Some(AccountDetails {
                app_licensing_verdict: Some("LICENSED".to_owned()),
            }),
        }
    }

    #[test]
    fn expected_nonce_is_deterministic_43_char_b64url() {
        let sid: SessionId = "ses_01JF3K8Z9Q0000000000000000".parse().unwrap();
        let n1 = expected_play_integrity_nonce(&sid, "abcDEF_123-xyz");
        let n2 = expected_play_integrity_nonce(&sid, "abcDEF_123-xyz");
        let n3 = expected_play_integrity_nonce(&sid, "different-nonce");
        assert_eq!(n1, n2);
        assert_ne!(n1, n3);
        assert_eq!(n1.len(), 43);
        assert!(!n1.contains('='));
    }

    #[test]
    fn evaluate_accepts_device_and_strong_integrity() {
        let cfg = sample_config();
        let now_ms = 1_765_330_000_000;
        let payload = valid_payload("expected-nonce", now_ms - 5_000);
        let verdict =
            evaluate_play_integrity_payload(&payload, &cfg, Some("expected-nonce"), now_ms);
        assert!(verdict.attested);
        assert!(verdict.rejection_reasons.is_empty());

        let mut strong_cfg = cfg.clone();
        strong_cfg.require_strong_integrity = true;
        let fail_strong =
            evaluate_play_integrity_payload(&payload, &strong_cfg, Some("expected-nonce"), now_ms);
        assert!(!fail_strong.attested);
        assert_eq!(
            fail_strong.rejection_reasons,
            vec!["device_integrity_failed"]
        );

        let mut strong_payload = payload;
        strong_payload.device_integrity.device_recognition_verdict =
            vec!["MEETS_STRONG_INTEGRITY".to_owned()];
        let pass_strong = evaluate_play_integrity_payload(
            &strong_payload,
            &strong_cfg,
            Some("expected-nonce"),
            now_ms,
        );
        assert!(pass_strong.attested);
    }

    #[test]
    fn evaluate_rejects_mismatch_expired_emulator_and_cert() {
        let cfg = sample_config();
        let now_ms = 1_765_330_000_000;
        let mut payload = valid_payload("wrong-nonce", now_ms - 600_000);
        payload.request_details.request_package_name = Some("com.evil.clone".to_owned());
        payload.app_integrity.app_recognition_verdict = Some("UNRECOGNIZED_VERSION".to_owned());
        payload.app_integrity.certificate_sha256_digest = vec!["bad-cert".to_owned()];
        payload.device_integrity.device_recognition_verdict = vec![];

        let verdict =
            evaluate_play_integrity_payload(&payload, &cfg, Some("expected-nonce"), now_ms);
        assert!(!verdict.attested);
        for reason in [
            "package_name_mismatch",
            "nonce_mismatch",
            "token_expired",
            "app_not_play_recognized",
            "certificate_digest_mismatch",
            "device_integrity_failed",
        ] {
            assert!(
                verdict.rejection_reasons.iter().any(|r| r == reason),
                "missing expected reason '{reason}' in {:?}",
                verdict.rejection_reasons
            );
        }
    }

    #[tokio::test]
    async fn http_verifier_decodes_valid_and_fails_closed_without_leaking() {
        let now_ms =
            i64::try_from(OffsetDateTime::now_utc().unix_timestamp_nanos() / 1_000_000).unwrap();
        let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let addr = listener.local_addr().unwrap();

        let body_ok = serde_json::to_string(&DecodeIntegrityTokenResponse {
            token_payload_external: valid_payload("nonce-ok", now_ms),
        })
        .unwrap();

        let server = tokio::spawn(async move {
            // Request 1: 200 OK
            let (mut sock, _) = listener.accept().await.unwrap();
            let mut buf = [0_u8; 4096];
            let n = sock.read(&mut buf).await.unwrap();
            let req = String::from_utf8_lossy(&buf[..n]);
            assert!(req.contains("POST /v1/id.ekyc.demo:decodeIntegrityToken"));
            assert!(
                req.contains("authorization: Bearer oauth-secret-token")
                    || req.contains("Authorization: Bearer oauth-secret-token")
            );
            let resp = format!(
                "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{}",
                body_ok.len(),
                body_ok
            );
            sock.write_all(resp.as_bytes()).await.unwrap();

            // Request 2: 403 Forbidden with sensitive body
            let (mut sock2, _) = listener.accept().await.unwrap();
            let _ = sock2.read(&mut buf).await.unwrap();
            let secret_body = "upstream-secret-detail-xyz";
            let resp2 = format!(
                "HTTP/1.1 403 Forbidden\r\nContent-Type: text/plain\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{}",
                secret_body.len(),
                secret_body
            );
            sock2.write_all(resp2.as_bytes()).await.unwrap();
        });

        let mut cfg = sample_config();
        cfg.api_base_url = format!("http://{addr}");
        let verifier = HttpPlayIntegrityVerifier::new(cfg).unwrap();

        let ok = verifier
            .verify("raw-integrity-token-1", Some("nonce-ok"))
            .await
            .unwrap();
        assert!(ok.attested);

        let err = verifier
            .verify("raw-integrity-token-2", Some("nonce-ok"))
            .await
            .unwrap_err();
        let msg = err.to_string();
        assert!(msg.contains("403"), "expected status code in error: {msg}");
        assert!(!msg.contains("upstream-secret-detail-xyz"));
        assert!(!msg.contains("raw-integrity-token-2"));
        assert!(!msg.contains("oauth-secret-token"));

        server.await.unwrap();
    }

    fn sample_app_attest_config() -> AppAttestConfig {
        AppAttestConfig {
            team_id: "TEAM123456".to_owned(),
            bundle_id: "id.ekyc.demo".to_owned(),
            verifier_api_url: "http://127.0.0.1:0".to_owned(),
            bearer_token: Some(Redacted::new("app-attest-bearer-secret".to_owned())),
            allow_development_environment: false,
            max_token_age_secs: 300,
        }
    }

    fn valid_app_attest_payload(client_data_hash: &str, now_ms: i64) -> AppAttestDecodedPayload {
        let rp_id_hash_b64 = URL_SAFE_NO_PAD.encode(Sha256::digest(b"TEAM123456.id.ekyc.demo"));
        AppAttestDecodedPayload {
            app_id: Some("TEAM123456.id.ekyc.demo".to_owned()),
            rp_id_hash_b64: Some(rp_id_hash_b64),
            client_data_hash: Some(client_data_hash.to_owned()),
            environment: Some("production".to_owned()),
            certificate_chain_valid: true,
            signature_valid: true,
            key_id_present: true,
            timestamp_millis: Some(now_ms),
        }
    }

    #[test]
    fn app_attest_client_data_hash_is_deterministic_43_char_b64url() {
        let sid: SessionId = "ses_01JF3K8Z9Q0000000000000000".parse().unwrap();
        let h1 = expected_app_attest_client_data_hash(&sid, "iosNonce_123-abc");
        let h2 = expected_app_attest_client_data_hash(&sid, "iosNonce_123-abc");
        let h3 = expected_app_attest_client_data_hash(&sid, "other-nonce");
        assert_eq!(h1, h2);
        assert_ne!(h1, h3);
        assert_eq!(h1.len(), 43);
        assert!(!h1.contains('='));
    }

    #[test]
    fn evaluate_app_attest_accepts_production_and_rejects_dev_sim_and_tampered() {
        let cfg = sample_app_attest_config();
        let now_ms = 1_765_330_000_000;
        let prod = valid_app_attest_payload("expected-hash", now_ms - 1_000);
        assert!(evaluate_app_attest_payload(&prod, &cfg, Some("expected-hash"), now_ms).attested);

        let mut dev = prod.clone();
        dev.environment = Some("development".to_owned());
        assert!(!evaluate_app_attest_payload(&dev, &cfg, Some("expected-hash"), now_ms).attested);
        let mut dev_cfg = cfg.clone();
        dev_cfg.allow_development_environment = true;
        assert!(
            evaluate_app_attest_payload(&dev, &dev_cfg, Some("expected-hash"), now_ms).attested
        );

        let mut sim = prod.clone();
        sim.environment = Some("simulator".to_owned());
        let sim_verdict =
            evaluate_app_attest_payload(&sim, &dev_cfg, Some("expected-hash"), now_ms);
        assert!(!sim_verdict.attested);
        assert!(
            sim_verdict
                .rejection_reasons
                .contains(&"simulator_environment_rejected".to_owned())
        );

        let bad = AppAttestDecodedPayload {
            app_id: Some("WRONG.bundle".to_owned()),
            rp_id_hash_b64: Some("wrong-rp-hash".to_owned()),
            client_data_hash: Some("wrong-hash".to_owned()),
            environment: Some("unknown".to_owned()),
            certificate_chain_valid: false,
            signature_valid: false,
            key_id_present: false,
            timestamp_millis: Some(now_ms - 900_000),
        };
        let verdict = evaluate_app_attest_payload(&bad, &cfg, Some("expected-hash"), now_ms);
        assert!(!verdict.attested);
        for reason in [
            "app_id_mismatch",
            "rp_id_hash_mismatch",
            "client_data_hash_mismatch",
            "missing_key_id",
            "invalid_certificate_chain",
            "invalid_signature",
            "invalid_environment",
            "token_expired",
        ] {
            assert!(
                verdict.rejection_reasons.iter().any(|r| r == reason),
                "missing expected reason '{reason}' in {:?}",
                verdict.rejection_reasons
            );
        }
    }

    #[tokio::test]
    async fn http_app_attest_verifier_decodes_and_fails_closed_without_leaking() {
        let now_ms =
            i64::try_from(OffsetDateTime::now_utc().unix_timestamp_nanos() / 1_000_000).unwrap();
        let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let addr = listener.local_addr().unwrap();
        let ok_body = serde_json::to_string(&valid_app_attest_payload("hash-ok", now_ms)).unwrap();

        let server = tokio::spawn(async move {
            let (mut sock, _) = listener.accept().await.unwrap();
            let mut buf = [0_u8; 4096];
            let n = sock.read(&mut buf).await.unwrap();
            let req = String::from_utf8_lossy(&buf[..n]);
            assert!(req.contains("POST /v1/app-attest/verify"));
            assert!(
                req.contains("authorization: Bearer app-attest-bearer-secret")
                    || req.contains("Authorization: Bearer app-attest-bearer-secret")
            );
            let resp = format!(
                "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{}",
                ok_body.len(),
                ok_body
            );
            sock.write_all(resp.as_bytes()).await.unwrap();

            let (mut sock2, _) = listener.accept().await.unwrap();
            let _ = sock2.read(&mut buf).await.unwrap();
            let secret_body = "app-attest-upstream-secret";
            let resp2 = format!(
                "HTTP/1.1 403 Forbidden\r\nContent-Type: text/plain\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{}",
                secret_body.len(),
                secret_body
            );
            sock2.write_all(resp2.as_bytes()).await.unwrap();
        });

        let mut cfg = sample_app_attest_config();
        cfg.verifier_api_url = format!("http://{addr}");
        let verifier = HttpAppAttestVerifier::new(cfg).unwrap();

        let ok = verifier
            .verify("raw-app-attest-token-1", Some("hash-ok"))
            .await
            .unwrap();
        assert!(ok.attested);

        let err = verifier
            .verify("raw-app-attest-token-2", Some("hash-ok"))
            .await
            .unwrap_err();
        let msg = err.to_string();
        assert!(msg.contains("403"), "expected status code in error: {msg}");
        assert!(!msg.contains("app-attest-upstream-secret"));
        assert!(!msg.contains("raw-app-attest-token-2"));
        assert!(!msg.contains("app-attest-bearer-secret"));

        server.await.unwrap();
    }
}
