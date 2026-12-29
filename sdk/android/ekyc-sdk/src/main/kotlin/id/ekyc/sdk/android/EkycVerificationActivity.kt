package id.ekyc.sdk.android

import android.Manifest
import android.app.Activity
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Bundle
import android.widget.Button
import android.widget.TextView
import androidx.activity.result.contract.ActivityResultContracts
import androidx.appcompat.app.AppCompatActivity
import androidx.camera.view.PreviewView
import androidx.core.content.ContextCompat
import id.ekyc.sdk.core.ChallengeStateMachine
import id.ekyc.sdk.core.EkycApiClient
import id.ekyc.sdk.core.EkycLocale
import id.ekyc.sdk.core.EkycMessages
import id.ekyc.sdk.core.EkycSessionController
import id.ekyc.sdk.core.EkycUiStrings
import id.ekyc.sdk.core.PreparedCapture
import id.ekyc.sdk.core.QualityThresholds
import id.ekyc.sdk.core.UniFfiCoreBridge
import id.ekyc.sdk.core.Workflow
import java.util.concurrent.Executors

/**
 * Full-screen capture Activity executing the eKYC flow with CameraX, UniFFI local
 * quality checks, emulator/environment telemetry, and Google Play Integrity attestation.
 */
class EkycVerificationActivity : AppCompatActivity() {
    private val ioExecutor = Executors.newSingleThreadExecutor()
    private lateinit var previewView: PreviewView
    private lateinit var overlayView: EkycOverlayView
    private lateinit var promptText: TextView
    private lateinit var statusText: TextView
    private lateinit var captureButton: Button
    private lateinit var cancelButton: Button

    private lateinit var sessionId: String
    private lateinit var workflow: Workflow
    private lateinit var strings: EkycUiStrings
    private lateinit var controller: EkycSessionController
    private lateinit var cameraController: CameraXCaptureController

    private var prepared: PreparedCapture? = null
    private var documentBytes: ByteArray? = null
    private var challengeMachine: ChallengeStateMachine? = null
    private var capturingDocument: Boolean = true

    private val permissionLauncher = registerForActivityResult(
        ActivityResultContracts.RequestPermission(),
    ) { granted ->
        if (granted) {
            beginSession()
        } else {
            finishWithError("Camera permission is required for identity verification")
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        setContentView(R.layout.activity_ekyc_verification)

        previewView = findViewById(R.id.ekyc_preview)
        overlayView = findViewById(R.id.ekyc_overlay)
        promptText = findViewById(R.id.ekyc_prompt)
        statusText = findViewById(R.id.ekyc_status)
        captureButton = findViewById(R.id.ekyc_capture_btn)
        cancelButton = findViewById(R.id.ekyc_cancel_btn)

        val apiBaseUrl = intent.getStringExtra(EkycVerificationContract.EXTRA_API_BASE_URL).orEmpty()
        sessionId = intent.getStringExtra(EkycVerificationContract.EXTRA_SESSION_ID).orEmpty()
        val sessionToken = intent.getStringExtra(EkycVerificationContract.EXTRA_SESSION_TOKEN).orEmpty()
        workflow = runCatching {
            Workflow.fromWireName(intent.getStringExtra(EkycVerificationContract.EXTRA_WORKFLOW) ?: "ktp_selfie")
        }.getOrDefault(Workflow.KTP_SELFIE)
        val locale = EkycLocale.fromTag(intent.getStringExtra(EkycVerificationContract.EXTRA_LOCALE) ?: "id-ID")
        val cloudProject = intent.getLongExtra(EkycVerificationContract.EXTRA_PLAY_PROJECT_NUMBER, 0L)
            .takeIf { it > 0L }

        if (apiBaseUrl.isBlank() || sessionId.isBlank() || sessionToken.isBlank()) {
            finishWithError("Missing session configuration")
            return
        }

        strings = EkycMessages.forLocale(locale)
        captureButton.text = strings.startVerification
        cancelButton.text = strings.cancel
        cancelButton.setOnClickListener {
            setResult(Activity.RESULT_CANCELED, Intent().putExtra(EkycVerificationContract.EXTRA_RESULT_SESSION_ID, sessionId))
            finish()
        }

        val nativeBridge = runCatching { UniFfiCoreBridge }.getOrNull()
        cameraController = CameraXCaptureController(this, this, previewView, nativeBridge)
        controller = EkycSessionController(
            sessionId = sessionId,
            workflow = workflow,
            apiClient = EkycApiClient(apiBaseUrl, sessionId, sessionToken),
            playIntegrityProvider = GooglePlayIntegrityProvider(this, cloudProjectNumber = cloudProject),
            environmentProvider = { AndroidEnvironmentProbe.capture(this) },
        )

        if (ContextCompat.checkSelfPermission(this, Manifest.permission.CAMERA) == PackageManager.PERMISSION_GRANTED) {
            beginSession()
        } else {
            permissionLauncher.launch(Manifest.permission.CAMERA)
        }
    }

    override fun onDestroy() {
        super.onDestroy()
        if (::cameraController.isInitialized) {
            cameraController.stop()
        }
        ioExecutor.shutdown()
    }

    private fun beginSession() {
        captureButton.isEnabled = false
        promptText.text = strings.title
        statusText.text = strings.holdStill

        ioExecutor.execute {
            runCatching {
                controller.prepareCapture(camera = cameraController.currentCameraSignals())
            }.onSuccess { prep ->
                prepared = prep
                challengeMachine = ChallengeStateMachine(prep.challenge.steps)
                runOnUiThread {
                    if (workflow == Workflow.SELFIE_ONLY) {
                        startSelfieStage()
                    } else {
                        startDocumentStage()
                    }
                }
            }.onFailure { err ->
                runOnUiThread { finishWithError(err.message ?: "Failed to start session") }
            }
        }
    }

    private fun startDocumentStage() {
        capturingDocument = true
        overlayView.setMode(EkycOverlayView.Mode.DOCUMENT)
        promptText.text = strings.captureDocumentPrompt
        captureButton.text = strings.captureDocumentPrompt
        captureButton.isEnabled = true
        captureButton.setOnClickListener { handleCaptureClick() }

        cameraController.start(
            useFrontCamera = false,
            thresholds = QualityThresholds.DEFAULT_DOCUMENT,
            onQualityUpdate = { assessment ->
                runOnUiThread {
                    overlayView.setQualityReady(assessment.ok)
                    statusText.text = if (assessment.ok) {
                        strings.holdStill
                    } else {
                        strings.messageFor(assessment.issues.first())
                    }
                }
            },
            onError = { err -> runOnUiThread { finishWithError(err.message ?: "Camera error") } },
        )
    }

    private fun startSelfieStage() {
        capturingDocument = false
        val machine = challengeMachine ?: return
        overlayView.setMode(EkycOverlayView.Mode.SELFIE)
        promptText.text = machine.currentStep()?.let { strings.promptFor(it) } ?: strings.captureSelfiePrompt
        captureButton.text = strings.captureSelfiePrompt
        captureButton.isEnabled = true
        captureButton.setOnClickListener { handleCaptureClick() }

        cameraController.start(
            useFrontCamera = true,
            thresholds = QualityThresholds.DEFAULT_SELFIE,
            onQualityUpdate = { assessment ->
                runOnUiThread {
                    overlayView.setQualityReady(assessment.ok)
                    if (!assessment.ok) {
                        statusText.text = strings.messageFor(assessment.issues.first())
                    } else {
                        statusText.text = "${machine.currentIndex}/${machine.totalSteps}"
                    }
                }
            },
            onError = { err -> runOnUiThread { finishWithError(err.message ?: "Camera error") } },
        )
    }

    private fun handleCaptureClick() {
        captureButton.isEnabled = false
        cameraController.captureJpeg(
            onCaptured = { bytes ->
                if (capturingDocument) {
                    documentBytes = bytes
                    if (workflow == Workflow.KTP_ONLY) {
                        submitCollectedMedia()
                    } else {
                        startSelfieStage()
                    }
                } else {
                    val machine = challengeMachine ?: return@captureJpeg
                    machine.recordFrame(bytes)
                    if (machine.isComplete) {
                        submitCollectedMedia()
                    } else {
                        promptText.text = machine.currentStep()?.let { strings.promptFor(it) }
                            ?: strings.captureSelfiePrompt
                        statusText.text = "${machine.currentIndex}/${machine.totalSteps}"
                        captureButton.isEnabled = true
                    }
                }
            },
            onError = { err -> finishWithError(err.message ?: "Capture failed") },
        )
    }

    private fun submitCollectedMedia() {
        promptText.text = strings.submitting
        statusText.text = ""
        captureButton.isEnabled = false
        val frames = challengeMachine?.collectedFrames().orEmpty()
        val activePrepared = prepared ?: run {
            finishWithError("Session challenge is not ready")
            return
        }
        val activeSignals = activePrepared.signals.copy(camera = cameraController.currentCameraSignals())

        ioExecutor.execute {
            runCatching {
                controller.submitPrepared(
                    prepared = activePrepared.copy(signals = activeSignals),
                    documentBytes = documentBytes,
                    documentContentType = "image/jpeg",
                    selfieFrames = frames,
                )
            }.onSuccess { result ->
                runOnUiThread {
                    val out = Intent()
                        .putExtra(EkycVerificationContract.EXTRA_RESULT_SESSION_ID, result.sessionId)
                        .putExtra(EkycVerificationContract.EXTRA_RESULT_STATUS, result.status)
                    setResult(Activity.RESULT_OK, out)
                    finish()
                }
            }.onFailure { err ->
                runOnUiThread { finishWithError(err.message ?: "Submission failed") }
            }
        }
    }

    private fun finishWithError(message: String) {
        val out = Intent()
            .putExtra(EkycVerificationContract.EXTRA_RESULT_SESSION_ID, sessionId)
            .putExtra(EkycVerificationContract.EXTRA_RESULT_ERROR, message)
        setResult(EkycVerificationContract.RESULT_FAILED, out)
        finish()
    }
}
