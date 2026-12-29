# `sdk/android/` — Native Android SDK

Kotlin multi-module project providing native Android capture, local frame quality checks (via Rust UniFFI `ekyc-core-ffi`), emulator/root/virtual-camera signals, `X-Capture-Mac` request signing, and Google Play Integrity attestation.

## Modules

| Module | Description |
|---|---|
| `ekyc-core-jvm/` | Pure Kotlin/JVM core (types, zero-dep JSON, HMAC/Base64URL/Play Integrity nonce, UniFFI bridge, quality evaluator, `EmulatorDetector`, `ChallengeStateMachine`, `EkycApiClient`, `EkycSessionController`, `id-ID`/`en-US` strings) |
| `ekyc-sdk/` | Android library (`minSdk 24`, `compileSdk 35`) wrapping CameraX 1.4, Google Play Integrity API 1.4, `AndroidEnvironmentProbe`, `EkycOverlayView`, `EkycVerificationActivity`, and `EkycVerificationContract` |
| `demo-app/` | Minimal runnable Android demo app launching `EkycVerificationContract` |

## Verify Without Android SDK / Emulator

The pure Kotlin/JVM core module, real UniFFI Rust bindings, HMAC vectors, Play Integrity nonce binding, emulator flag detection, and full mock-HTTP end-to-end flow run directly on JVM:

```bash
just test-android
```

## Build With Android Studio / Gradle

When Android SDK (`ANDROID_HOME`) and Gradle are available:

```bash
cd sdk/android
gradle :demo-app:assembleDebug
```

Integration guide: [docs/integration/sdk-android.md](../../docs/integration/sdk-android.md).
