#if os(iOS)
import AVFoundation
import EkycCore
import UIKit

/// UIKit capture controller executing the eKYC flow with AVFoundation, local quality checks,
/// simulator/jailbreak/hook signals, and Apple App Attest attestation.
public final class EkycVerificationViewController: UIViewController {
    private let config: EkycConfig
    private let onComplete: (EkycVerificationOutcome) -> Void
    private let strings: EkycUiStrings
    private let overlayView = EkycOverlayView()
    private let promptLabel = UILabel()
    private let statusLabel = UILabel()
    private let captureButton = UIButton(type: .system)
    private let cancelButton = UIButton(type: .system)
    private let captureController = AVFoundationCaptureController()

    private var sessionController: EkycSessionController?
    private var prepared: PreparedCapture?
    private var documentBytes: Data?
    private var challengeMachine: ChallengeStateMachine?
    private var capturingDocument = true

    public init(config: EkycConfig, onComplete: @escaping (EkycVerificationOutcome) -> Void) {
        self.config = config
        self.onComplete = onComplete
        self.strings = EkycMessages.forLocale(config.locale)
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    public override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        layoutUI()
        setupSession()
    }

    public override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        captureController.previewLayer.frame = view.bounds
    }

    public override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        captureController.stop()
    }

    private func layoutUI() {
        view.layer.addSublayer(captureController.previewLayer)
        overlayView.translatesAutoresizingMaskIntoConstraints = false
        promptLabel.translatesAutoresizingMaskIntoConstraints = false
        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        captureButton.translatesAutoresizingMaskIntoConstraints = false
        cancelButton.translatesAutoresizingMaskIntoConstraints = false

        promptLabel.textColor = .white
        promptLabel.font = .boldSystemFont(ofSize: 18)
        promptLabel.numberOfLines = 0
        promptLabel.text = strings.title

        statusLabel.textColor = .lightGray
        statusLabel.font = .systemFont(ofSize: 14)
        statusLabel.numberOfLines = 0
        statusLabel.text = strings.holdStill

        captureButton.setTitle(strings.startVerification, for: .normal)
        captureButton.backgroundColor = .systemBlue
        captureButton.setTitleColor(.white, for: .normal)
        captureButton.layer.cornerRadius = 10
        captureButton.isEnabled = false
        captureButton.addTarget(self, action: #selector(handleCaptureTap), for: .touchUpInside)

        cancelButton.setTitle(strings.cancel, for: .normal)
        cancelButton.setTitleColor(.white, for: .normal)
        cancelButton.addTarget(self, action: #selector(handleCancelTap), for: .touchUpInside)

        view.addSubview(overlayView)
        view.addSubview(promptLabel)
        view.addSubview(statusLabel)
        view.addSubview(cancelButton)
        view.addSubview(captureButton)

        NSLayoutConstraint.activate([
            overlayView.topAnchor.constraint(equalTo: view.topAnchor),
            overlayView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            overlayView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            overlayView.trailingAnchor.constraint(equalTo: view.trailingAnchor),

            promptLabel.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 20),
            promptLabel.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 20),
            promptLabel.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -20),

            statusLabel.topAnchor.constraint(equalTo: promptLabel.bottomAnchor, constant: 8),
            statusLabel.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 20),
            statusLabel.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -20),

            cancelButton.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -20),
            cancelButton.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 20),
            cancelButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 80),
            cancelButton.heightAnchor.constraint(equalToConstant: 48),

            captureButton.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -20),
            captureButton.leadingAnchor.constraint(equalTo: cancelButton.trailingAnchor, constant: 12),
            captureButton.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -20),
            captureButton.heightAnchor.constraint(equalToConstant: 48),
        ])
    }

    private func setupSession() {
        AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
            DispatchQueue.main.async {
                guard let self else { return }
                guard granted else {
                    self.onComplete(.failed("Camera permission is required for identity verification"))
                    return
                }
                self.beginChallenge()
            }
        }
    }

    private func beginChallenge() {
        guard let api = try? EkycApiClient(
            apiBaseUrl: config.apiBaseUrl,
            sessionId: config.sessionId,
            sessionToken: config.sessionToken
        ) else {
            onComplete(.failed("Missing session configuration"))
            return
        }

        let attestProvider = AppleAppAttestProvider(
            teamId: config.appAttestTeamId,
            environment: config.appAttestEnvironment
        )
        let ctrl = EkycSessionController(
            sessionId: config.sessionId,
            workflow: config.workflow,
            apiClient: api,
            appAttestProvider: attestProvider,
            environmentProvider: { IOSEnvironmentProbe.capture() }
        )
        sessionController = ctrl

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }
            do {
                let prep = try ctrl.prepareCapture(camera: self.captureController.currentCameraSignals())
                DispatchQueue.main.async {
                    self.prepared = prep
                    self.challengeMachine = ChallengeStateMachine(steps: prep.challenge.steps)
                    if self.config.workflow == .selfieOnly {
                        self.startSelfieStage()
                    } else {
                        self.startDocumentStage()
                    }
                }
            } catch {
                DispatchQueue.main.async {
                    self.onComplete(.failed(error.localizedDescription))
                }
            }
        }
    }

    private func startDocumentStage() {
        capturingDocument = true
        overlayView.setMode(.document)
        promptLabel.text = strings.captureDocumentPrompt
        captureButton.setTitle(strings.captureDocumentPrompt, for: .normal)
        captureButton.isEnabled = true

        captureController.start(
            useFrontCamera: false,
            thresholds: .defaultDocument,
            onQuality: { [weak self] assessment in
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.overlayView.setQualityReady(assessment.ok)
                    self.statusLabel.text = assessment.ok
                        ? self.strings.holdStill
                        : self.strings.message(for: assessment.issues[0])
                }
            },
            onError: { [weak self] err in
                DispatchQueue.main.async { self?.onComplete(.failed(err.localizedDescription)) }
            }
        )
    }

    private func startSelfieStage() {
        capturingDocument = false
        guard let machine = challengeMachine else { return }
        overlayView.setMode(.selfie)
        promptLabel.text = machine.currentStep().map { strings.prompt(for: $0) } ?? strings.captureSelfiePrompt
        captureButton.setTitle(strings.captureSelfiePrompt, for: .normal)
        captureButton.isEnabled = true

        captureController.start(
            useFrontCamera: true,
            thresholds: .defaultSelfie,
            onQuality: { [weak self] assessment in
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.overlayView.setQualityReady(assessment.ok)
                    if !assessment.ok {
                        self.statusLabel.text = self.strings.message(for: assessment.issues[0])
                    } else {
                        self.statusLabel.text = "\(machine.currentIndex)/\(machine.totalSteps)"
                    }
                }
            },
            onError: { [weak self] err in
                DispatchQueue.main.async { self?.onComplete(.failed(err.localizedDescription)) }
            }
        )
    }

    @objc private func handleCaptureTap() {
        captureButton.isEnabled = false
        captureController.captureJpeg { [weak self] result in
            DispatchQueue.main.async {
                guard let self else { return }
                switch result {
                case .failure(let err):
                    self.onComplete(.failed(err.localizedDescription))
                case .success(let bytes):
                    if self.capturingDocument {
                        self.documentBytes = bytes
                        if self.config.workflow == .ktpOnly {
                            self.submitCollectedMedia()
                        } else {
                            self.startSelfieStage()
                        }
                    } else if let machine = self.challengeMachine {
                        machine.recordFrame(bytes)
                        if machine.isComplete {
                            self.submitCollectedMedia()
                        } else {
                            self.promptLabel.text = machine.currentStep().map { self.strings.prompt(for: $0) } ?? self.strings.captureSelfiePrompt
                            self.statusLabel.text = "\(machine.currentIndex)/\(machine.totalSteps)"
                            self.captureButton.isEnabled = true
                        }
                    }
                }
            }
        }
    }

    private func submitCollectedMedia() {
        guard let ctrl = sessionController, let activePrepared = prepared else {
            onComplete(.failed("Session challenge is not ready"))
            return
        }
        promptLabel.text = strings.submitting
        statusLabel.text = ""
        captureButton.isEnabled = false

        let activeSignals = CaptureSignals(
            channel: activePrepared.signals.channel,
            sdkVersion: activePrepared.signals.sdkVersion,
            device: activePrepared.signals.device,
            camera: captureController.currentCameraSignals(),
            attestation: activePrepared.signals.attestation,
            envFlags: activePrepared.signals.envFlags
        )
        let updatedPrepared = PreparedCapture(
            challenge: activePrepared.challenge,
            clientDataHash: activePrepared.clientDataHash,
            signals: activeSignals
        )
        let frames = challengeMachine?.collectedFrames() ?? []
        let doc = documentBytes

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }
            do {
                let res = try ctrl.submitPrepared(
                    prepared: updatedPrepared,
                    documentBytes: doc,
                    documentContentType: "image/jpeg",
                    selfieFrames: frames
                )
                DispatchQueue.main.async {
                    self.onComplete(.submitted(sessionId: res.sessionId, status: res.status))
                }
            } catch {
                DispatchQueue.main.async {
                    self.onComplete(.failed(error.localizedDescription))
                }
            }
        }
    }

    @objc private func handleCancelTap() {
        onComplete(.cancelled(sessionId: config.sessionId))
    }
}
#endif
