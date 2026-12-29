# `sdk/ios/` — Native iOS SDK

Swift Package (`iOS 15+` / `macOS 13+` for core tests) providing native iOS capture via AVFoundation, local frame quality checks (via Rust UniFFI `ekyc-core-ffi`), simulator/jailbreak/hook signals, `X-Capture-Mac` request signing, and Apple App Attest attestation.

## Structure

| Path | Description |
|---|---|
| `Sources/EkycCore/` | Pure Swift core (`Foundation` + `CryptoKit`): domain types, HMAC/Base64URL/App Attest `clientDataHash`, UniFFI bridge, quality evaluator, `SimulatorDetector`, `ChallengeStateMachine`, `EkycMessages` (`id-ID`/`en-US`), `EkycApiClient`, `EkycSessionController` |
| `Sources/EkycSDK/` | iOS library (`#if os(iOS)`): `IOSEnvironmentProbe`, `AppleAppAttestProvider` (`DCAppAttestService`), `AVFoundationCaptureController`, `EkycOverlayView`, `EkycVerificationViewController`, SwiftUI `EkycVerificationView` |
| `Examples/DemoApp/` | Minimal SwiftUI demo app presenting `EkycVerificationView` |
| `Tests/EkycCoreVerification/` | Native macOS Swift verification suite linked against `libekyc_core_ffi.dylib` |

## Verify Locally (macOS)

```bash
just test-ios
```

Integration guide: [docs/integration/sdk-ios.md](../../docs/integration/sdk-ios.md).
