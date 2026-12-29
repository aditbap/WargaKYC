package id.ekyc.reactnative

import android.app.Activity
import android.content.Intent
import com.facebook.react.bridge.Arguments
import com.facebook.react.bridge.BaseActivityEventListener
import com.facebook.react.bridge.Promise
import com.facebook.react.bridge.ReactApplicationContext
import com.facebook.react.bridge.ReactContextBaseJavaModule
import com.facebook.react.bridge.ReactMethod
import com.facebook.react.bridge.ReadableMap
import id.ekyc.sdk.android.EkycVerificationActivity
import id.ekyc.sdk.android.EkycVerificationContract

class EkycSdkModule(
    reactContext: ReactApplicationContext,
) : ReactContextBaseJavaModule(reactContext) {
    private var pendingPromise: Promise? = null
    private var pendingSessionId: String = ""

    private val activityListener = object : BaseActivityEventListener() {
        override fun onActivityResult(
            activity: Activity,
            requestCode: Int,
            resultCode: Int,
            data: Intent?,
        ) {
            if (requestCode != REQUEST_CODE) return
            val promise = pendingPromise ?: return
            val fallback = pendingSessionId
            pendingPromise = null
            pendingSessionId = ""

            val sessionId = data?.getStringExtra(EkycVerificationContract.EXTRA_RESULT_SESSION_ID) ?: fallback
            val result = Arguments.createMap().apply {
                putString("sessionId", sessionId)
                when (resultCode) {
                    Activity.RESULT_OK -> {
                        putString("outcome", "submitted")
                        putString(
                            "status",
                            data?.getStringExtra(EkycVerificationContract.EXTRA_RESULT_STATUS) ?: "submitted",
                        )
                    }
                    EkycVerificationContract.RESULT_FAILED -> {
                        putString("outcome", "failed")
                        putString(
                            "message",
                            data?.getStringExtra(EkycVerificationContract.EXTRA_RESULT_ERROR) ?: "Verification failed",
                        )
                    }
                    else -> putString("outcome", "cancelled")
                }
            }
            promise.resolve(result)
        }
    }

    init {
        reactContext.addActivityEventListener(activityListener)
    }

    override fun getName(): String = "EkycSdk"

    @ReactMethod
    fun startVerification(options: ReadableMap, promise: Promise) {
        val activity = reactApplicationContext.currentActivity
        if (activity == null) {
            promise.reject("NO_ACTIVITY", "An active Android Activity is required")
            return
        }
        if (pendingPromise != null) {
            promise.reject("IN_PROGRESS", "An eKYC verification flow is already running")
            return
        }

        val apiBaseUrl = options.getString("apiBaseUrl").orEmpty().trim()
        val sessionId = options.getString("sessionId").orEmpty().trim()
        val sessionToken = options.getString("sessionToken").orEmpty().trim()
        val workflow = options.getString("workflow") ?: "ktp_selfie"
        val locale = options.getString("locale") ?: "id-ID"

        if (apiBaseUrl.isEmpty() || sessionId.isEmpty() || sessionToken.isEmpty()) {
            promise.reject("INVALID_ARGS", "apiBaseUrl, sessionId, and sessionToken are required")
            return
        }

        pendingPromise = promise
        pendingSessionId = sessionId

        val intent = Intent(activity, EkycVerificationActivity::class.java).apply {
            putExtra(EkycVerificationContract.EXTRA_API_BASE_URL, apiBaseUrl)
            putExtra(EkycVerificationContract.EXTRA_SESSION_ID, sessionId)
            putExtra(EkycVerificationContract.EXTRA_SESSION_TOKEN, sessionToken)
            putExtra(EkycVerificationContract.EXTRA_WORKFLOW, workflow)
            putExtra(EkycVerificationContract.EXTRA_LOCALE, locale)
            if (options.hasKey("playIntegrityCloudProjectNumber") && !options.isNull("playIntegrityCloudProjectNumber")) {
                putExtra(
                    EkycVerificationContract.EXTRA_PLAY_PROJECT_NUMBER,
                    options.getDouble("playIntegrityCloudProjectNumber").toLong(),
                )
            }
        }
        activity.startActivityForResult(intent, REQUEST_CODE)
    }

    companion object {
        private const val REQUEST_CODE = 0xE1C1
    }
}
