# `sdk/` — Client Capture SDKs

Client-side SDKs for camera guidance, local quality checks, active liveness prompts, capture telemetry, and `X-Capture-Mac` request signing:

| SDK | Status | Description |
|---|---|---|
| [web/](web/README.md) | Complete (`T3.1`) | `@ekyc/web-sdk` zero-dependency TypeScript SDK (ESM, CJS, global IIFE, Shadow DOM UI, `id-ID`/`en-US`) + [vanilla example](web/examples/vanilla/README.md) |
| [android/](android/README.md) | Complete (`T3.4`) | Kotlin multi-module SDK (`:ekyc-core-jvm`, `:ekyc-sdk` with CameraX & Play Integrity, `:demo-app`) + UniFFI bridge |
| [ios/](ios/README.md) | Complete (`T3.5`) | SwiftPM package (`EkycCore`, `EkycSDK` with AVFoundation & App Attest, `Examples/DemoApp`) + UniFFI bridge |
| [flutter/](flutter/README.md) | Complete (`T3.6`) | `ekyc_sdk` Flutter plugin (`MethodChannel('id.ekyc/sdk')`), Android/iOS bridges, example app & tests |
| [react-native/](react-native/README.md) | Complete (`T3.6`) | `@ekyc/react-native-sdk` TypeScript wrapper, Android/iOS native modules, example app & tests |

## Quick Commands (Web SDK)

```bash
cd sdk/web
pnpm install
pnpm test      # Vitest unit & DOM tests
pnpm build     # Outputs dist/index.js, dist/index.cjs, dist/ekyc-web-sdk.global.js, dist/*.d.ts
pnpm size      # Checks gzip bundle size < 250 KB
```
