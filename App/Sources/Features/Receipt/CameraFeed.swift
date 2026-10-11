import AVFoundation
import Foundation

// AVCaptureSession blocks while it starts and is not Sendable; every touch of it and of `onPhoto` stays on `queue`.
final class CameraFeed: NSObject, AVCapturePhotoCaptureDelegate, @unchecked Sendable {
    enum State: Sendable, Equatable {
        case ready(hasFlash: Bool)
        case denied
        case unavailable
    }

    let session = AVCaptureSession()
    private let output = AVCapturePhotoOutput()
    private let queue = DispatchQueue(label: "dev.innei.musubicho.camera")
    private var onPhoto: (@MainActor (Data?, Date?) -> Void)?

    func start() async -> State {
        guard AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back) != nil else { return .unavailable }
        guard await AVCaptureDevice.requestAccess(for: .video) else { return .denied }
        return await withCheckedContinuation { continuation in
            queue.async { [self] in
                if session.inputs.isEmpty {
                    guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
                          let input = try? AVCaptureDeviceInput(device: device),
                          session.canAddInput(input), session.canAddOutput(output) else {
                        return continuation.resume(returning: .unavailable)
                    }
                    session.beginConfiguration()
                    session.sessionPreset = .photo
                    session.addInput(input)
                    session.addOutput(output)
                    if let connection = output.connection(with: .video), connection.isVideoRotationAngleSupported(90) {
                        connection.videoRotationAngle = 90
                    }
                    session.commitConfiguration()
                }
                session.startRunning()
                continuation.resume(returning: .ready(hasFlash: output.supportedFlashModes.contains(.on)))
            }
        }
    }

    func stop() {
        queue.async { [self] in
            if session.isRunning { session.stopRunning() }
        }
    }

    func capture(flash: Bool, completion: @escaping @MainActor (Data?, Date?) -> Void) {
        queue.async { [self] in
            guard session.isRunning, onPhoto == nil else {
                return DispatchQueue.main.async { completion(nil, nil) }
            }
            onPhoto = completion
            let settings = AVCapturePhotoSettings()
            if flash, output.supportedFlashModes.contains(.on) { settings.flashMode = .on }
            output.capturePhoto(with: settings, delegate: self)
        }
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        let data = error == nil ? photo.fileDataRepresentation() : nil
        let capturedAt = ReceiptPhotoMetadata.captureDate(photo.metadata)
        queue.async { [self] in
            let completion = onPhoto
            onPhoto = nil
            DispatchQueue.main.async { completion?(data, capturedAt) }
        }
    }
}
