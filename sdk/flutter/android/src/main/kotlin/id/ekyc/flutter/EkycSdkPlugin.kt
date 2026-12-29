package id.ekyc.flutter

import android.app.Activity
import android.content.Intent
import id.ekyc.sdk.android.EkycVerificationActivity
import id.ekyc.sdk.android.EkycVerificationContract
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.PluginRegistry

class EkycSdkPlugin :
    FlutterPlugin,
    MethodChannel.MethodCallHandler,
    ActivityAware,
    PluginRegistry.ActivityResultListener {
    private lateinit var channel: MethodChannel
    private var activityBinding: ActivityPluginBinding? = null
    private var pendingResult: MethodChannel.Result? = null
    private var pendingSessionId: String = ""

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel = MethodChannel(binding.binaryMessenger, "id.ekyc/sdk")
        channel.setMethodCallHandler(this)
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel.setMethodCallHandler(null)
    }

    override fun onAttachedToActivity(binding: ActivityPluginBinding) {
        activityBinding = binding
        binding.addActivityResultListener(this)
    }

    override fun onReattachedToActivityForConfigChanges(binding: ActivityPluginBinding) {
        onAttachedToActivity(binding)
    }

    override fun onDetachedFromActivityForConfigChanges() {
        onDetachedFromActivity()
    }

    override fun onDetachedFromActivity() {
        activityBinding?.removeActivityResultListener(this)
        activityBinding = null
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        if (call.method != "startVerification") {
            result.notImplemented()
            return
        }
        val activity = activityBinding?.activity
        if (activity == null) {
            result.error("NO_ACTIVITY", "An active Android Activity is required", null)
            return
        }
        if (pendingResult != null) {
            result.error("IN_PROGRESS", "An eKYC verification flow is already running", null)
            return
        }

        val apiBaseUrl = call.argument<String>("apiBaseUrl").orEmpty().trim()
        val sessionId = call.argument<String>("sessionId").orEmpty().trim()
        val sessionToken = call.argument<String>("sessionToken").orEmpty().trim()
        val workflow = call.argument<String>("workflow") ?: "ktp_selfie"
        val locale = call.argument<String>("locale") ?: "id-ID"
        val playProjectNumber = call.argument<Number>("playIntegrityCloudProjectNumber")?.toLong()

        if (apiBaseUrl.isEmpty() || sessionId.isEmpty() || sessionToken.isEmpty()) {
            result.error("INVALID_ARGS", "apiBaseUrl, sessionId, and sessionToken are required", null)
            return
        }

        pendingResult = result
        pendingSessionId = sessionId

        val intent = Intent(activity, EkycVerificationActivity::class.java).apply {
            putExtra(EkycVerificationContract.EXTRA_API_BASE_URL, apiBaseUrl)
            putExtra(EkycVerificationContract.EXTRA_SESSION_ID, sessionId)
            putExtra(EkycVerificationContract.EXTRA_SESSION_TOKEN, sessionToken)
            putExtra(EkycVerificationContract.EXTRA_WORKFLOW, workflow)
            putExtra(EkycVerificationContract.EXTRA_LOCALE, locale)
            if (playProjectNumber != null && playProjectNumber > 0L) {
                putExtra(EkycVerificationContract.EXTRA_PLAY_PROJECT_NUMBER, playProjectNumber)
            }
        }
        activity.startActivityForResult(intent, REQUEST_CODE)
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        if (requestCode != REQUEST_CODE) return false
        val callback = pendingResult ?: return true
        val fallbackSession = pendingSessionId
        pendingResult = null
        pendingSessionId = ""

        val sessionId = data?.getStringExtra(EkycVerificationContract.EXTRA_RESULT_SESSION_ID) ?: fallbackSession
        val payload = when (resultCode) {
            Activity.RESULT_OK -> mapOf(
                "outcome" to "submitted",
                "sessionId" to sessionId,
                "status" to (data?.getStringExtra(EkycVerificationContract.EXTRA_RESULT_STATUS) ?: "submitted"),
            )
            EkycVerificationContract.RESULT_FAILED -> mapOf(
                "outcome" to "failed",
                "sessionId" to sessionId,
                "message" to (data?.getStringExtra(EkycVerificationContract.EXTRA_RESULT_ERROR) ?: "Verification failed"),
            )
            else -> mapOf(
                "outcome" to "cancelled",
                "sessionId" to sessionId,
            )
        }
        callback.success(payload)
        return true
    }

    companion object {
        private const val REQUEST_CODE = 0xE1C0
    }
}
