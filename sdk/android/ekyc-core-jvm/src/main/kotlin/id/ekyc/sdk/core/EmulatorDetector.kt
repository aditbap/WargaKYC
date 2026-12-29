package id.ekyc.sdk.core

/**
 * Snapshot of Android device & camera properties used for emulator, root, and
 * virtual-camera risk signals (untrusted client hints; server-side Play Integrity
 * remains authoritative).
 */
data class DeviceEnvironmentSnapshot(
    val fingerprint: String = "",
    val model: String = "",
    val manufacturer: String = "",
    val brand: String = "",
    val device: String = "",
    val product: String = "",
    val hardware: String = "",
    val board: String = "",
    val abis: List<String> = emptyList(),
    val qemuProp: String? = null,
    val hasTelephony: Boolean = true,
    val sensorCount: Int = 10,
    val cameraLabels: List<String> = emptyList(),
    val suBinaryPresent: Boolean = false,
    val testKeysTag: Boolean = false,
    val osVersion: String = "android",
)

/**
 * Pure-Kotlin detector emitting `env_flags` matched by `crates/ekyc-face/src/injection.rs`.
 */
object EmulatorDetector {
    const val SDK_VERSION = "0.1.0"

    private val VIRTUAL_CAMERA_KEYWORDS = listOf(
        "obs",
        "virtual",
        "manycam",
        "snap camera",
        "droidcam",
        "iriun",
        "epoccam",
        "camtwist",
        "splitcam",
        "xsplit",
        "youcam",
        "mmhmm",
        "loom",
        "v4l2loopback",
    )

    private val EMULATOR_FINGERPRINT_TOKENS = listOf(
        "generic",
        "unknown",
        "emulator",
        "sdk_gphone",
        "vbox86",
        "genymotion",
        "ranchu",
        "goldfish",
    )

    private val EMULATOR_MODEL_TOKENS = listOf(
        "google_sdk",
        "emulator",
        "android sdk built for x86",
        "sdk_gphone",
        "droid4x",
        "bluestacks",
        "nox",
        "andy",
    )

    private val EMULATOR_HARDWARE_TOKENS = listOf(
        "goldfish",
        "ranchu",
        "vbox86",
        "ttvm_x86",
        "nox",
        "bluestacks",
    )

    private val EMULATOR_PRODUCT_TOKENS = listOf(
        "sdk",
        "sdk_google",
        "sdk_x86",
        "sdk_gphone",
        "vbox86p",
        "emulator",
        "simulator",
    )

    fun isVirtualCameraLabel(label: String): Boolean {
        val lower = label.lowercase()
        return VIRTUAL_CAMERA_KEYWORDS.any { lower.contains(it) }
    }

    fun isEmulator(env: DeviceEnvironmentSnapshot): Boolean {
        val fp = env.fingerprint.lowercase()
        val model = env.model.lowercase()
        val manufacturer = env.manufacturer.lowercase()
        val brand = env.brand.lowercase()
        val device = env.device.lowercase()
        val product = env.product.lowercase()
        val hardware = env.hardware.lowercase()
        val board = env.board.lowercase()

        if (env.qemuProp == "1") return true
        if (EMULATOR_FINGERPRINT_TOKENS.any { fp.startsWith(it) || fp.contains("/$it") || fp.contains(":$it") }) {
            return true
        }
        if (EMULATOR_MODEL_TOKENS.any { model.contains(it) }) return true
        if (EMULATOR_HARDWARE_TOKENS.any { hardware.contains(it) || board.contains(it) }) return true
        if (EMULATOR_PRODUCT_TOKENS.any { product == it || product.startsWith("${it}_") }) return true
        if (manufacturer.contains("genymotion") || manufacturer.contains("bluestacks") || manufacturer.contains("nox")) {
            return true
        }
        if (brand.startsWith("generic") && device.startsWith("generic")) return true
        if (env.sensorCount == 0 && env.abis.any { it.contains("x86", ignoreCase = true) }) {
            return true
        }
        return false
    }

    fun detectEnvFlags(
        env: DeviceEnvironmentSnapshot,
        extraEnvFlags: List<String> = emptyList(),
    ): List<String> {
        val flags = LinkedHashSet<String>()
        if (isEmulator(env)) {
            flags.add("emulator")
        }
        if (env.cameraLabels.any { isVirtualCameraLabel(it) }) {
            flags.add("virtual_camera_suspected")
        }
        if (env.suBinaryPresent || env.testKeysTag) {
            flags.add("rooted")
        }
        for (raw in extraEnvFlags) {
            val clean = raw.trim().lowercase()
            if (clean.isNotEmpty()) flags.add(clean)
        }
        return flags.toList()
    }

    fun buildCaptureSignals(
        env: DeviceEnvironmentSnapshot,
        camera: CameraSignals? = null,
        integrityToken: String? = null,
        extraEnvFlags: List<String> = emptyList(),
    ): CaptureSignals {
        val cameraWithLabel = when {
            camera != null -> camera
            env.cameraLabels.isNotEmpty() -> CameraSignals(label = env.cameraLabels.first())
            else -> null
        }
        val extraFromCamera = if (cameraWithLabel?.label != null && isVirtualCameraLabel(cameraWithLabel.label)) {
            listOf("virtual_camera_suspected")
        } else {
            emptyList()
        }
        val flags = detectEnvFlags(env, extraEnvFlags + extraFromCamera)
        val attestation = if (!integrityToken.isNullOrBlank()) {
            AttestationSignals(type = "play_integrity", token = integrityToken)
        } else {
            AttestationSignals(type = "none")
        }
        return CaptureSignals(
            channel = "android_native",
            sdkVersion = SDK_VERSION,
            device = DeviceSignals(
                model = env.model.takeIf { it.isNotBlank() },
                os = env.osVersion.takeIf { it.isNotBlank() } ?: "android",
            ),
            camera = cameraWithLabel,
            attestation = attestation,
            envFlags = flags,
        )
    }
}
