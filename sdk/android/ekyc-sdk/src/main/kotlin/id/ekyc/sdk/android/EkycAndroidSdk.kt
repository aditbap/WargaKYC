package id.ekyc.sdk.android

import android.app.Activity
import android.content.Context
import android.content.Intent
import androidx.activity.result.contract.ActivityResultContract
import id.ekyc.sdk.core.EkycLocale
import id.ekyc.sdk.core.Workflow

/**
 * Configuration passed to [EkycVerificationContract] to launch the native Android capture flow.
 */
data class EkycConfig(
    val apiBaseUrl: String,
    val sessionId: String,
    val sessionToken: String,
    val workflow: Workflow = Workflow.KTP_SELFIE,
    val locale: EkycLocale = EkycLocale.ID_ID,
    val playIntegrityCloudProjectNumber: Long? = null,
)

/**
 * Terminal outcome returned by [EkycVerificationActivity].
 */
sealed class EkycActivityResult {
    data class Submitted(val sessionId: String, val status: String) : EkycActivityResult()
    data class Cancelled(val sessionId: String) : EkycActivityResult()
    data class Failed(val message: String) : EkycActivityResult()
}

/**
 * Strongly-typed `ActivityResultContract` for launching [EkycVerificationActivity].
 */
class EkycVerificationContract : ActivityResultContract<EkycConfig, EkycActivityResult>() {
    override fun createIntent(context: Context, input: EkycConfig): Intent =
        Intent(context, EkycVerificationActivity::class.java).apply {
            putExtra(EXTRA_API_BASE_URL, input.apiBaseUrl)
            putExtra(EXTRA_SESSION_ID, input.sessionId)
            putExtra(EXTRA_SESSION_TOKEN, input.sessionToken)
            putExtra(EXTRA_WORKFLOW, input.workflow.wireName)
            putExtra(EXTRA_LOCALE, input.locale.tag)
            input.playIntegrityCloudProjectNumber?.let {
                putExtra(EXTRA_PLAY_PROJECT_NUMBER, it)
            }
        }

    override fun parseResult(resultCode: Int, intent: Intent?): EkycActivityResult {
        val sessionId = intent?.getStringExtra(EXTRA_RESULT_SESSION_ID).orEmpty()
        return when (resultCode) {
            Activity.RESULT_OK -> EkycActivityResult.Submitted(
                sessionId = sessionId,
                status = intent?.getStringExtra(EXTRA_RESULT_STATUS) ?: "submitted",
            )
            RESULT_FAILED -> EkycActivityResult.Failed(
                message = intent?.getStringExtra(EXTRA_RESULT_ERROR) ?: "Verification failed",
            )
            else -> EkycActivityResult.Cancelled(sessionId = sessionId)
        }
    }

    companion object {
        const val EXTRA_API_BASE_URL = "id.ekyc.extra.API_BASE_URL"
        const val EXTRA_SESSION_ID = "id.ekyc.extra.SESSION_ID"
        const val EXTRA_SESSION_TOKEN = "id.ekyc.extra.SESSION_TOKEN"
        const val EXTRA_WORKFLOW = "id.ekyc.extra.WORKFLOW"
        const val EXTRA_LOCALE = "id.ekyc.extra.LOCALE"
        const val EXTRA_PLAY_PROJECT_NUMBER = "id.ekyc.extra.PLAY_PROJECT_NUMBER"

        const val EXTRA_RESULT_SESSION_ID = "id.ekyc.result.SESSION_ID"
        const val EXTRA_RESULT_STATUS = "id.ekyc.result.STATUS"
        const val EXTRA_RESULT_ERROR = "id.ekyc.result.ERROR"
        const val RESULT_FAILED = Activity.RESULT_FIRST_USER + 1
    }
}
