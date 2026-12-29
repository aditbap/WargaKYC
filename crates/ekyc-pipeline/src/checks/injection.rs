//! Stream replay, timing, and virtual camera injection detection check node.

use crate::checks::{outcome_error, outcome_fail, outcome_inconclusive, outcome_pass};
use crate::context::CheckContext;
use crate::dag::Check;
use async_trait::async_trait;
use ekyc_core::{CheckId, CheckOutcome, ReasonCode, Workflow};
use ekyc_face::{CaptureSignalsInput, InjectionDetector, InjectionInput};
use ekyc_security::attestation::{
    expected_app_attest_client_data_hash, expected_play_integrity_nonce,
};
use serde_json::json;
use std::time::Instant;

/// Runs [`InjectionDetector`] against decoded selfie frame perceptual hashes, capture timestamps,
/// and optional untrusted client telemetry (`capture_signals`).
pub struct InjectionCheck;

const DEPS: &[CheckId] = &[CheckId::Integrity];

#[async_trait]
impl Check for InjectionCheck {
    fn id(&self) -> CheckId {
        CheckId::Injection
    }

    fn depends_on(&self) -> &[CheckId] {
        DEPS
    }

    async fn run(&self, ctx: &CheckContext) -> CheckOutcome {
        let start = Instant::now();

        if matches!(ctx.workflow, Workflow::KtpOnly) {
            return outcome_inconclusive(
                CheckId::Injection,
                None,
                Vec::new(),
                json!({ "skipped": "ktp_only_workflow" }),
                start,
            );
        }

        let signals: Option<CaptureSignalsInput> = match &ctx.capture_signals {
            Some(raw) => match serde_json::from_value(raw.clone()) {
                Ok(parsed) => Some(parsed),
                Err(err) => {
                    return outcome_error(
                        CheckId::Injection,
                        &format!("invalid capture_signals payload: {err}"),
                        start,
                    );
                }
            },
            None => None,
        };

        let mut meta_sorted = ctx.selfie_frame_meta.clone();
        meta_sorted.sort_by_key(|m| m.index);
        let timestamps_ms: Vec<u64> = meta_sorted.iter().map(|m| m.ts_ms).collect();

        let phashes = {
            let artifacts = ctx.artifacts.read().await;
            artifacts.selfie_phashes.clone()
        };

        let mut attested = ctx.capture_attested;
        let mut play_integrity_summary: Option<serde_json::Value> = None;
        let mut app_attest_summary: Option<serde_json::Value> = None;
        let mut extra_indicators: Vec<String> = Vec::new();
        let mut extra_score: f32 = 0.0;

        if let Some(att) = signals.as_ref().and_then(|s| s.attestation.as_ref()) {
            let att_type = att.attestation_type.as_deref().unwrap_or("");
            if let Some(verifier) = &ctx.engines.play_integrity_verifier
                && att_type.eq_ignore_ascii_case("play_integrity")
            {
                let expected_nonce = ctx
                    .challenge_nonce
                    .as_deref()
                    .map(|n| expected_play_integrity_nonce(&ctx.session_id, n));
                let token = att.token.as_deref().map(str::trim).unwrap_or("");
                if token.is_empty() {
                    attested = false;
                    extra_indicators.push("play_integrity_failed".to_owned());
                    extra_indicators.push("play_integrity_missing_token".to_owned());
                    extra_score += 0.55;
                    play_integrity_summary = Some(json!({
                        "verified": false,
                        "rejection_reasons": ["missing_token"],
                    }));
                } else {
                    match verifier.verify(token, expected_nonce.as_deref()).await {
                        Ok(verdict) => {
                            attested = verdict.attested;
                            play_integrity_summary = Some(json!({
                                "verified": verdict.attested,
                                "package_name": verdict.package_name,
                                "app_recognition_verdict": verdict.app_recognition_verdict,
                                "device_recognition_verdicts": verdict.device_recognition_verdicts,
                                "rejection_reasons": verdict.rejection_reasons,
                            }));
                            if !verdict.attested {
                                extra_indicators.push("play_integrity_failed".to_owned());
                                extra_score += 0.55;
                            }
                        }
                        Err(_) => {
                            attested = false;
                            extra_indicators.push("play_integrity_failed".to_owned());
                            extra_indicators.push("play_integrity_verification_error".to_owned());
                            extra_score += 0.55;
                            play_integrity_summary = Some(json!({
                                "verified": false,
                                "rejection_reasons": ["verification_error"],
                            }));
                        }
                    }
                }
            } else if let Some(verifier) = &ctx.engines.app_attest_verifier
                && att_type.eq_ignore_ascii_case("app_attest")
            {
                let expected_hash = ctx
                    .challenge_nonce
                    .as_deref()
                    .map(|n| expected_app_attest_client_data_hash(&ctx.session_id, n));
                let token = att.token.as_deref().map(str::trim).unwrap_or("");
                if token.is_empty() {
                    attested = false;
                    extra_indicators.push("app_attest_failed".to_owned());
                    extra_indicators.push("app_attest_missing_token".to_owned());
                    extra_score += 0.55;
                    app_attest_summary = Some(json!({
                        "verified": false,
                        "rejection_reasons": ["missing_token"],
                    }));
                } else {
                    match verifier.verify(token, expected_hash.as_deref()).await {
                        Ok(verdict) => {
                            attested = verdict.attested;
                            app_attest_summary = Some(json!({
                                "verified": verdict.attested,
                                "app_id": verdict.app_id,
                                "key_id_present": verdict.key_id_present,
                                "environment": verdict.environment,
                                "rejection_reasons": verdict.rejection_reasons,
                            }));
                            if !verdict.attested {
                                extra_indicators.push("app_attest_failed".to_owned());
                                extra_score += 0.55;
                            }
                        }
                        Err(_) => {
                            attested = false;
                            extra_indicators.push("app_attest_failed".to_owned());
                            extra_indicators.push("app_attest_verification_error".to_owned());
                            extra_score += 0.55;
                            app_attest_summary = Some(json!({
                                "verified": false,
                                "rejection_reasons": ["verification_error"],
                            }));
                        }
                    }
                }
            }
        }

        let mut report = InjectionDetector::default().analyze(&InjectionInput {
            phashes: &phashes,
            timestamps_ms: &timestamps_ms,
            signals: signals.as_ref(),
            attested,
        });

        if !extra_indicators.is_empty() {
            for ind in extra_indicators {
                if !report.indicators.contains(&ind) {
                    report.indicators.push(ind);
                }
            }
            report.detected = true;
            report.score = (report.score + extra_score).clamp(0.0, 1.0);
            if let Some(obj) = report.details.as_object_mut() {
                obj.insert("indicators".to_owned(), json!(report.indicators));
            }
        }
        if let Some(summary) = play_integrity_summary
            && let Some(obj) = report.details.as_object_mut()
        {
            obj.insert("play_integrity".to_owned(), summary);
        }
        if let Some(summary) = app_attest_summary
            && let Some(obj) = report.details.as_object_mut()
        {
            obj.insert("app_attest".to_owned(), summary);
        }

        let enforce = ctx.config.enforce_injection || ctx.policy.version >= 2;
        if enforce {
            {
                let mut artifacts = ctx.artifacts.write().await;
                artifacts.injection_detected = Some(report.detected);
            }
            if report.detected {
                outcome_fail(
                    CheckId::Injection,
                    Some(report.score),
                    vec![ReasonCode::InjectionDetected],
                    report.details,
                    None,
                    start,
                )
            } else {
                outcome_pass(
                    CheckId::Injection,
                    Some(report.score),
                    report.details,
                    None,
                    start,
                )
            }
        } else {
            outcome_inconclusive(
                CheckId::Injection,
                Some(report.score),
                Vec::new(),
                report.details,
                start,
            )
        }
    }
}

#[cfg(test)]
#[allow(clippy::unwrap_used)]
mod tests {
    use super::*;
    use crate::checks::evaluate_decision_from_state;
    use ekyc_core::{CheckStatus, SelfieFrameMeta, SessionId, TenantId};
    use ekyc_decision::{Outcome, Policy};
    use std::collections::HashMap;
    use std::sync::Arc;

    const V1_YAML: &str = include_str!("../../../../policies/default-financial.v1.yaml");
    const V2_YAML: &str = include_str!("../../../../policies/default-financial.yaml");

    fn v2_policy() -> Arc<Policy> {
        Arc::new(Policy::from_yaml_str(V2_YAML).unwrap())
    }

    fn v1_policy() -> Arc<Policy> {
        Arc::new(Policy::from_yaml_str(V1_YAML).unwrap())
    }

    #[tokio::test]
    async fn v1_policy_identical_3_frames_stays_inconclusive_without_reason_codes() {
        let ctx = CheckContext::new(
            SessionId::new(),
            TenantId::new(),
            Workflow::KtpSelfie,
            v1_policy(),
        )
        .with_selfie_frame_meta(vec![
            SelfieFrameMeta {
                index: 0,
                ts_ms: 0,
                step: None,
            },
            SelfieFrameMeta {
                index: 1,
                ts_ms: 150,
                step: None,
            },
            SelfieFrameMeta {
                index: 2,
                ts_ms: 300,
                step: None,
            },
        ]);
        ctx.artifacts.write().await.selfie_phashes = vec![0xAAAA, 0xAAAA, 0xAAAA];

        let outcome = InjectionCheck.run(&ctx).await;
        assert_eq!(outcome.status, CheckStatus::Inconclusive);
        assert!(outcome.reason_codes.is_empty());
        assert_eq!(ctx.artifacts.read().await.injection_detected, None);

        let artifacts = ctx.artifacts.read().await;
        let mut outcomes = HashMap::new();
        outcomes.insert(CheckId::Injection, outcome);
        let (_signals, decision) =
            evaluate_decision_from_state(&ctx.policy, &artifacts, &outcomes, false);
        assert_eq!(decision.outcome, Outcome::Approved);
    }

    #[tokio::test]
    async fn v2_policy_enforces_replay_and_virtual_camera_rejection() {
        let ctx = CheckContext::new(
            SessionId::new(),
            TenantId::new(),
            Workflow::KtpSelfie,
            v2_policy(),
        )
        .with_selfie_frame_meta(vec![
            SelfieFrameMeta {
                index: 0,
                ts_ms: 0,
                step: None,
            },
            SelfieFrameMeta {
                index: 1,
                ts_ms: 105,
                step: None,
            },
            SelfieFrameMeta {
                index: 2,
                ts_ms: 215,
                step: None,
            },
            SelfieFrameMeta {
                index: 3,
                ts_ms: 318,
                step: None,
            },
        ])
        .with_capture_signals(json!({
            "channel": "web",
            "camera": { "label": "OBS Virtual Camera" },
            "attestation": { "type": "none", "token": "secret-tok-123" }
        }));
        ctx.artifacts.write().await.selfie_phashes = vec![
            0x0123_4567_89AB_CDEF,
            0xF123_4567_89AB_CDE0,
            0x0F0F_F0F0_1122_3344,
            0xAAAA_5555_0000_FFFF,
        ];

        let outcome = InjectionCheck.run(&ctx).await;
        assert_eq!(outcome.status, CheckStatus::Fail);
        assert_eq!(outcome.reason_codes, vec![ReasonCode::InjectionDetected]);
        assert_eq!(ctx.artifacts.read().await.injection_detected, Some(true));
        assert!(!outcome.details.to_string().contains("secret-tok-123"));

        let artifacts = ctx.artifacts.read().await;
        let mut outcomes = HashMap::new();
        outcomes.insert(CheckId::Injection, outcome);
        let (_signals, decision) =
            evaluate_decision_from_state(&ctx.policy, &artifacts, &outcomes, false);
        assert_eq!(decision.outcome, Outcome::Rejected);
        assert!(
            decision
                .reason_codes
                .contains(&ReasonCode::InjectionDetected)
        );
    }

    #[tokio::test]
    async fn v2_clean_capture_passes_and_respects_attested_flag() {
        let mut ctx = CheckContext::new(
            SessionId::new(),
            TenantId::new(),
            Workflow::SelfieOnly,
            v2_policy(),
        )
        .with_capture_attested(true)
        .with_selfie_frame_meta(vec![
            SelfieFrameMeta {
                index: 0,
                ts_ms: 0,
                step: None,
            },
            SelfieFrameMeta {
                index: 1,
                ts_ms: 102,
                step: None,
            },
            SelfieFrameMeta {
                index: 2,
                ts_ms: 215,
                step: None,
            },
            SelfieFrameMeta {
                index: 3,
                ts_ms: 309,
                step: None,
            },
        ])
        .with_capture_signals(json!({
            "channel": "ios_native",
            "camera": { "label": "Back Dual Wide Camera" }
        }));
        ctx.config.enforce_injection = true;
        ctx.artifacts.write().await.selfie_phashes = vec![
            0x0123_4567_89AB_CDEF,
            0xF123_4567_89AB_CDE0,
            0x0F0F_F0F0_1122_3344,
            0xAAAA_5555_0000_FFFF,
        ];

        let outcome = InjectionCheck.run(&ctx).await;
        assert_eq!(outcome.status, CheckStatus::Pass);
        assert!(outcome.reason_codes.is_empty());
        assert_eq!(outcome.details["attested"], json!(true));
        assert_eq!(ctx.artifacts.read().await.injection_detected, Some(false));
    }

    #[tokio::test]
    async fn ktp_only_skips_with_inconclusive() {
        let ctx = CheckContext::new(
            SessionId::new(),
            TenantId::new(),
            Workflow::KtpOnly,
            v2_policy(),
        );
        let outcome = InjectionCheck.run(&ctx).await;
        assert_eq!(outcome.status, CheckStatus::Inconclusive);
        assert!(outcome.reason_codes.is_empty());
    }

    struct MockPlayIntegrityVerifier {
        expected_nonce: Option<String>,
        verdict: ekyc_security::attestation::PlayIntegrityVerdict,
    }

    #[async_trait]
    impl ekyc_security::attestation::PlayIntegrityVerifier for MockPlayIntegrityVerifier {
        async fn verify(
            &self,
            _token: &str,
            expected_nonce: Option<&str>,
        ) -> Result<ekyc_security::attestation::PlayIntegrityVerdict, ekyc_security::SecurityError>
        {
            assert_eq!(expected_nonce, self.expected_nonce.as_deref());
            Ok(self.verdict.clone())
        }
    }

    #[tokio::test]
    async fn play_integrity_verified_token_sets_attested_true() {
        let sid = SessionId::new();
        let challenge_nonce = "challengeNonceB64Url";
        let bound_nonce = expected_play_integrity_nonce(&sid, challenge_nonce);
        let mut ctx = CheckContext::new(sid, TenantId::new(), Workflow::KtpSelfie, v2_policy())
            .with_challenge_nonce(challenge_nonce.to_owned())
            .with_selfie_frame_meta(vec![
                SelfieFrameMeta {
                    index: 0,
                    ts_ms: 0,
                    step: None,
                },
                SelfieFrameMeta {
                    index: 1,
                    ts_ms: 108,
                    step: None,
                },
                SelfieFrameMeta {
                    index: 2,
                    ts_ms: 221,
                    step: None,
                },
                SelfieFrameMeta {
                    index: 3,
                    ts_ms: 317,
                    step: None,
                },
            ])
            .with_capture_signals(json!({
                "channel": "android_native",
                "attestation": { "type": "play_integrity", "token": "tok-should-not-leak" },
                "env_flags": []
            }));
        ctx.engines.play_integrity_verifier = Some(Arc::new(MockPlayIntegrityVerifier {
            expected_nonce: Some(bound_nonce),
            verdict: ekyc_security::attestation::PlayIntegrityVerdict {
                attested: true,
                package_name: Some("id.ekyc.demo".to_owned()),
                app_recognition_verdict: Some("PLAY_RECOGNIZED".to_owned()),
                device_recognition_verdicts: vec!["MEETS_DEVICE_INTEGRITY".to_owned()],
                rejection_reasons: Vec::new(),
            },
        }));
        ctx.artifacts.write().await.selfie_phashes = vec![
            0x0123_4567_89AB_CDEF,
            0xF123_4567_89AB_CDE0,
            0x0F0F_F0F0_1122_3344,
            0xAAAA_5555_0000_FFFF,
        ];

        let outcome = InjectionCheck.run(&ctx).await;
        assert_eq!(outcome.status, CheckStatus::Pass);
        assert_eq!(outcome.details["attested"], json!(true));
        assert_eq!(outcome.details["play_integrity"]["verified"], json!(true));
        assert!(!outcome.details.to_string().contains("tok-should-not-leak"));
    }

    #[tokio::test]
    async fn play_integrity_failure_and_emulator_flag_reject_in_v2() {
        let sid = SessionId::new();
        let challenge_nonce = "challengeNonceB64Url";
        let bound_nonce = expected_play_integrity_nonce(&sid, challenge_nonce);
        let mut ctx = CheckContext::new(sid, TenantId::new(), Workflow::KtpSelfie, v2_policy())
            .with_challenge_nonce(challenge_nonce.to_owned())
            .with_selfie_frame_meta(vec![
                SelfieFrameMeta {
                    index: 0,
                    ts_ms: 0,
                    step: None,
                },
                SelfieFrameMeta {
                    index: 1,
                    ts_ms: 109,
                    step: None,
                },
                SelfieFrameMeta {
                    index: 2,
                    ts_ms: 218,
                    step: None,
                },
                SelfieFrameMeta {
                    index: 3,
                    ts_ms: 330,
                    step: None,
                },
            ])
            .with_capture_signals(json!({
                "channel": "android_native",
                "attestation": { "type": "play_integrity", "token": "emu-secret-tok" },
                "env_flags": ["emulator"]
            }));
        ctx.engines.play_integrity_verifier = Some(Arc::new(MockPlayIntegrityVerifier {
            expected_nonce: Some(bound_nonce),
            verdict: ekyc_security::attestation::PlayIntegrityVerdict {
                attested: false,
                package_name: Some("id.ekyc.demo".to_owned()),
                app_recognition_verdict: Some("UNRECOGNIZED_VERSION".to_owned()),
                device_recognition_verdicts: Vec::new(),
                rejection_reasons: vec!["device_integrity_failed".to_owned()],
            },
        }));
        ctx.artifacts.write().await.selfie_phashes = vec![
            0x0123_4567_89AB_CDEF,
            0xF123_4567_89AB_CDE0,
            0x0F0F_F0F0_1122_3344,
            0xAAAA_5555_0000_FFFF,
        ];

        let outcome = InjectionCheck.run(&ctx).await;
        assert_eq!(outcome.status, CheckStatus::Fail);
        assert_eq!(outcome.reason_codes, vec![ReasonCode::InjectionDetected]);
        assert_eq!(outcome.details["attested"], json!(false));
        let indicators = outcome.details["indicators"].as_array().unwrap();
        assert!(indicators.contains(&json!("env_flag:emulator")));
        assert!(indicators.contains(&json!("play_integrity_failed")));
        assert!(!outcome.details.to_string().contains("emu-secret-tok"));

        let artifacts = ctx.artifacts.read().await;
        let mut outcomes = HashMap::new();
        outcomes.insert(CheckId::Injection, outcome);
        let (_signals, decision) =
            evaluate_decision_from_state(&ctx.policy, &artifacts, &outcomes, false);
        assert_eq!(decision.outcome, Outcome::Rejected);
        assert!(
            decision
                .reason_codes
                .contains(&ReasonCode::InjectionDetected)
        );
    }

    struct MockAppAttestVerifier {
        expected_hash: Option<String>,
        verdict: ekyc_security::attestation::AppAttestVerdict,
    }

    #[async_trait]
    impl ekyc_security::attestation::AppAttestVerifier for MockAppAttestVerifier {
        async fn verify(
            &self,
            _token: &str,
            expected_client_data_hash: Option<&str>,
        ) -> Result<ekyc_security::attestation::AppAttestVerdict, ekyc_security::SecurityError>
        {
            assert_eq!(expected_client_data_hash, self.expected_hash.as_deref());
            Ok(self.verdict.clone())
        }
    }

    #[tokio::test]
    async fn app_attest_verified_token_sets_attested_true() {
        let sid = SessionId::new();
        let challenge_nonce = "iosChallengeNonceB64";
        let expected_hash = expected_app_attest_client_data_hash(&sid, challenge_nonce);
        let mut ctx = CheckContext::new(sid, TenantId::new(), Workflow::KtpSelfie, v2_policy())
            .with_challenge_nonce(challenge_nonce.to_owned())
            .with_selfie_frame_meta(vec![
                SelfieFrameMeta {
                    index: 0,
                    ts_ms: 0,
                    step: None,
                },
                SelfieFrameMeta {
                    index: 1,
                    ts_ms: 108,
                    step: None,
                },
                SelfieFrameMeta {
                    index: 2,
                    ts_ms: 219,
                    step: None,
                },
                SelfieFrameMeta {
                    index: 3,
                    ts_ms: 334,
                    step: None,
                },
            ])
            .with_capture_signals(json!({
                "channel": "ios_native",
                "attestation": { "type": "app_attest", "token": "ios-tok-should-not-leak" },
                "env_flags": []
            }));
        ctx.engines.app_attest_verifier = Some(Arc::new(MockAppAttestVerifier {
            expected_hash: Some(expected_hash),
            verdict: ekyc_security::attestation::AppAttestVerdict {
                attested: true,
                app_id: Some("TEAM123456.id.ekyc.demo".to_owned()),
                key_id_present: true,
                environment: Some("production".to_owned()),
                rejection_reasons: Vec::new(),
            },
        }));
        ctx.artifacts.write().await.selfie_phashes = vec![
            0x0123_4567_89AB_CDEF,
            0xF123_4567_89AB_CDE0,
            0x0F0F_F0F0_1122_3344,
            0xAAAA_5555_0000_FFFF,
        ];

        let outcome = InjectionCheck.run(&ctx).await;
        assert_eq!(outcome.status, CheckStatus::Pass);
        assert_eq!(outcome.details["attested"], json!(true));
        assert_eq!(outcome.details["app_attest"]["verified"], json!(true));
        assert!(
            !outcome
                .details
                .to_string()
                .contains("ios-tok-should-not-leak")
        );
    }

    #[tokio::test]
    async fn app_attest_failure_and_simulator_flag_reject_in_v2() {
        let sid = SessionId::new();
        let challenge_nonce = "iosChallengeNonceB64";
        let expected_hash = expected_app_attest_client_data_hash(&sid, challenge_nonce);
        let mut ctx = CheckContext::new(sid, TenantId::new(), Workflow::KtpSelfie, v2_policy())
            .with_challenge_nonce(challenge_nonce.to_owned())
            .with_selfie_frame_meta(vec![
                SelfieFrameMeta {
                    index: 0,
                    ts_ms: 0,
                    step: None,
                },
                SelfieFrameMeta {
                    index: 1,
                    ts_ms: 112,
                    step: None,
                },
                SelfieFrameMeta {
                    index: 2,
                    ts_ms: 215,
                    step: None,
                },
                SelfieFrameMeta {
                    index: 3,
                    ts_ms: 331,
                    step: None,
                },
            ])
            .with_capture_signals(json!({
                "channel": "ios_native",
                "attestation": { "type": "app_attest", "token": "sim-secret-tok" },
                "env_flags": ["emulator"]
            }));
        ctx.engines.app_attest_verifier = Some(Arc::new(MockAppAttestVerifier {
            expected_hash: Some(expected_hash),
            verdict: ekyc_security::attestation::AppAttestVerdict {
                attested: false,
                app_id: Some("TEAM123456.id.ekyc.demo".to_owned()),
                key_id_present: true,
                environment: Some("simulator".to_owned()),
                rejection_reasons: vec!["simulator_environment_rejected".to_owned()],
            },
        }));
        ctx.artifacts.write().await.selfie_phashes = vec![
            0x0123_4567_89AB_CDEF,
            0xF123_4567_89AB_CDE0,
            0x0F0F_F0F0_1122_3344,
            0xAAAA_5555_0000_FFFF,
        ];

        let outcome = InjectionCheck.run(&ctx).await;
        assert_eq!(outcome.status, CheckStatus::Fail);
        assert_eq!(outcome.reason_codes, vec![ReasonCode::InjectionDetected]);
        assert_eq!(outcome.details["attested"], json!(false));
        let indicators = outcome.details["indicators"].as_array().unwrap();
        assert!(indicators.contains(&json!("env_flag:emulator")));
        assert!(indicators.contains(&json!("app_attest_failed")));
        assert!(!outcome.details.to_string().contains("sim-secret-tok"));

        let artifacts = ctx.artifacts.read().await;
        let mut outcomes = HashMap::new();
        outcomes.insert(CheckId::Injection, outcome);
        let (_signals, decision) =
            evaluate_decision_from_state(&ctx.policy, &artifacts, &outcomes, false);
        assert_eq!(decision.outcome, Outcome::Rejected);
        assert!(
            decision
                .reason_codes
                .contains(&ReasonCode::InjectionDetected)
        );
    }
}
