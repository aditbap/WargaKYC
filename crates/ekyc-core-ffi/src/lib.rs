//! UniFFI (Kotlin/Swift) and WebAssembly bindings for `ekyc-core` and `ekyc-wilayah`.
//!
//! Exposes NIK structural validation, cross-field consistency checking, embedded
//! Kepmendagri region lookups, reason codes, and local frame quality metrics with
//! zero hand-written `unsafe` code.

pub mod quality;
pub mod types;

#[cfg(target_arch = "wasm32")]
pub mod wasm;

use ekyc_core::nik::{RegionLookup, cross_check, parse_nik as core_parse_nik};
use ekyc_core::{Gender, NikInfo};
use ekyc_wilayah::EmbeddedWilayah;
use std::collections::HashSet;
use time::Date;
use time::format_description::well_known::Iso8601;

pub use types::{
    FfiGender, FfiNikCrossCheck, FfiNikError, FfiNikInfo, FfiQualityError, FfiQualityMetrics,
    FfiReasonCode,
};

#[cfg(not(target_arch = "wasm32"))]
uniffi::setup_scaffolding!();

struct VecRegionLookup(HashSet<String>);

impl RegionLookup for VecRegionLookup {
    fn exists(&self, code: &str) -> bool {
        self.0.contains(code)
    }
}

/// Validate and parse a 16-digit Indonesian NIK against the embedded Kepmendagri region table.
#[cfg_attr(not(target_arch = "wasm32"), uniffi::export)]
pub fn parse_nik(nik: String) -> Result<FfiNikInfo, FfiNikError> {
    let regions = EmbeddedWilayah::new();
    core_parse_nik(&nik, &regions)
        .map(Into::into)
        .map_err(Into::into)
}

/// Validate and parse a 16-digit Indonesian NIK against a caller-supplied region code set.
#[cfg_attr(not(target_arch = "wasm32"), uniffi::export)]
pub fn parse_nik_with_regions(
    nik: String,
    regions: Vec<String>,
) -> Result<FfiNikInfo, FfiNikError> {
    let lookup = VecRegionLookup(regions.into_iter().collect());
    core_parse_nik(&nik, &lookup)
        .map(Into::into)
        .map_err(Into::into)
}

/// Cross-check a parsed [`FfiNikInfo`] against optional printed KTP document metadata.
///
/// `printed_dob`, when provided, must be an ISO-8601 calendar date (`YYYY-MM-DD`).
#[cfg_attr(not(target_arch = "wasm32"), uniffi::export)]
pub fn cross_check_nik(
    info: FfiNikInfo,
    printed_dob: Option<String>,
    printed_gender: Option<FfiGender>,
    printed_province_code: Option<String>,
    printed_regency_code: Option<String>,
) -> Result<FfiNikCrossCheck, FfiNikError> {
    let dob = match printed_dob {
        Some(value) => Some(
            Date::parse(&value, &Iso8601::DATE)
                .map_err(|_| FfiNikError::InvalidDateInput { value })?,
        ),
        None => None,
    };

    let core_info = NikInfo::from(&info);
    let core_gender = printed_gender.map(Gender::from);
    let result = cross_check(
        &core_info,
        dob,
        core_gender,
        printed_province_code.as_deref(),
        printed_regency_code.as_deref(),
    );
    Ok(result.into())
}

/// Returns `true` if the dotless region code exists in the embedded Kepmendagri table.
#[cfg_attr(not(target_arch = "wasm32"), uniffi::export)]
#[must_use]
pub fn region_exists(code: String) -> bool {
    EmbeddedWilayah::new().exists(&code)
}

/// Returns the administrative region name for a dotless code, if present.
#[cfg_attr(not(target_arch = "wasm32"), uniffi::export)]
#[must_use]
pub fn region_name(code: String) -> Option<String> {
    EmbeddedWilayah::new().name(&code).map(str::to_owned)
}

/// Returns the canonical `SCREAMING_SNAKE_CASE` string for an [`FfiReasonCode`].
#[cfg_attr(not(target_arch = "wasm32"), uniffi::export)]
#[must_use]
pub fn reason_code_as_str(code: FfiReasonCode) -> String {
    code.as_str().to_owned()
}

/// Compute local frame quality metrics (blur, glare ratio, mean luminance) on RGB/RGBA pixels.
#[cfg_attr(not(target_arch = "wasm32"), uniffi::export)]
pub fn compute_quality_metrics(
    pixels: Vec<u8>,
    width: u32,
    height: u32,
    channels: u8,
) -> Result<FfiQualityMetrics, FfiQualityError> {
    quality::compute_quality_metrics_slice(&pixels, width, height, channels)
}

#[cfg(test)]
mod tests {
    use super::*;
    use ekyc_core::RgbImage;
    use serde::Deserialize;

    #[derive(Deserialize)]
    struct NikVectors {
        test_regions: Vec<String>,
        parse_cases: Vec<ParseVector>,
        cross_check_cases: Vec<CrossCheckVector>,
    }

    #[derive(Deserialize)]
    struct ParseVector {
        name: String,
        nik: String,
        expected: ExpectedParse,
    }

    #[derive(Deserialize)]
    #[serde(tag = "status", rename_all = "snake_case")]
    enum ExpectedParse {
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
            error: String,
            code: Option<String>,
        },
    }

    #[derive(Deserialize)]
    struct CrossCheckVector {
        name: String,
        nik: String,
        printed_dob: Option<String>,
        printed_gender: Option<FfiGender>,
        printed_province_code: Option<String>,
        printed_regency_code: Option<String>,
        expected_reasons: Vec<FfiReasonCode>,
    }

    fn load_vectors() -> NikVectors {
        let raw = include_str!("../../../tests/vectors/nik.json");
        serde_json::from_str(raw).unwrap()
    }

    fn assert_parse_case(
        case: &ParseVector,
        actual: Result<FfiNikInfo, FfiNikError>,
        context: &str,
    ) {
        match &case.expected {
            ExpectedParse::Ok {
                province,
                regency,
                district,
                day,
                month,
                yy,
                is_female,
                gender,
                serial,
            } => {
                let info = actual.unwrap_or_else(|e| {
                    panic!("{context} case '{}' expected Ok, got Err({e:?})", case.name)
                });
                assert_eq!(&info.province, province, "{context} case '{}'", case.name);
                assert_eq!(&info.regency, regency, "{context} case '{}'", case.name);
                assert_eq!(&info.district, district, "{context} case '{}'", case.name);
                assert_eq!(info.day, *day, "{context} case '{}'", case.name);
                assert_eq!(info.month, *month, "{context} case '{}'", case.name);
                assert_eq!(info.yy, *yy, "{context} case '{}'", case.name);
                assert_eq!(info.is_female, *is_female, "{context} case '{}'", case.name);
                assert_eq!(info.gender, *gender, "{context} case '{}'", case.name);
                assert_eq!(&info.serial, serial, "{context} case '{}'", case.name);
            }
            ExpectedParse::Err { error, code } => {
                let err = actual.unwrap_err();
                match error.as_str() {
                    "format" => {
                        assert_eq!(err, FfiNikError::Format, "{context} case '{}'", case.name)
                    }
                    "birth_date" => {
                        assert_eq!(
                            err,
                            FfiNikError::BirthDate,
                            "{context} case '{}'",
                            case.name
                        )
                    }
                    "serial" => {
                        assert_eq!(err, FfiNikError::Serial, "{context} case '{}'", case.name)
                    }
                    "region" => {
                        let expected_code = code.clone().unwrap();
                        assert_eq!(
                            err,
                            FfiNikError::Region {
                                code: expected_code
                            },
                            "{context} case '{}'",
                            case.name
                        );
                    }
                    other => panic!("unknown expected error '{other}' in case '{}'", case.name),
                }
            }
        }
    }

    #[test]
    fn nik_parse_vectors_match_embedded_and_custom_regions() {
        let vectors = load_vectors();
        assert_eq!(vectors.parse_cases.len(), 41);

        for case in &vectors.parse_cases {
            let custom = parse_nik_with_regions(case.nik.clone(), vectors.test_regions.clone());
            assert_parse_case(case, custom, "custom_regions");

            let embedded = parse_nik(case.nik.clone());
            assert_parse_case(case, embedded, "embedded_wilayah");
        }
    }

    #[test]
    fn nik_cross_check_vectors_all_match() {
        let vectors = load_vectors();
        assert_eq!(vectors.cross_check_cases.len(), 11);

        for case in &vectors.cross_check_cases {
            let info = parse_nik_with_regions(case.nik.clone(), vectors.test_regions.clone())
                .unwrap_or_else(|e| panic!("case '{}' failed parse: {e:?}", case.name));
            let res = cross_check_nik(
                info,
                case.printed_dob.clone(),
                case.printed_gender,
                case.printed_province_code.clone(),
                case.printed_regency_code.clone(),
            )
            .unwrap_or_else(|e| panic!("case '{}' failed cross-check: {e:?}", case.name));
            assert_eq!(
                res.reason_codes, case.expected_reasons,
                "case '{}'",
                case.name
            );
            assert_eq!(
                res.is_consistent,
                case.expected_reasons.is_empty(),
                "case '{}'",
                case.name
            );
            for code in &res.reason_codes {
                assert_eq!(reason_code_as_str(*code), code.as_str());
            }
        }
    }

    #[test]
    fn cross_check_rejects_invalid_dob_input() {
        let info = parse_nik("3171011204950001".to_owned()).unwrap();
        let err =
            cross_check_nik(info, Some("not-a-date".to_owned()), None, None, None).unwrap_err();
        assert_eq!(
            err,
            FfiNikError::InvalidDateInput {
                value: "not-a-date".to_owned()
            }
        );
    }

    #[test]
    fn region_lookup_handles_current_historical_and_invalid_codes() {
        assert!(region_exists("31".to_owned()));
        assert!(region_exists("317101".to_owned()));
        assert_eq!(region_name("317101".to_owned()), Some("Gambir".to_owned()));
        assert!(region_exists("910101".to_owned()));
        assert!(region_exists("930101".to_owned()));
        assert!(!region_exists("99".to_owned()));
        assert_eq!(region_name("99".to_owned()), None);
    }

    #[test]
    fn quality_metrics_match_ekyc_imaging_exactly() {
        let w = 32_u32;
        let h = 32_u32;

        // Flat RGB
        let flat_rgb = vec![128_u8; (w * h * 3) as usize];
        let ref_flat =
            ekyc_imaging::compute_quality_metrics(&RgbImage::new(w, h, flat_rgb.clone()).unwrap())
                .unwrap();
        let ffi_flat = compute_quality_metrics(flat_rgb, w, h, 3).unwrap();
        assert_eq!(ffi_flat.blur_laplacian_var, ref_flat.blur_laplacian_var);
        assert_eq!(ffi_flat.glare_ratio, ref_flat.glare_ratio);
        assert_eq!(ffi_flat.mean_luminance, ref_flat.mean_luminance);

        // Checkerboard RGB + RGBA parity
        let mut checker_rgb = Vec::with_capacity((w * h * 3) as usize);
        let mut checker_rgba = Vec::with_capacity((w * h * 4) as usize);
        for y in 0..h {
            for x in 0..w {
                let v = if (x + y) % 2 == 0 { 200 } else { 40 };
                checker_rgb.extend_from_slice(&[v, v, v]);
                checker_rgba.extend_from_slice(&[v, v, v, 255]);
            }
        }
        let ref_checker = ekyc_imaging::compute_quality_metrics(
            &RgbImage::new(w, h, checker_rgb.clone()).unwrap(),
        )
        .unwrap();
        let ffi_checker_rgb = compute_quality_metrics(checker_rgb, w, h, 3).unwrap();
        let ffi_checker_rgba = compute_quality_metrics(checker_rgba, w, h, 4).unwrap();
        assert_eq!(
            ffi_checker_rgb.blur_laplacian_var,
            ref_checker.blur_laplacian_var
        );
        assert_eq!(ffi_checker_rgb.glare_ratio, ref_checker.glare_ratio);
        assert_eq!(ffi_checker_rgb.mean_luminance, ref_checker.mean_luminance);
        assert_eq!(ffi_checker_rgba, ffi_checker_rgb);

        // Glare RGB (top 2 rows white out of 10x10 = 20%)
        let mut glare_rgb = vec![100_u8; 10 * 10 * 3];
        for px in glare_rgb.as_chunks_mut::<3>().0.iter_mut().take(20) {
            px[0] = 255;
            px[1] = 255;
            px[2] = 255;
        }
        let ref_glare = ekyc_imaging::compute_quality_metrics(
            &RgbImage::new(10, 10, glare_rgb.clone()).unwrap(),
        )
        .unwrap();
        let ffi_glare = compute_quality_metrics(glare_rgb, 10, 10, 3).unwrap();
        assert_eq!(ffi_glare.blur_laplacian_var, ref_glare.blur_laplacian_var);
        assert_eq!(ffi_glare.glare_ratio, ref_glare.glare_ratio);
        assert_eq!(ffi_glare.mean_luminance, ref_glare.mean_luminance);

        // Invalid inputs
        assert_eq!(
            compute_quality_metrics(vec![0; 12], 0, 2, 3),
            Err(FfiQualityError::InvalidDimensions {
                width: 0,
                height: 2
            })
        );
        assert_eq!(
            compute_quality_metrics(vec![0; 12], 2, 2, 2),
            Err(FfiQualityError::InvalidChannels { channels: 2 })
        );
        assert_eq!(
            compute_quality_metrics(vec![0; 11], 2, 2, 3),
            Err(FfiQualityError::BufferTooSmall {
                expected: 12,
                actual: 11
            })
        );
    }
}
