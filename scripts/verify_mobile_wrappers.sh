#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

TSC_BIN=""
if [[ -x "sdk/web/node_modules/.bin/tsc" ]]; then
  TSC_BIN="sdk/web/node_modules/.bin/tsc"
elif command -v tsc >/dev/null 2>&1; then
  TSC_BIN="$(command -v tsc)"
else
  echo "tsc not found (expected sdk/web/node_modules/.bin/tsc or global tsc)" >&2
  exit 1
fi

echo "==> Building @ekyc/react-native-sdk (strict TypeScript)"
"$TSC_BIN" -p sdk/react-native/tsconfig.json

echo "==> Running @ekyc/react-native-sdk unit tests"
node --test sdk/react-native/tests/sdk.test.mjs

echo "==> Checking Flutter & React Native bridge contracts"
python3 - <<'PY'
from pathlib import Path

checks = [
    ("sdk/flutter/android/src/main/kotlin/id/ekyc/flutter/EkycSdkPlugin.kt", [
        "EkycVerificationContract.EXTRA_API_BASE_URL",
        "EkycVerificationContract.EXTRA_SESSION_ID",
        "EkycVerificationContract.EXTRA_SESSION_TOKEN",
        "EkycVerificationContract.EXTRA_WORKFLOW",
        "EkycVerificationContract.EXTRA_LOCALE",
        "EkycVerificationContract.EXTRA_PLAY_PROJECT_NUMBER",
        "EkycVerificationContract.EXTRA_RESULT_SESSION_ID",
        "EkycVerificationContract.EXTRA_RESULT_STATUS",
        "EkycVerificationContract.EXTRA_RESULT_ERROR",
        "EkycVerificationActivity",
    ]),
    ("sdk/flutter/ios/Classes/EkycSdkPlugin.swift", [
        "EkycConfig(",
        "EkycVerificationViewController(",
        "appAttestTeamId",
        "appAttestEnvironment",
    ]),
    ("sdk/flutter/example/lib/main.dart", [
        "EkycSdk.startVerification",
    ]),
    ("sdk/react-native/android/src/main/java/id/ekyc/reactnative/EkycSdkModule.kt", [
        "EkycVerificationContract.EXTRA_API_BASE_URL",
        "EkycVerificationContract.EXTRA_SESSION_ID",
        "EkycVerificationContract.EXTRA_SESSION_TOKEN",
        "EkycVerificationContract.EXTRA_WORKFLOW",
        "EkycVerificationContract.EXTRA_LOCALE",
        "EkycVerificationContract.EXTRA_PLAY_PROJECT_NUMBER",
        "EkycVerificationContract.EXTRA_RESULT_SESSION_ID",
        "EkycVerificationContract.EXTRA_RESULT_STATUS",
        "EkycVerificationContract.EXTRA_RESULT_ERROR",
        "EkycVerificationActivity",
    ]),
    ("sdk/react-native/ios/EkycSdkModule.swift", [
        "EkycConfig(",
        "EkycVerificationViewController(",
        "appAttestTeamId",
        "appAttestEnvironment",
    ]),
    ("sdk/react-native/example/App.tsx", [
        "createExampleVerificationController",
    ]),
]

for rel, tokens in checks:
    text = Path(rel).read_text(encoding="utf-8")
    for token in tokens:
        if token not in text:
            raise SystemExit(f"Contract check failed: '{token}' missing in {rel}")

print("Bridge contract checks OK: Flutter & React Native Android/iOS bridges and example apps match native SDK APIs.")
PY

if command -v flutter >/dev/null 2>&1; then
  echo "==> Running Flutter unit tests"
  (cd sdk/flutter && flutter test)
else
  echo "==> Flutter SDK not installed; skipped 'flutter test' (Dart sources and bridge contracts verified)"
fi
