# `sdk/react-native/` — React Native Wrapper (`@ekyc/react-native-sdk`)

TypeScript wrapper and native Android/iOS bridges wrapping [sdk/android/](../android/README.md) (`:ekyc-sdk`) and [sdk/ios/](../ios/README.md) (`EkycSDK`).

## Usage

```ts
import { startVerification } from "@ekyc/react-native-sdk";

const result = await startVerification({
  apiBaseUrl: "https://api.example.com",
  sessionId,
  sessionToken,
  workflow: "ktp_selfie",
  locale: "id-ID",
  playIntegrityCloudProjectNumber: 123456789012,
  appAttestTeamId: "TEAM123456",
});

if (result.outcome === "submitted") {
  // Poll backend or await signed webhook.
}
```

## Example & Verification

- Example app: `sdk/react-native/example/App.tsx`
- Build, unit tests, and cross-wrapper bridge contract check:
  ```bash
  just test-wrappers
  ```
