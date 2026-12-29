#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

MODE="${1:-all}"
VECTORS="tests/vectors/nik.json"
BINDINGS_DIR="crates/ekyc-core-ffi/bindings"
JNA_JAR="${JNA_JAR:-target/ffi-deps/jna.jar}"

lib_ext() {
  case "$(uname -s)" in
    Darwin) echo "dylib" ;;
    Linux) echo "so" ;;
    *) echo "dll" ;;
  esac
}

run_wasm() {
  echo "==> Checking ekyc-core and ekyc-wilayah for wasm32-unknown-unknown"
  cargo check -p ekyc-core --target wasm32-unknown-unknown
  cargo check -p ekyc-wilayah --target wasm32-unknown-unknown

  echo "==> Building ekyc-core-ffi (wasm32-unknown-unknown, release)"
  cargo build -p ekyc-core-ffi --target wasm32-unknown-unknown --release

  local wasm_bin="target/wasm32-unknown-unknown/release/ekyc_core_ffi.wasm"
  rm -rf "$BINDINGS_DIR/wasm-node" "$BINDINGS_DIR/wasm-web"
  mkdir -p "$BINDINGS_DIR/wasm-node" "$BINDINGS_DIR/wasm-web"

  echo "==> Generating wasm-bindgen outputs (nodejs + web)"
  wasm-bindgen "$wasm_bin" --target nodejs --out-dir "$BINDINGS_DIR/wasm-node"
  wasm-bindgen "$wasm_bin" --target web --out-dir "$BINDINGS_DIR/wasm-web"

  echo "==> Running Node.js NIK vector parity harness"
  node crates/ekyc-core-ffi/tests/wasm/verify_nik_vectors.mjs "$VECTORS"
}

run_swift() {
  if ! command -v swiftc >/dev/null 2>&1; then
    echo "swiftc not found; skipping Swift verification" >&2
    return 1
  fi

  local ext
  ext="$(lib_ext)"
  local dylib="target/debug/libekyc_core_ffi.${ext}"

  echo "==> Building ekyc-core-ffi shared library"
  cargo build -p ekyc-core-ffi

  echo "==> Generating Swift bindings via uniffi-bindgen"
  rm -rf "$BINDINGS_DIR/swift"
  mkdir -p "$BINDINGS_DIR/swift"
  cargo run -p ekyc-core-ffi --features bindgen-cli --bin uniffi-bindgen -- \
    generate --library "$dylib" --language swift --out-dir "$BINDINGS_DIR/swift"

  local header=""
  for candidate in "$BINDINGS_DIR/swift"/*.h; do
    if [[ -f "$candidate" ]]; then
      header="$candidate"
      break
    fi
  done
  if [[ -z "$header" ]]; then
    echo "Generated Swift C bridging header not found in $BINDINGS_DIR/swift" >&2
    return 1
  fi

  local swift_src=""
  for candidate in "$BINDINGS_DIR/swift"/*.swift; do
    if [[ -f "$candidate" ]]; then
      swift_src="$candidate"
      break
    fi
  done

  echo "==> Compiling Swift NIK vector parity harness"
  mkdir -p target/swift-module-cache
  swiftc \
    -module-cache-path "$ROOT_DIR/target/swift-module-cache" \
    -import-objc-header "$header" \
    -L target/debug \
    -lekyc_core_ffi \
    -Xlinker -rpath -Xlinker "$ROOT_DIR/target/debug" \
    "$swift_src" \
    crates/ekyc-core-ffi/tests/swift/verify_nik_vectors.swift \
    -o target/verify_nik_swift

  echo "==> Running Swift NIK vector parity harness"
  target/verify_nik_swift "$VECTORS"
}

run_kotlin() {
  if ! command -v kotlinc >/dev/null 2>&1; then
    echo "kotlinc not found; install Kotlin compiler first (e.g. brew install kotlin)" >&2
    return 1
  fi
  if [[ ! -f "$JNA_JAR" ]]; then
    echo "JNA jar not found at $JNA_JAR (set JNA_JAR or download jna-5.14.0.jar)" >&2
    return 1
  fi

  local ext
  ext="$(lib_ext)"
  local dylib="target/debug/libekyc_core_ffi.${ext}"

  echo "==> Building ekyc-core-ffi shared library"
  cargo build -p ekyc-core-ffi

  echo "==> Generating Kotlin bindings via uniffi-bindgen"
  rm -rf "$BINDINGS_DIR/kotlin" target/ffi-kotlin-classes
  mkdir -p "$BINDINGS_DIR/kotlin" target/ffi-kotlin-classes
  cargo run -p ekyc-core-ffi --features bindgen-cli --bin uniffi-bindgen -- \
    generate --library "$dylib" --language kotlin --out-dir "$BINDINGS_DIR/kotlin"

  echo "==> Compiling Kotlin NIK vector parity harness"
  local kt_files=()
  while IFS= read -r f; do
    kt_files+=("$f")
  done < <(find "$BINDINGS_DIR/kotlin" -name '*.kt' | sort)
  kt_files+=("crates/ekyc-core-ffi/tests/kotlin/VerifyNikVectors.kt")

  kotlinc -cp "$JNA_JAR" "${kt_files[@]}" -d target/ffi-kotlin-classes

  echo "==> Running Kotlin NIK vector parity harness"
  local kotlin_cp="target/ffi-kotlin-classes:$JNA_JAR"
  local kotlinc_bin
  kotlinc_bin="$(command -v kotlinc)"
  local kotlin_real_dir
  kotlin_real_dir="$(dirname "$(python3 -c 'import os, sys; print(os.path.realpath(sys.argv[1]))' "$kotlinc_bin")")"
  local kotlin_stdlib
  kotlin_stdlib="$(find "$kotlin_real_dir/.." -name 'kotlin-stdlib.jar' 2>/dev/null | head -n 1 || true)"
  if [[ -n "$kotlin_stdlib" ]]; then
    kotlin_cp="${kotlin_cp}:${kotlin_stdlib}"
  fi
  java \
    -Djna.library.path="$ROOT_DIR/target/debug" \
    -cp "$kotlin_cp" \
    VerifyNikVectorsKt "$VECTORS"
}

case "$MODE" in
  wasm)
    run_wasm
    ;;
  swift)
    run_swift
    ;;
  kotlin)
    run_kotlin
    ;;
  all)
    echo "==> Running Rust ekyc-core-ffi parity tests"
    cargo nextest run -p ekyc-core-ffi
    run_wasm
    if command -v swiftc >/dev/null 2>&1; then
      run_swift
    else
      echo "==> Skipping Swift runtime test (swiftc not available)"
    fi
    run_kotlin
    ;;
  *)
    echo "Usage: $0 [wasm|swift|kotlin|all]" >&2
    exit 2
    ;;
esac
