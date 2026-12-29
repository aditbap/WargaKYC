#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

if ! command -v swiftc >/dev/null 2>&1; then
  echo "swiftc not found; skipping iOS SDK core verification" >&2
  exit 1
fi

lib_ext() {
  case "$(uname -s)" in
    Darwin) echo "dylib" ;;
    Linux) echo "so" ;;
    *) echo "dll" ;;
  esac
}

EXT="$(lib_ext)"
DYLIB="target/debug/libekyc_core_ffi.${EXT}"
SWIFT_BINDINGS_DIR="crates/ekyc-core-ffi/bindings/swift"

if [[ ! -f "$DYLIB" ]]; then
  echo "==> Building ekyc-core-ffi shared library"
  cargo build -p ekyc-core-ffi
fi

if [[ ! -f "$SWIFT_BINDINGS_DIR/ekyc_core_ffi.swift" ]]; then
  echo "==> Generating Swift UniFFI bindings"
  mkdir -p "$SWIFT_BINDINGS_DIR"
  cargo run -p ekyc-core-ffi --features bindgen-cli --bin uniffi-bindgen -- \
    generate --library "$DYLIB" --language swift --out-dir "$SWIFT_BINDINGS_DIR"
fi

HEADER="$(find "$SWIFT_BINDINGS_DIR" -name '*.h' | head -n 1)"
SWIFT_BINDING="$(find "$SWIFT_BINDINGS_DIR" -name '*.swift' | head -n 1)"

mkdir -p target/swift-module-cache
echo "==> Compiling EkycCore + UniFFI Swift bindings + verification suite"
swiftc \
  -DEKYC_UNIFFI_LINKED \
  -module-cache-path "$ROOT_DIR/target/swift-module-cache" \
  -import-objc-header "$HEADER" \
  -L target/debug \
  -lekyc_core_ffi \
  -Xlinker -rpath -Xlinker "$ROOT_DIR/target/debug" \
  "$SWIFT_BINDING" \
  sdk/ios/Sources/EkycCore/*.swift \
  sdk/ios/Tests/EkycCoreVerification/VerifyIOSSdk.swift \
  -o target/verify_ios_sdk

echo "==> Running iOS SDK core Swift verification suite"
target/verify_ios_sdk tests/vectors/hmac.json tests/vectors/nik.json
