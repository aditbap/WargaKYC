import Foundation

/// Abstraction over the Rust `ekyc-core-ffi` UniFFI Swift bindings (T3.3).
public protocol NativeCoreBridge: Sendable {
    func computeQualityMetrics(pixels: Data, width: Int, height: Int, channels: Int) throws -> QualityMetrics
    func regionExists(code: String) -> Bool
    func regionName(code: String) -> String?
}

#if EKYC_UNIFFI_LINKED
/// Default bridge backed by compiled `ekyc_core_ffi` via UniFFI Swift bindings.
public struct UniFfiCoreBridge: NativeCoreBridge, Sendable {
    public init() {}

    public func computeQualityMetrics(
        pixels: Data,
        width: Int,
        height: Int,
        channels: Int
    ) throws -> QualityMetrics {
        let m = try ekyc_core_ffi_quality(pixels: pixels, width: width, height: height, channels: channels)
        return QualityMetrics(
            blurLaplacianVar: m.blurLaplacianVar,
            glareRatio: m.glareRatio,
            meanLuminance: m.meanLuminance
        )
    }

    public func parseNik(nik: String) throws -> FfiNikInfo {
        try ekyc_core_ffi_parse_nik(nik: nik)
    }

    public func parseNikWithRegions(nik: String, regions: [String]) throws -> FfiNikInfo {
        try ekyc_core_ffi_parse_nik_with_regions(nik: nik, regions: regions)
    }

    public func crossCheckNik(
        info: FfiNikInfo,
        printedDob: String? = nil,
        printedGender: FfiGender? = nil,
        printedProvinceCode: String? = nil,
        printedRegencyCode: String? = nil
    ) throws -> FfiNikCrossCheck {
        try ekyc_core_ffi_cross_check_nik(
            info: info,
            printedDob: printedDob,
            printedGender: printedGender,
            printedProvinceCode: printedProvinceCode,
            printedRegencyCode: printedRegencyCode
        )
    }

    public func regionExists(code: String) -> Bool {
        ekyc_core_ffi_region_exists(code: code)
    }

    public func regionName(code: String) -> String? {
        ekyc_core_ffi_region_name(code: code)
    }
}

private func ekyc_core_ffi_quality(
    pixels: Data,
    width: Int,
    height: Int,
    channels: Int
) throws -> FfiQualityMetrics {
    try computeQualityMetrics(
        pixels: pixels,
        width: UInt32(width),
        height: UInt32(height),
        channels: UInt8(channels)
    )
}

private func ekyc_core_ffi_parse_nik(nik: String) throws -> FfiNikInfo {
    try parseNik(nik: nik)
}

private func ekyc_core_ffi_parse_nik_with_regions(nik: String, regions: [String]) throws -> FfiNikInfo {
    try parseNikWithRegions(nik: nik, regions: regions)
}

private func ekyc_core_ffi_cross_check_nik(
    info: FfiNikInfo,
    printedDob: String?,
    printedGender: FfiGender?,
    printedProvinceCode: String?,
    printedRegencyCode: String?
) throws -> FfiNikCrossCheck {
    try crossCheckNik(
        info: info,
        printedDob: printedDob,
        printedGender: printedGender,
        printedProvinceCode: printedProvinceCode,
        printedRegencyCode: printedRegencyCode
    )
}

private func ekyc_core_ffi_region_exists(code: String) -> Bool {
    regionExists(code: code)
}

private func ekyc_core_ffi_region_name(code: String) -> String? {
    regionName(code: code)
}
#endif
