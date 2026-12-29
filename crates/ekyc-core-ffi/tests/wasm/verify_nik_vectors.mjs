import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { dirname, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import {
  compute_quality_metrics,
  cross_check_nik,
  parse_nik,
  parse_nik_with_regions,
  region_exists,
  region_name,
} from "../../bindings/wasm-node/ekyc_core_ffi.js";

const scriptDir = dirname(fileURLToPath(import.meta.url));
const vectorsPath =
  process.argv[2] ?? resolve(scriptDir, "../../../../tests/vectors/nik.json");
const vectors = JSON.parse(readFileSync(vectorsPath, "utf8"));

function assertParseResult(caseName, actual, expected, context) {
  assert.equal(
    actual.status,
    expected.status,
    `${context} case '${caseName}' status mismatch`,
  );
  if (expected.status === "ok") {
    assert.equal(actual.province, expected.province, `${context} ${caseName} province`);
    assert.equal(actual.regency, expected.regency, `${context} ${caseName} regency`);
    assert.equal(actual.district, expected.district, `${context} ${caseName} district`);
    assert.equal(actual.day, expected.day, `${context} ${caseName} day`);
    assert.equal(actual.month, expected.month, `${context} ${caseName} month`);
    assert.equal(actual.yy, expected.yy, `${context} ${caseName} yy`);
    assert.equal(actual.is_female, expected.is_female, `${context} ${caseName} is_female`);
    assert.equal(actual.gender, expected.gender, `${context} ${caseName} gender`);
    assert.equal(actual.serial, expected.serial, `${context} ${caseName} serial`);
  } else {
    assert.equal(actual.error, expected.error, `${context} ${caseName} error`);
    if (expected.error === "region") {
      assert.equal(actual.code, expected.code, `${context} ${caseName} region code`);
    }
  }
}

for (const tc of vectors.parse_cases) {
  const custom = parse_nik_with_regions(tc.nik, vectors.test_regions);
  assertParseResult(tc.name, custom, tc.expected, "custom_regions");

  const embedded = parse_nik(tc.nik);
  assertParseResult(tc.name, embedded, tc.expected, "embedded_wilayah");
}

for (const tc of vectors.cross_check_cases) {
  const res = cross_check_nik(
    tc.nik,
    vectors.test_regions,
    tc.printed_dob ?? undefined,
    tc.printed_gender ?? undefined,
    tc.printed_province_code ?? undefined,
    tc.printed_regency_code ?? undefined,
  );
  assert.deepEqual(
    res.reason_codes,
    tc.expected_reasons,
    `cross_check case '${tc.name}' reason_codes mismatch`,
  );
  assert.equal(
    res.is_consistent,
    tc.expected_reasons.length === 0,
    `cross_check case '${tc.name}' is_consistent mismatch`,
  );
}

// Region lookup checks (current, historical pemekaran, invalid)
assert.equal(region_exists("31"), true);
assert.equal(region_exists("317101"), true);
assert.equal(region_name("317101"), "Gambir");
assert.equal(region_exists("910101"), true);
assert.equal(region_exists("930101"), true);
assert.equal(region_exists("99"), false);
assert.equal(region_name("99"), undefined);

// Frame quality metrics checks matching sdk/web WasmQualityModule signature
const w = 32;
const h = 32;
const flatRgb = new Uint8Array(w * h * 3).fill(128);
const flatQ = compute_quality_metrics(flatRgb, w, h, 3);
assert.ok(Math.abs(flatQ.blur_laplacian_var) < 1e-6);
assert.ok(Math.abs(flatQ.mean_luminance - 128) < 1e-4);
assert.ok(Math.abs(flatQ.glare_ratio) < 1e-6);

const checkerRgba = new Uint8Array(w * h * 4);
for (let y = 0; y < h; y += 1) {
  for (let x = 0; x < w; x += 1) {
    const v = (x + y) % 2 === 0 ? 200 : 40;
    const idx = (y * w + x) * 4;
    checkerRgba[idx] = v;
    checkerRgba[idx + 1] = v;
    checkerRgba[idx + 2] = v;
    checkerRgba[idx + 3] = 255;
  }
}
const sharpQ = compute_quality_metrics(checkerRgba, w, h, 4);
assert.ok(sharpQ.blur_laplacian_var > 1000);

const glareRgb = new Uint8Array(10 * 10 * 3).fill(100);
for (let i = 0; i < 20; i += 1) {
  glareRgb[i * 3] = 255;
  glareRgb[i * 3 + 1] = 255;
  glareRgb[i * 3 + 2] = 255;
}
const glareQ = compute_quality_metrics(glareRgb, 10, 10, 3);
assert.ok(Math.abs(glareQ.glare_ratio - 0.2) < 1e-5);

console.log(
  `WASM parity OK: ${vectors.parse_cases.length} parse cases (x2), ${vectors.cross_check_cases.length} cross-check cases, region lookup, quality metrics.`,
);
