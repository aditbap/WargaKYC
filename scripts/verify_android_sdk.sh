#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

JNA_JAR="${JNA_JAR:-target/ffi-deps/jna.jar}"
KOTLIN_BINDINGS_DIR="crates/ekyc-core-ffi/bindings/kotlin"
OUT_CLASSES="target/android-sdk-jvm-classes"

lib_ext() {
  case "$(uname -s)" in
    Darwin) echo "dylib" ;;
    Linux) echo "so" ;;
    *) echo "dll" ;;
  esac
}

if ! command -v kotlinc >/dev/null 2>&1; then
  echo "kotlinc not found; install Kotlin compiler first (e.g. brew install kotlin)" >&2
  exit 1
fi
if [[ ! -f "$JNA_JAR" ]]; then
  echo "JNA jar not found at $JNA_JAR (set JNA_JAR or download jna-5.14.0.jar)" >&2
  exit 1
fi

EXT="$(lib_ext)"
DYLIB="target/debug/libekyc_core_ffi.${EXT}"

if [[ ! -f "$DYLIB" ]]; then
  echo "==> Building ekyc-core-ffi shared library"
  cargo build -p ekyc-core-ffi
fi

if [[ ! -d "$KOTLIN_BINDINGS_DIR" ]] || [[ -z "$(find "$KOTLIN_BINDINGS_DIR" -name '*.kt' 2>/dev/null)" ]]; then
  echo "==> Generating Kotlin UniFFI bindings"
  mkdir -p "$KOTLIN_BINDINGS_DIR"
  cargo run -p ekyc-core-ffi --features bindgen-cli --bin uniffi-bindgen -- \
    generate --library "$DYLIB" --language kotlin --out-dir "$KOTLIN_BINDINGS_DIR"
fi

rm -rf "$OUT_CLASSES"
mkdir -p "$OUT_CLASSES"

KT_FILES=()
while IFS= read -r f; do
  KT_FILES+=("$f")
done < <(find "$KOTLIN_BINDINGS_DIR" sdk/android/ekyc-core-jvm/src/main/kotlin sdk/android/ekyc-core-jvm/src/test/kotlin -name '*.kt' | sort)

echo "==> Compiling :ekyc-core-jvm + UniFFI Kotlin bindings + verification suite"
kotlinc -cp "$JNA_JAR" "${KT_FILES[@]}" -d "$OUT_CLASSES"

KOTLIN_CP="${OUT_CLASSES}:${JNA_JAR}"
KOTLINC_BIN="$(command -v kotlinc)"
KOTLIN_REAL_DIR="$(dirname "$(python3 -c 'import os, sys; print(os.path.realpath(sys.argv[1]))' "$KOTLINC_BIN")")"
KOTLIN_STDLIB="$(find "$KOTLIN_REAL_DIR/.." -name 'kotlin-stdlib.jar' 2>/dev/null | head -n 1 || true)"
if [[ -n "$KOTLIN_STDLIB" ]]; then
  KOTLIN_CP="${KOTLIN_CP}:${KOTLIN_STDLIB}"
fi

echo "==> Running Android SDK core JVM verification suite"
java \
  -Djna.library.path="$ROOT_DIR/target/debug" \
  -cp "$KOTLIN_CP" \
  id.ekyc.sdk.core.AndroidSdkVerificationTestKt \
  tests/vectors/hmac.json \
  tests/vectors/nik.json
