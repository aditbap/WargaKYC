//! FFI- and WASM-friendly domain types mirrored from `ekyc-core`.

use ekyc_core::{Gender, NikCrossCheck, NikError, NikInfo, ReasonCode};
use serde::{Deserialize, Serialize};
use thiserror::Error;

/// Gender encoded in an Indonesian NIK (`DD > 40` for female).
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
#[cfg_attr(not(target_arch = "wasm32"), derive(uniffi::Enum))]
pub enum FfiGender {
    /// Male (`DD` in `01..=31`).
    Male,
    /// Female (`DD` in `41..=71`, i.e. `day + 40`).
    Female,
}

impl From<Gender> for FfiGender {
    fn from(value: Gender) -> Self {
        match value {
            Gender::Male => Self::Male,
            Gender::Female => Self::Female,
        }
    }
}

impl From<FfiGender> for Gender {
    fn from(value: FfiGender) -> Self {
        match value {
            FfiGender::Male => Self::Male,
            FfiGender::Female => Self::Female,
        }
    }
}

/// Machine-readable reason codes mirroring `ekyc_core::ReasonCode`.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "SCREAMING_SNAKE_CASE")]
#[cfg_attr(not(target_arch = "wasm32"), derive(uniffi::Enum))]
pub enum FfiReasonCode {
    /// Passive or active presentation attack detection failed.
    LivenessFailed,
    /// Stream/frame injection or virtual camera detected.
    InjectionDetected,
    /// Selfie face embedding does not match document face photo.
    FaceMismatch,
    /// Face similarity falls in the borderline manual-review zone.
    FaceBorderline,
    /// Document shows strong signs of digital forgery or tampering.
    DocumentForged,
    /// Document was photographed from a screen or printed copy.
    DocumentRecaptured,
    /// NIK failed structural, date, serial, or region validation.
    NikInvalid,
    /// NIK birth date does not match printed birth date.
    NikDobMismatch,
    /// NIK gender encoding does not match printed gender.
    NikGenderMismatch,
    /// NIK region code does not match printed address/province/city.
    NikAddressMismatch,
    /// Passport TD3 MRZ format or check-digit verification failed.
    MrzInvalid,
    /// Face matches an already-verified or blocked identity in 1:N index.
    DuplicateFace,
    /// Document image hash/pHash matches another session.
    DuplicateDocument,
    /// Image quality (blur, glare, framing, face quality) insufficient for verification.
    LowQuality,
    /// Internal check module errored or timed out (fail-closed to manual review).
    ModuleError,
}

impl FfiReasonCode {
    /// Convert into the core [`ReasonCode`] enum.
    #[must_use]
    pub const fn into_core(self) -> ReasonCode {
        match self {
            Self::LivenessFailed => ReasonCode::LivenessFailed,
            Self::InjectionDetected => ReasonCode::InjectionDetected,
            Self::FaceMismatch => ReasonCode::FaceMismatch,
            Self::FaceBorderline => ReasonCode::FaceBorderline,
            Self::DocumentForged => ReasonCode::DocumentForged,
            Self::DocumentRecaptured => ReasonCode::DocumentRecaptured,
            Self::NikInvalid => ReasonCode::NikInvalid,
            Self::NikDobMismatch => ReasonCode::NikDobMismatch,
            Self::NikGenderMismatch => ReasonCode::NikGenderMismatch,
            Self::NikAddressMismatch => ReasonCode::NikAddressMismatch,
            Self::MrzInvalid => ReasonCode::MrzInvalid,
            Self::DuplicateFace => ReasonCode::DuplicateFace,
            Self::DuplicateDocument => ReasonCode::DuplicateDocument,
            Self::LowQuality => ReasonCode::LowQuality,
            Self::ModuleError => ReasonCode::ModuleError,
        }
    }

    /// Canonical `SCREAMING_SNAKE_CASE` string code.
    #[must_use]
    pub const fn as_str(&self) -> &'static str {
        self.into_core().as_str()
    }
}

impl From<ReasonCode> for FfiReasonCode {
    fn from(value: ReasonCode) -> Self {
        match value {
            ReasonCode::LivenessFailed => Self::LivenessFailed,
            ReasonCode::InjectionDetected => Self::InjectionDetected,
            ReasonCode::FaceMismatch => Self::FaceMismatch,
            ReasonCode::FaceBorderline => Self::FaceBorderline,
            ReasonCode::DocumentForged => Self::DocumentForged,
            ReasonCode::DocumentRecaptured => Self::DocumentRecaptured,
            ReasonCode::NikInvalid => Self::NikInvalid,
            ReasonCode::NikDobMismatch => Self::NikDobMismatch,
            ReasonCode::NikGenderMismatch => Self::NikGenderMismatch,
            ReasonCode::NikAddressMismatch => Self::NikAddressMismatch,
            ReasonCode::MrzInvalid => Self::MrzInvalid,
            ReasonCode::DuplicateFace => Self::DuplicateFace,
            ReasonCode::DuplicateDocument => Self::DuplicateDocument,
            ReasonCode::LowQuality => Self::LowQuality,
            ReasonCode::ModuleError => Self::ModuleError,
        }
    }
}

impl From<FfiReasonCode> for ReasonCode {
    fn from(value: FfiReasonCode) -> Self {
        value.into_core()
    }
}

/// Errors returned by NIK parsing and cross-check functions.
#[derive(Debug, Error, Clone, PartialEq, Eq)]
#[cfg_attr(not(target_arch = "wasm32"), derive(uniffi::Error))]
pub enum FfiNikError {
    /// Input is not exactly 16 ASCII digits.
    #[error("NIK must be 16 ASCII digits")]
    Format,

    /// Encoded day/month/year cannot form a valid calendar date in 1900 or 2000 century.
    #[error("NIK birth date is invalid")]
    BirthDate,

    /// Province (`PP`), regency (`PPKK`), or district (`PPKKCC`) code does not exist.
    #[error("unknown region code: {code}")]
    Region {
        /// Unknown dotless administrative region code.
        code: String,
    },

    /// Serial suffix (`NNNN`) is `0000`.
    #[error("NIK serial number cannot be 0000")]
    Serial,

    /// Supplied `printed_dob` string is not a valid ISO-8601 date (`YYYY-MM-DD`).
    #[error("invalid ISO-8601 birth date input: {value}")]
    InvalidDateInput {
        /// Rejected date input string.
        value: String,
    },
}

impl From<NikError> for FfiNikError {
    fn from(value: NikError) -> Self {
        match value {
            NikError::Format => Self::Format,
            NikError::BirthDate => Self::BirthDate,
            NikError::Region(code) => Self::Region { code },
            NikError::Serial => Self::Serial,
        }
    }
}

/// Parsed fields extracted from a structurally valid 16-digit Indonesian NIK.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(not(target_arch = "wasm32"), derive(uniffi::Record))]
pub struct FfiNikInfo {
    /// 2-digit province code (`PP`).
    pub province: String,
    /// 4-digit regency/city code (`PPKK`).
    pub regency: String,
    /// 6-digit district code (`PPKKCC`).
    pub district: String,
    /// Day of birth (`1..=31`, after subtracting 40 for females).
    pub day: u8,
    /// Month of birth (`1..=12`).
    pub month: u8,
    /// Two-digit birth year (`0..=99`).
    pub yy: u8,
    /// `true` when `DD > 40`.
    pub is_female: bool,
    /// Decoded gender.
    pub gender: FfiGender,
    /// 4-digit serial suffix (`0001..=9999`).
    pub serial: String,
}

impl From<NikInfo> for FfiNikInfo {
    fn from(value: NikInfo) -> Self {
        Self {
            province: value.province,
            regency: value.regency,
            district: value.district,
            day: value.day,
            month: value.month,
            yy: value.yy,
            is_female: value.is_female,
            gender: value.gender.into(),
            serial: value.serial,
        }
    }
}

impl From<&FfiNikInfo> for NikInfo {
    fn from(value: &FfiNikInfo) -> Self {
        Self {
            province: value.province.clone(),
            regency: value.regency.clone(),
            district: value.district.clone(),
            day: value.day,
            month: value.month,
            yy: value.yy,
            is_female: value.is_female,
            gender: value.gender.into(),
            serial: value.serial.clone(),
        }
    }
}

/// Result of cross-checking a parsed [`FfiNikInfo`] against printed KTP document fields.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(not(target_arch = "wasm32"), derive(uniffi::Record))]
pub struct FfiNikCrossCheck {
    /// Whether `printed_dob` matched (`None` if omitted).
    pub dob_matches: Option<bool>,
    /// Whether `printed_gender` matched (`None` if omitted).
    pub gender_matches: Option<bool>,
    /// Whether `printed_province_code` and `printed_regency_code` matched (`None` if both omitted).
    pub address_matches: Option<bool>,
    /// `true` if all provided printed fields match the NIK.
    pub is_consistent: bool,
    /// Reason codes for any detected mismatches.
    pub reason_codes: Vec<FfiReasonCode>,
}

impl From<NikCrossCheck> for FfiNikCrossCheck {
    fn from(value: NikCrossCheck) -> Self {
        let is_consistent = value.is_consistent();
        Self {
            dob_matches: value.dob_matches,
            gender_matches: value.gender_matches,
            address_matches: value.address_matches,
            is_consistent,
            reason_codes: value.reason_codes.into_iter().map(Into::into).collect(),
        }
    }
}

/// Objective image quality metrics matching `ekyc_imaging::QualityMetrics`.
#[derive(Debug, Clone, Copy, PartialEq, Serialize, Deserialize)]
#[cfg_attr(not(target_arch = "wasm32"), derive(uniffi::Record))]
pub struct FfiQualityMetrics {
    /// Variance of the 3x3 discrete Laplacian on grayscale luminance (higher = sharper).
    pub blur_laplacian_var: f32,
    /// Fraction of pixels with saturated luminance (`>= 250.0` in `[0, 255]`).
    pub glare_ratio: f32,
    /// Mean Rec. 601 luminance in `[0.0, 255.0]`.
    pub mean_luminance: f32,
}

/// Errors returned by [`crate::compute_quality_metrics`].
#[derive(Debug, Error, Clone, PartialEq, Eq)]
#[cfg_attr(not(target_arch = "wasm32"), derive(uniffi::Error))]
pub enum FfiQualityError {
    /// Image width or height was zero.
    #[error("invalid image dimensions: {width}x{height}")]
    InvalidDimensions {
        /// Supplied width in pixels.
        width: u32,
        /// Supplied height in pixels.
        height: u32,
    },

    /// Channel count must be 3 (RGB) or 4 (RGBA).
    #[error("unsupported channel count: {channels} (expected 3 or 4)")]
    InvalidChannels {
        /// Supplied channel count.
        channels: u8,
    },

    /// Supplied pixel buffer is shorter than `width * height * channels`.
    #[error("pixel buffer too small: expected at least {expected} bytes, got {actual}")]
    BufferTooSmall {
        /// Minimum required buffer length in bytes.
        expected: u64,
        /// Actual buffer length in bytes.
        actual: u64,
    },
}
