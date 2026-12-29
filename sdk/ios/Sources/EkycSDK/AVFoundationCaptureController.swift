#if os(iOS)
import AVFoundation
import EkycCore
import Foundation
import UIKit

/// Manages `AVCaptureSession` preview, real-time BGRA->RGB local quality analysis,
/// front/back lens switching, and JPEG still capture.
public final class AVFoundationCaptureController: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, AVCapturePhotoCaptureDelegate {
    private let session = AVCaptureSession()
    private let sessionQueue = DispatchQueue(label: "id.ekyc.sdk.capture")
    private let photoOutput = AVCapturePhotoOutput()
    private let videoOutput = AVCaptureVideoDataOutput()
    private var currentPosition: AVCaptureDevice.Position = .back
    private var activeThresholds: QualityThresholds = .defaultDocument
    private var nativeBridge: NativeCoreBridge?
    private var onQualityUpdate: ((QualityAssessment) -> Unit)?
    private var pendingPhotoCallback: ((Result<Data, Error>) -> Void)?
    private var lastQualityCheckMs: Int64 = 0
    public private(set) var previewLayer: AVCaptureVideoPreviewLayer

    public init(nativeBridge: NativeCoreBridge? = nil) {
        self.nativeBridge = nativeBridge
        self.previewLayer = AVCaptureVideoPreviewLayer(session: session)
        self.previewLayer.videoGravity = .resizeAspectFill
        super.init()
    }

    public func start(
        useFrontCamera: Bool,
        thresholds: QualityThresholds,
        onQuality: @escaping (QualityAssessment) -> Void,
        onError: @escaping (Error) -> Void
    ) {
        currentPosition = useFrontCamera ? .front : .back
        activeThresholds = thresholds
        onQualityUpdate = { assessment in
            onQuality(assessment)
            return ()
        }

        sessionQueue.async { [weak self] in
            guard let self else { return }
            do {
                try self.configureSession()
                if !self.session.isRunning {
                    self.session.startRunning()
                }
            } catch {
                onError(error)
            }
        }
    }

    public func currentCameraSignals() -> CameraSignals {
        CameraSignals(
            label: currentPosition == .front ? "Front Camera" : "Back Camera",
            facing: currentPosition == .front ? "user" : "environment"
        )
    }

    public func captureJpeg(completion: @escaping (Result<Data, Error>) -> Void) {
        sessionQueue.async { [weak self] in
            guard let self else { return }
            self.pendingPhotoCallback = completion
            let settings = AVCapturePhotoSettings(format: [AVVideoCodecKey: AVVideoCodecType.jpeg])
            self.photoOutput.capturePhoto(with: settings, delegate: self)
        }
    }

    public func stop() {
        sessionQueue.async { [weak self] in
            guard let self else { return }
            if self.session.isRunning {
                self.session.stopRunning()
            }
        }
    }

    private func configureSession() throws {
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        session.inputs.forEach { session.removeInput($0) }
        session.sessionPreset = .photo

        guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: currentPosition) else {
            throw EkycClientError.transport("Camera unavailable")
        }
        let input = try AVCaptureDeviceInput(device: device)
        if session.canAddInput(input) {
            session.addInput(input)
        }
        if !session.outputs.contains(photoOutput), session.canAddOutput(photoOutput) {
            session.addOutput(photoOutput)
        }
        videoOutput.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
        videoOutput.alwaysDiscardsLateVideoFrames = true
        videoOutput.setSampleBufferDelegate(self, queue: sessionQueue)
        if !session.outputs.contains(videoOutput), session.canAddOutput(videoOutput) {
            session.addOutput(videoOutput)
        }
    }

    public func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        let cb = pendingPhotoCallback
        pendingPhotoCallback = nil
        if let error {
            cb?(.failure(error))
            return
        }
        guard let data = photo.fileDataRepresentation() else {
            cb?(.failure(EkycClientError.transport("Empty JPEG photo data")))
            return
        }
        cb?(.success(data))
    }

    public func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        let now = Int64(Date().timeIntervalSince1970 * 1000.0)
        guard now - lastQualityCheckMs >= 250 else { return }
        lastQualityCheckMs = now

        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        CVPixelBufferLockBaseAddress(pixelBuffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, .readOnly) }

        let srcW = CVPixelBufferGetWidth(pixelBuffer)
        let srcH = CVPixelBufferGetHeight(pixelBuffer)
        let step = max(1, max(srcW, srcH) / 240)
        let outW = srcW / step
        let outH = srcH / step
        guard outW >= 3, outH >= 3, let base = CVPixelBufferGetBaseAddress(pixelBuffer) else { return }

        let bytesPerRow = CVPixelBufferGetBytesPerRow(pixelBuffer)
        let ptr = base.assumingMemoryBound(to: UInt8.self)
        var rgb = [UInt8]()
        rgb.reserveCapacity(outW * outH * 3)
        for row in 0..<outH {
            let y = row * step
            for col in 0..<outW {
                let x = col * step
                let offset = y * bytesPerRow + x * 4
                let b = ptr[offset]
                let g = ptr[offset + 1]
                let r = ptr[offset + 2]
                rgb.append(r)
                rgb.append(g)
                rgb.append(b)
            }
        }

        if let assessment = try? QualityEvaluator.evaluateFrame(
            pixels: Data(rgb),
            width: outW,
            height: outH,
            thresholds: activeThresholds,
            channels: 3,
            nativeBridge: nativeBridge,
            sourceWidth: srcW,
            sourceHeight: srcH
        ) {
            onQualityUpdate?(assessment)
        }
    }
}

private typealias Unit = Void
#endif
