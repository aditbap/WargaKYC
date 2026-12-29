package id.ekyc.demo

import android.os.Bundle
import android.widget.Button
import android.widget.EditText
import android.widget.TextView
import androidx.appcompat.app.AppCompatActivity
import id.ekyc.sdk.android.EkycActivityResult
import id.ekyc.sdk.android.EkycConfig
import id.ekyc.sdk.android.EkycVerificationContract
import id.ekyc.sdk.core.EkycLocale
import id.ekyc.sdk.core.Workflow

class MainActivity : AppCompatActivity() {
    private lateinit var resultText: TextView

    private val launcher = registerForActivityResult(EkycVerificationContract()) { result ->
        resultText.text = when (result) {
            is EkycActivityResult.Submitted -> "Submitted: ${result.sessionId} (${result.status})"
            is EkycActivityResult.Cancelled -> "Cancelled: ${result.sessionId}"
            is EkycActivityResult.Failed -> "Failed: ${result.message}"
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        setContentView(R.layout.activity_main)

        val apiUrlInput = findViewById<EditText>(R.id.input_api_url)
        val sessionIdInput = findViewById<EditText>(R.id.input_session_id)
        val tokenInput = findViewById<EditText>(R.id.input_session_token)
        val workflowInput = findViewById<EditText>(R.id.input_workflow)
        val localeInput = findViewById<EditText>(R.id.input_locale)
        val projectInput = findViewById<EditText>(R.id.input_play_project_number)
        val startButton = findViewById<Button>(R.id.btn_launch_ekyc)
        resultText = findViewById(R.id.txt_result)

        startButton.setOnClickListener {
            val workflow = runCatching {
                Workflow.fromWireName(workflowInput.text.toString().trim().ifEmpty { "ktp_selfie" })
            }.getOrDefault(Workflow.KTP_SELFIE)
            val locale = EkycLocale.fromTag(localeInput.text.toString().trim().ifEmpty { "id-ID" })
            val projectNum = projectInput.text.toString().trim().toLongOrNull()

            launcher.launch(
                EkycConfig(
                    apiBaseUrl = apiUrlInput.text.toString().trim(),
                    sessionId = sessionIdInput.text.toString().trim(),
                    sessionToken = tokenInput.text.toString().trim(),
                    workflow = workflow,
                    locale = locale,
                    playIntegrityCloudProjectNumber = projectNum,
                ),
            )
        }
    }
}
