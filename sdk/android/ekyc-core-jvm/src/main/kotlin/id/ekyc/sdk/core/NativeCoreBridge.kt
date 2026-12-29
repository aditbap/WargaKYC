package id.ekyc.sdk.core

import uniffi.ekyc_core_ffi.FfiGender
import uniffi.ekyc_core_ffi.FfiNikCrossCheck
import uniffi.ekyc_core_ffi.FfiNikInfo
import uniffi.ekyc_core_ffi.computeQualityMetrics as ffiComputeQualityMetrics
import uniffi.ekyc_core_ffi.crossCheckNik as ffiCrossCheckNik
import uniffi.ekyc_core_ffi.parseNik as ffiParseNik
import uniffi.ekyc_core_ffi.parseNikWithRegions as ffiParseNikWithRegions
import uniffi.ekyc_core_ffi.regionExists as ffiRegionExists
import uniffi.ekyc_core_ffi.regionName as ffiRegionName

/**
 * Abstraction over the Rust `ekyc-core-ffi` UniFFI bindings (T3.3).
 */
interface NativeCoreBridge {
    fun computeQualityMetrics(
        pixels: ByteArray,
        width: Int,
        height: Int,
        channels: Int,
    ): QualityMetrics

    fun parseNik(nik: String): FfiNikInfo

    fun parseNikWithRegions(nik: String, regions: List<String>): FfiNikInfo

    fun crossCheckNik(
        info: FfiNikInfo,
        printedDob: String? = null,
        printedGender: FfiGender? = null,
        printedProvinceCode: String? = null,
        printedRegencyCode: String? = null,
    ): FfiNikCrossCheck

    fun regionExists(code: String): Boolean

    fun regionName(code: String): String?
}

/**
 * Default bridge backed by the compiled `ekyc_core_ffi` native library via UniFFI / JNA.
 */
object UniFfiCoreBridge : NativeCoreBridge {
    override fun computeQualityMetrics(
        pixels: ByteArray,
        width: Int,
        height: Int,
        channels: Int,
    ): QualityMetrics {
        val m = ffiComputeQualityMetrics(pixels, width.toUInt(), height.toUInt(), channels.toUByte())
        return QualityMetrics(
            blurLaplacianVar = m.blurLaplacianVar,
            glareRatio = m.glareRatio,
            meanLuminance = m.meanLuminance,
        )
    }

    override fun parseNik(nik: String): FfiNikInfo = ffiParseNik(nik)

    override fun parseNikWithRegions(nik: String, regions: List<String>): FfiNikInfo =
        ffiParseNikWithRegions(nik, regions)

    override fun crossCheckNik(
        info: FfiNikInfo,
        printedDob: String?,
        printedGender: FfiGender?,
        printedProvinceCode: String?,
        printedRegencyCode: String?,
    ): FfiNikCrossCheck = ffiCrossCheckNik(
        info,
        printedDob,
        printedGender,
        printedProvinceCode,
        printedRegencyCode,
    )

    override fun regionExists(code: String): Boolean = ffiRegionExists(code)

    override fun regionName(code: String): String? = ffiRegionName(code)
}
