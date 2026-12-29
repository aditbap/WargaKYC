package id.ekyc.sdk.android

import android.content.Context
import com.google.android.gms.tasks.Tasks
import com.google.android.play.core.integrity.IntegrityManagerFactory
import com.google.android.play.core.integrity.IntegrityTokenRequest
import id.ekyc.sdk.core.PlayIntegrityTokenProvider
import java.util.concurrent.TimeUnit

/**
 * Requests a Google Play Integrity token bound to the server-derived session nonce.
 * Must be invoked from a background thread because it awaits the Play Services Task.
 */
class GooglePlayIntegrityProvider(
    context: Context,
    private val cloudProjectNumber: Long? = null,
    private val timeoutSeconds: Long = 10L,
) : PlayIntegrityTokenProvider {
    private val integrityManager = IntegrityManagerFactory.create(context.applicationContext)

    override fun requestToken(nonce: String): String? = runCatching {
        val builder = IntegrityTokenRequest.builder().setNonce(nonce)
        if (cloudProjectNumber != null && cloudProjectNumber > 0L) {
            builder.setCloudProjectNumber(cloudProjectNumber)
        }
        val task = integrityManager.requestIntegrityToken(builder.build())
        val response = Tasks.await(task, timeoutSeconds, TimeUnit.SECONDS)
        response.token()?.takeIf { it.isNotBlank() }
    }.getOrNull()
}
