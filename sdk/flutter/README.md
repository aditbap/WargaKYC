# `sdk/flutter/` — Flutter Wrapper (`ekyc_sdk`)

Flutter plugin wrapping the native Android ([sdk/android/](../android/README.md)) and iOS ([sdk/ios/](../ios/README.md)) eKYC capture SDKs over the `id.ekyc/sdk` `MethodChannel`.

## Usage

```dart
import 'package:ekyc_sdk/ekyc_sdk.dart';

final result = await EkycSdk.startVerification(
  const EkycConfig(
    apiBaseUrl: 'https://api.example.com',
    sessionId: sessionId,
    sessionToken: sessionToken,
    workflow: EkycWorkflow.ktpSelfie,
    locale: EkycLocale.idID,
    playIntegrityCloudProjectNumber: 123456789012,
    appAttestTeamId: 'TEAM123456',
  ),
);

switch (result) {
  case EkycSubmitted(:final sessionId, :final status):
    // Poll backend or await signed webhook.
    break;
  case EkycCancelled():
    break;
  case EkycFailed(:final message):
    // Show retry prompt.
    break;
}
```

## Example & Verification

- Example app: `sdk/flutter/example/lib/main.dart`
- Run unit tests (when Flutter SDK is installed):
  ```bash
  cd sdk/flutter && flutter test
  ```
- Cross-wrapper bridge contract check (runs without Flutter SDK):
  ```bash
  just test-wrappers
  ```
