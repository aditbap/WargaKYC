# iOS SDK Integration Guide (`sdk/ios`)

Native Swift SDK for Indonesian **KTP-el** + selfie capture with AVFoundation, Rust UniFFI local quality checks, simulator/jailbreak/hook telemetry, `X-Capture-Mac` signing, and Apple App Attest attestation.

## 1. Presenting the Verification Flow (SwiftUI)

Create the verification session from your **backend** (never embed your API key or secret in the iOS app), pass `sessionId` and `sessionToken` into `EkycVerificationView`:

```swift
import EkycCore
import EkycSDK
import SwiftUI

EkycVerificationView(
    config: EkycConfig(
        apiBaseUrl: "https://api.example.com",
        sessionId: sessionId,
        sessionToken: sessionToken,
        workflow: .ktpSelfie,
        locale: .idID,
        appAttestTeamId: "TEAM123456"
    )
) { outcome in
    switch outcome {
    case let .submitted(id, status):
        // Poll your backend or wait for the signed webhook for the final decision.
        break
    case .cancelled:
        break
    case let .failed(message):
        // Show retry UI
        break
    }
}
```

Ensure your app's `Info.plist` includes `NSCameraUsageDescription`.

## 2. Apple App Attest Binding (Server-Side)

1. The SDK fetches `GET /v1/sessions/{id}/challenge` and computes:
   ```text
   client_data_hash = base64url_nopad(SHA-256("{session_id}:{challenge_nonce}"))
   ```
   Matching `ekyc_security::attestation::expected_app_attest_client_data_hash`.
2. On supported physical devices, `AppleAppAttestProvider` calls `DCAppAttestService.shared.generateKey` and `attestKey(keyId, clientDataHash:)` and wraps the result in `AppAttestTokenEnvelope` under `capture_signals.attestation`:
   ```json
   {
     "channel": "ios_native",
     "sdk_version": "0.1.0",
     "attestation": { "type": "app_attest", "token": "<base64url-envelope>" },
     "env_flags": []
   }
   ```
3. Configure the `worker` service to verify App Attest tokens server-side:
   - `EKYC_APP_ATTEST_TEAM_ID=TEAM123456`
   - `EKYC_APP_ATTEST_BUNDLE_ID=id.ekyc.demo`
   - `EKYC_APP_ATTEST_VERIFIER_URL=https://attest-verifier.internal`
   - Optional: `EKYC_APP_ATTEST_BEARER_TOKEN=<secret>`
   - Optional: `EKYC_APP_ATTEST_ALLOW_DEVELOPMENT=false` (must stay `false` in `prod`)
   - Optional: `EKYC_APP_ATTEST_MAX_AGE_SECS=300`
4. Raw App Attest tokens are never logged or returned in API `check_results.details`.

## 3. Simulator, Jailbreak & Injection Signals

`IOSEnvironmentProbe` + `SimulatorDetector` emit untrusted risk-increasing `env_flags`:
- `"emulator"` on iOS Simulator (`targetEnvironment(simulator)`, simulator env vars, `x86_64`/`i386`).
- `"virtual_camera_suspected"` for known virtual camera labels.
- `"rooted"` when jailbreak paths or sandbox-escape writes succeed.
- `"frida"` / `"hook_detected"` for injected instrumentation dylibs.

Policy v2 (`default-financial@2`) rejects sessions with `"emulator"` or failed App Attest verdicts with `ReasonCode::INJECTION_DETECTED`.

## 4. Local Verification

```bash
just test-ios
```

See [sdk/ios/README.md](../../sdk/ios/README.md) for package structure.
