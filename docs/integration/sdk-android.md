# Android SDK Integration Guide (`sdk/android`)

Native Kotlin SDK for Indonesian **KTP-el** + selfie capture with CameraX, Rust UniFFI local quality checks, emulator/injection telemetry, `X-Capture-Mac` signing, and Google Play Integrity attestation.

## 1. Modules

- **`:ekyc-core-jvm`** — pure Kotlin/JVM protocol, crypto, emulator detection, and UniFFI bridge.
- **`:ekyc-sdk`** — Android library (`minSdk 24`) with `EkycVerificationContract`, CameraX, and Play Integrity.
- **`:demo-app`** — minimal sample app demonstrating integration.

## 2. Launching the Verification Flow

Create a verification session from your **backend** (never embed your API key or secret in the Android app), pass the short-lived `session_id` and `session_token` to the app, and launch `EkycVerificationContract`:

```kotlin
import id.ekyc.sdk.android.EkycActivityResult
import id.ekyc.sdk.android.EkycConfig
import id.ekyc.sdk.android.EkycVerificationContract
import id.ekyc.sdk.core.EkycLocale
import id.ekyc.sdk.core.Workflow

private val ekycLauncher = registerForActivityResult(EkycVerificationContract()) { result ->
    when (result) {
        is EkycActivityResult.Submitted -> {
            // Poll your backend or wait for the signed webhook for the final decision.
        }
        is EkycActivityResult.Cancelled -> { /* User cancelled */ }
        is EkycActivityResult.Failed -> { /* Show retry UI: result.message */ }
    }
}

ekycLauncher.launch(
    EkycConfig(
        apiBaseUrl = "https://api.example.com",
        sessionId = sessionId,
        sessionToken = sessionToken,
        workflow = Workflow.KTP_SELFIE,
        locale = EkycLocale.ID_ID,
        playIntegrityCloudProjectNumber = 123456789012L,
    ),
)
```

## 3. Google Play Integrity Binding (Server-Side)

1. The SDK fetches `GET /v1/sessions/{id}/challenge` and computes:
   ```text
   integrity_nonce = base64url_nopad(SHA-256("{session_id}:{challenge_nonce}"))
   ```
   This produces a 43-character URL-safe base64 string matching `ekyc_security::attestation::expected_play_integrity_nonce`.
2. The SDK requests a Play Integrity token for `integrity_nonce` and sends it in `capture_signals.attestation`:
   ```json
   {
     "channel": "android_native",
     "sdk_version": "0.1.0",
     "attestation": { "type": "play_integrity", "token": "<opaque-token>" },
     "env_flags": []
   }
   ```
3. Configure the `worker` service to verify tokens server-side:
   - `EKYC_PLAY_INTEGRITY_PACKAGE_NAME=id.ekyc.demo`
   - `EKYC_PLAY_INTEGRITY_ACCESS_TOKEN=<google-oauth-access-token>`
   - Optional: `EKYC_PLAY_INTEGRITY_CERT_SHA256_DIGESTS=[...]`
   - Optional: `EKYC_PLAY_INTEGRITY_MAX_AGE_SECS=300`
   - Optional: `EKYC_PLAY_INTEGRITY_REQUIRE_STRONG_INTEGRITY=false`
4. Raw integrity tokens are never logged or returned in API `check_results.details`.

## 4. Emulator & Injection Signals

`AndroidEnvironmentProbe` + `EmulatorDetector` emit untrusted risk-increasing `env_flags`:
- `"emulator"` on AVD (`ranchu`, `goldfish`, `sdk_gphone*`, `ro.kernel.qemu=1`), Genymotion, BlueStacks, Nox, or zero-sensor x86 builds.
- `"virtual_camera_suspected"` for known virtual camera labels.
- `"rooted"` when `su` binaries or `test-keys` build tags are present.

Policy v2 (`default-financial@2`) rejects sessions with `"emulator"` or failed Play Integrity verdicts with `ReasonCode::INJECTION_DETECTED`.

## 5. Local Verification

```bash
just test-android
```

See [sdk/android/README.md](../../sdk/android/README.md) for Gradle build instructions.
