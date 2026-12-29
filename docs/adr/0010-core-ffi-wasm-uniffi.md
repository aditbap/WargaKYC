# ADR 0010: Binding WASM dan UniFFI untuk `ekyc-core` via `ekyc-core-ffi`

- **Status:** Accepted
- **Tanggal:** 2026-12-29

## Context
Task T3.3 mewajibkan logika domain inti (`ekyc-core` + tabel wilayah `ekyc-wilayah`) dapat dikompilasi ke `wasm32-unknown-unknown` (untuk Web SDK `T3.1`) serta dibungkus via **UniFFI** (untuk Android Kotlin `T3.4` dan iOS Swift `T3.5`), dengan hasil validasi NIK yang identik di Rust, WASM, Kotlin, dan Swift terhadap seluruh vektor `tests/vectors/nik.json`.

Dua kendala teknis yang harus diputuskan:
1. `ekyc-core` harus tetap `#![forbid(unsafe_code)]`, bebas I/O, dan bebas async. Sementara itu, proc-macro `uniffi` dan `wasm-bindgen` menghasilkan kode perekat FFI yang menggunakan blok `unsafe`.
2. `ekyc-core` memakai `ulid 1.2.1` yang secara transitif bergantung pada `getrandom 0.3`. Pada target `wasm32-unknown-unknown`, `getrandom 0.3` memerlukan fitur `wasm_js` dan flag kompilasi `--cfg getrandom_backend="wasm_js"`.

## Decision
1. **Crate terpisah `crates/ekyc-core-ffi`:** Membungkus `ekyc-core`, `ekyc-wilayah`, dan subset murni kalkulasi metrik kualitas gambar (`compute_quality_metrics`, selaras dengan `ekyc-imaging` dan kontrak `WasmQualityModule` di `sdk/web`) tanpa mengubah API publik `ekyc-core`.
2. **Isolasi `unsafe_code`:** `unsafe_code = "allow"` hanya diizinkan di `crates/ekyc-core-ffi/Cargo.toml` khusus untuk kode hasil ekspansi proc-macro `uniffi` / `wasm-bindgen`. **Tidak ada `unsafe` manual** di seluruh file sumber `ekyc-core-ffi`, dan `ekyc-core` maupun `ekyc-wilayah` tetap `#![forbid(unsafe_code)]`.
3. **Dukungan `wasm32-unknown-unknown`:** Menambahkan dependensi target-specific `getrandom = { version = "0.3", features = ["wasm_js"] }` di `crates/ekyc-core/Cargo.toml` dan `.cargo/config.toml` (`--cfg getrandom_backend="wasm_js"` khusus target `wasm32-unknown-unknown`).
4. **Paritas lintas bahasa:** Menyediakan harness verifikasi untuk Node.js/WASM, Swift, dan Kotlin yang menguji 41 `parse_cases` (baik `parse_nik_with_regions` maupun `parse_nik` dengan `EmbeddedWilayah`), 11 `cross_check_cases`, lookup wilayah, dan metrik kualitas gambar tanpa mencetak NIK mentah.

## Consequences
- `ekyc-core` tetap murni tanpa I/O, tanpa async, dan tanpa `unsafe`.
- Android SDK (`T3.4`), iOS SDK (`T3.5`), dan Web SDK (`T3.1`) berbagi satu sumber kebenaran validasi NIK & tabel wilayah Kepmendagri.
- Output binding ter-generate disimpan di `crates/ekyc-core-ffi/bindings/` (di-gitignore) dan diverifikasi otomatis di CI serta lokal via `scripts/verify_ffi.sh`.
