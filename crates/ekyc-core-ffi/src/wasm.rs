//! WebAssembly (`wasm-bindgen`) entry points returning plain JavaScript objects.

use crate::types::{FfiGender, FfiNikError, FfiNikInfo};
use crate::{
    cross_check_nik as core_cross_check_nik, parse_nik as core_parse_nik,
    parse_nik_with_regions as core_parse_nik_with_regions, quality::compute_quality_metrics_slice,
    region_exists as core_region_exists, region_name as core_region_name,
};
use serde::Serialize;
use wasm_bindgen::prelude::*;

#[derive(Serialize)]
#[serde(tag = "status", rename_all = "snake_case")]
enum WasmParseResult {
    Ok {
        province: String,
        regency: String,
        district: String,
        day: u8,
        month: u8,
        yy: u8,
        is_female: bool,
        gender: FfiGender,
        serial: String,
    },
    Err {
        error: &'static str,
        #[serde(skip_serializing_if = "Option::is_none")]
        code: Option<String>,
        message: String,
    },
}

impl From<Result<FfiNikInfo, FfiNikError>> for WasmParseResult {
    fn from(value: Result<FfiNikInfo, FfiNikError>) -> Self {
        match value {
            Ok(info) => Self::Ok {
                province: info.province,
                regency: info.regency,
                district: info.district,
                day: info.day,
                month: info.month,
                yy: info.yy,
                is_female: info.is_female,
                gender: info.gender,
                serial: info.serial,
            },
            Err(err) => {
                let message = err.to_string();
                let (error, code) = match err {
                    FfiNikError::Format => ("format", None),
                    FfiNikError::BirthDate => ("birth_date", None),
                    FfiNikError::Region { code } => ("region", Some(code)),
                    FfiNikError::Serial => ("serial", None),
                    FfiNikError::InvalidDateInput { .. } => ("invalid_date_input", None),
                };
                Self::Err {
                    error,
                    code,
                    message,
                }
            }
        }
    }
}

fn to_js_value<T: Serialize>(value: &T) -> Result<JsValue, JsValue> {
    let json = serde_json::to_string(value).map_err(|e| JsValue::from_str(&e.to_string()))?;
    js_sys::JSON::parse(&json)
}

fn parse_gender(raw: Option<String>) -> Result<Option<FfiGender>, JsValue> {
    match raw.as_deref() {
        None => Ok(None),
        Some("male") => Ok(Some(FfiGender::Male)),
        Some("female") => Ok(Some(FfiGender::Female)),
        Some(other) => Err(JsValue::from_str(&format!(
            "invalid printed_gender '{other}' (expected 'male' or 'female')"
        ))),
    }
}

/// Validate and parse a 16-digit Indonesian NIK against the embedded Kepmendagri table.
#[wasm_bindgen]
pub fn parse_nik(nik: &str) -> Result<JsValue, JsValue> {
    let out = WasmParseResult::from(core_parse_nik(nik.to_owned()));
    to_js_value(&out)
}

/// Validate and parse a 16-digit Indonesian NIK against a caller-supplied region list.
#[wasm_bindgen]
pub fn parse_nik_with_regions(nik: &str, regions: Vec<String>) -> Result<JsValue, JsValue> {
    let out = WasmParseResult::from(core_parse_nik_with_regions(nik.to_owned(), regions));
    to_js_value(&out)
}

/// Parse a NIK and cross-check it against optional printed KTP metadata.
///
/// When `regions` is omitted, uses the embedded Kepmendagri region table.
#[wasm_bindgen]
pub fn cross_check_nik(
    nik: &str,
    regions: Option<Vec<String>>,
    printed_dob: Option<String>,
    printed_gender: Option<String>,
    printed_province_code: Option<String>,
    printed_regency_code: Option<String>,
) -> Result<JsValue, JsValue> {
    let parsed = match regions {
        Some(list) => core_parse_nik_with_regions(nik.to_owned(), list),
        None => core_parse_nik(nik.to_owned()),
    }
    .map_err(|e| JsValue::from_str(&e.to_string()))?;

    let gender = parse_gender(printed_gender)?;
    let result = core_cross_check_nik(
        parsed,
        printed_dob,
        gender,
        printed_province_code,
        printed_regency_code,
    )
    .map_err(|e| JsValue::from_str(&e.to_string()))?;

    to_js_value(&result)
}

/// Returns `true` if the dotless region code exists in the embedded Kepmendagri table.
#[wasm_bindgen]
#[must_use]
pub fn region_exists(code: &str) -> bool {
    core_region_exists(code.to_owned())
}

/// Returns the administrative region name for a dotless code, if present.
#[wasm_bindgen]
#[must_use]
pub fn region_name(code: &str) -> Option<String> {
    core_region_name(code.to_owned())
}

/// Compute local frame quality metrics matching `@ekyc/web-sdk`'s `WasmQualityModule`.
#[wasm_bindgen]
pub fn compute_quality_metrics(
    pixels: &[u8],
    width: u32,
    height: u32,
    channels: u8,
) -> Result<JsValue, JsValue> {
    let metrics = compute_quality_metrics_slice(pixels, width, height, channels)
        .map_err(|e| JsValue::from_str(&e.to_string()))?;
    to_js_value(&metrics)
}
