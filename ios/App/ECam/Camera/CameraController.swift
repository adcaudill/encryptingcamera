import AVFoundation
import AgeEncrypt
import Foundation

/// Owns the capture session and turns shutter presses into encrypted files.
///
/// Plaintext handling (see design/ARCHITECTURE.md, "Plaintext hygiene rules"):
/// - JPEG bytes come from `AVCapturePhoto.fileDataRepresentation()` in memory.
/// - They are encrypted immediately in the delegate callback, and only the
///   ciphertext is written, via `CaptureStore`.
/// - No Live Photo, depth, embedded thumbnail, or preview image is requested,
///   so nothing else derived from the image is produced.
///
/// Thread safety: all session configuration and the in-flight delegate table
/// are confined to `sessionQueue`; that is the invariant behind
/// `@unchecked Sendable`.
final class CameraController: NSObject, @unchecked Sendable {
    enum Status: Sendable {
        case running
        case unavailable  // no camera (e.g. simulator) or configuration failed
    }

    enum CaptureError: LocalizedError {
        case notRunning
        case noImageData

        var errorDescription: String? {
            switch self {
            case .notRunning: "The camera isn't running."
            case .noImageData: "The camera returned no image data."
            }
        }
    }

    let session = AVCaptureSession()

    private let photoOutput = AVCapturePhotoOutput()
    private let sessionQueue = DispatchQueue(label: "ecam.camera.session")
    private var isConfigured = false
    private var configurationFailed = false
    private var rotationCoordinator: AVCaptureDevice.RotationCoordinator?
    private var rotationObservation: NSKeyValueObservation?
    private var rotationHandler: (@MainActor @Sendable (CGFloat) -> Void)?
    private var inFlight: [Int64: PhotoCaptureDelegate] = [:]

    /// Reports the horizon-level capture rotation angle on the main actor,
    /// immediately once known and then whenever the phone is turned. This is
    /// the angle applied to saved photos, so UI driven by it matches them.
    func setRotationHandler(_ handler: @escaping @MainActor @Sendable (CGFloat) -> Void) {
        sessionQueue.async { [self] in
            rotationHandler = handler
            observeRotation()
        }
    }

    /// Runs on `sessionQueue`.
    private func observeRotation() {
        guard let rotationCoordinator, let handler = rotationHandler else { return }
        rotationObservation = rotationCoordinator.observe(
            \.videoRotationAngleForHorizonLevelCapture, options: [.initial, .new]
        ) { coordinator, _ in
            let angle = coordinator.videoRotationAngleForHorizonLevelCapture
            Task { @MainActor in handler(angle) }
        }
    }

    func start(completion: @escaping @Sendable (Status) -> Void) {
        sessionQueue.async { [self] in
            if !isConfigured && !configurationFailed {
                configurationFailed = !configure()
                isConfigured = !configurationFailed
            }
            guard isConfigured else {
                completion(.unavailable)
                return
            }
            if !session.isRunning {
                session.startRunning()
            }
            completion(session.isRunning ? .running : .unavailable)
        }
    }

    func stop() {
        sessionQueue.async { [self] in
            if session.isRunning {
                session.stopRunning()
            }
        }
    }

    /// Captures one photo, encrypts it to `recipients`, and stores the ciphertext.
    /// - Parameters:
    ///   - willCapture: Called when the exposure happens (for shutter feedback).
    ///   - completion: Called once with the stored file's URL or an error.
    func capture(
        recipients: [AgeRecipient],
        store: CaptureStore,
        willCapture: @escaping @Sendable () -> Void,
        completion: @escaping @Sendable (Result<URL, Error>) -> Void
    ) {
        sessionQueue.async { [self] in
            guard session.isRunning else {
                completion(.failure(CaptureError.notRunning))
                return
            }

            let settings: AVCapturePhotoSettings
            if photoOutput.availablePhotoCodecTypes.contains(.jpeg) {
                settings = AVCapturePhotoSettings(format: [AVVideoCodecKey: AVVideoCodecType.jpeg])
            } else {
                settings = AVCapturePhotoSettings()
            }
            settings.photoQualityPrioritization = .balanced
            settings.flashMode = .off
            // Explicitly none of: livePhotoMovieFileURL, depth data, embedded
            // thumbnail, preview photo. Each would produce extra image-derived data.

            if let connection = photoOutput.connection(with: .video),
               let angle = rotationCoordinator?.videoRotationAngleForHorizonLevelCapture,
               connection.isVideoRotationAngleSupported(angle) {
                connection.videoRotationAngle = angle
            }

            let id = settings.uniqueID
            let delegate = PhotoCaptureDelegate(
                recipients: recipients,
                store: store,
                willCapture: willCapture,
                completion: completion,
                finished: { [weak self] in
                    guard let self else { return }
                    sessionQueue.async { self.inFlight[id] = nil }
                }
            )
            inFlight[id] = delegate
            photoOutput.capturePhoto(with: settings, delegate: delegate)
        }
    }

    /// Runs on `sessionQueue`. Returns false if no usable camera exists.
    private func configure() -> Bool {
        guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
              let input = try? AVCaptureDeviceInput(device: device)
        else { return false }

        session.beginConfiguration()
        defer { session.commitConfiguration() }

        session.sessionPreset = .photo
        guard session.canAddInput(input), session.canAddOutput(photoOutput) else { return false }
        session.addInput(input)
        session.addOutput(photoOutput)

        photoOutput.maxPhotoQualityPrioritization = .quality
        if photoOutput.isLivePhotoCaptureSupported {
            photoOutput.isLivePhotoCaptureEnabled = false
        }
        if photoOutput.isDepthDataDeliverySupported {
            photoOutput.isDepthDataDeliveryEnabled = false
        }

        rotationCoordinator = AVCaptureDevice.RotationCoordinator(device: device, previewLayer: nil)
        observeRotation()
        return true
    }
}

/// Per-capture delegate. Encrypts in the processing callback so the plaintext
/// `Data` lives only for the duration of that call.
private final class PhotoCaptureDelegate: NSObject, AVCapturePhotoCaptureDelegate, @unchecked Sendable {
    private let recipients: [AgeRecipient]
    private let store: CaptureStore
    private let willCapture: @Sendable () -> Void
    private let completion: @Sendable (Result<URL, Error>) -> Void
    private let finished: @Sendable () -> Void
    // Written in didFinishProcessingPhoto, read in didFinishCapture; AVFoundation
    // calls these sequentially for a given capture.
    private var result: Result<URL, Error>?

    init(
        recipients: [AgeRecipient],
        store: CaptureStore,
        willCapture: @escaping @Sendable () -> Void,
        completion: @escaping @Sendable (Result<URL, Error>) -> Void,
        finished: @escaping @Sendable () -> Void
    ) {
        self.recipients = recipients
        self.store = store
        self.willCapture = willCapture
        self.completion = completion
        self.finished = finished
    }

    func photoOutput(_ output: AVCapturePhotoOutput, willCapturePhotoFor resolvedSettings: AVCaptureResolvedPhotoSettings) {
        willCapture()
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        if let error {
            result = .failure(error)
            return
        }
        guard var jpeg = photo.fileDataRepresentation() else {
            result = .failure(CameraController.CaptureError.noImageData)
            return
        }
        // Best effort: zero our copy once done. Swift cannot guarantee no other
        // copies exist (see THREAT_MODEL.md, "RAM extraction").
        defer { jpeg.resetBytes(in: 0..<jpeg.count) }
        result = Result { try store.save(ciphertext: Age.encrypt(jpeg, to: recipients)) }
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishCaptureFor resolvedSettings: AVCaptureResolvedPhotoSettings, error: Error?) {
        completion(result ?? .failure(error ?? CameraController.CaptureError.noImageData))
        finished()
    }
}
