package id.ekyc.sdk.android

import android.content.Context
import android.content.pm.PackageManager
import android.hardware.Sensor
import android.hardware.SensorManager
import android.hardware.camera2.CameraCharacteristics
import android.hardware.camera2.CameraManager
import android.os.Build
import id.ekyc.sdk.core.DeviceEnvironmentSnapshot
import java.io.File

/**
 * Collects untrusted Android device, sensor, camera, and root indicators into a
 * [DeviceEnvironmentSnapshot] consumed by [id.ekyc.sdk.core.EmulatorDetector].
 */
object AndroidEnvironmentProbe {
    private val SU_PATHS = listOf(
        "/system/bin/su",
        "/system/xbin/su",
        "/sbin/su",
        "/system/app/Superuser.apk",
        "/data/local/xbin/su",
        "/data/local/bin/su",
    )

    fun capture(context: Context): DeviceEnvironmentSnapshot {
        val sensorManager = context.getSystemService(Context.SENSOR_SERVICE) as? SensorManager
        val sensorCount = sensorManager?.getSensorList(Sensor.TYPE_ALL)?.size ?: 0
        val hasTelephony = context.packageManager.hasSystemFeature(PackageManager.FEATURE_TELEPHONY)
        val cameraLabels = collectCameraLabels(context)
        val qemuProp = readSystemProperty("ro.kernel.qemu")
        val suPresent = SU_PATHS.any { runCatching { File(it).exists() }.getOrDefault(false) }
        val testKeys = Build.TAGS?.contains("test-keys", ignoreCase = true) == true

        return DeviceEnvironmentSnapshot(
            fingerprint = Build.FINGERPRINT.orEmpty(),
            model = Build.MODEL.orEmpty(),
            manufacturer = Build.MANUFACTURER.orEmpty(),
            brand = Build.BRAND.orEmpty(),
            device = Build.DEVICE.orEmpty(),
            product = Build.PRODUCT.orEmpty(),
            hardware = Build.HARDWARE.orEmpty(),
            board = Build.BOARD.orEmpty(),
            abis = Build.SUPPORTED_ABIS?.toList().orEmpty(),
            qemuProp = qemuProp,
            hasTelephony = hasTelephony,
            sensorCount = sensorCount,
            cameraLabels = cameraLabels,
            suBinaryPresent = suPresent,
            testKeysTag = testKeys,
            osVersion = "android ${Build.VERSION.RELEASE.orEmpty()}".trim(),
        )
    }

    private fun collectCameraLabels(context: Context): List<String> {
        val manager = context.getSystemService(Context.CAMERA_SERVICE) as? CameraManager ?: return emptyList()
        return runCatching {
            manager.cameraIdList.map { id ->
                val chars = manager.getCameraCharacteristics(id)
                val facing = when (chars.get(CameraCharacteristics.LENS_FACING)) {
                    CameraCharacteristics.LENS_FACING_FRONT -> "front"
                    CameraCharacteristics.LENS_FACING_BACK -> "back"
                    CameraCharacteristics.LENS_FACING_EXTERNAL -> "external"
                    else -> "unknown"
                }
                "camera2:$id:$facing"
            }
        }.getOrDefault(emptyList())
    }

    private fun readSystemProperty(key: String): String? = runCatching {
        val cls = Class.forName("android.os.SystemProperties")
        val method = cls.getMethod("get", String::class.java)
        (method.invoke(null, key) as? String)?.takeIf { it.isNotBlank() }
    }.getOrNull()
}
