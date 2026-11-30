import AVFoundation
import AgeEncrypt
import Foundation

/// Owns the capture session and turns shutter presses into encrypted files.
///
/// Plaintext handling (see design/ARCHITECTURE.md, "Plaintext hygiene rules"):
/// - JPEG bytes come from `AVCapturePhoto.fileDataRepresentation()` in memory.
/// - They are encrypted immediately in the delegate callback, and only the
///   ciphertext is written, via `CaptureStore`.
/// - No Live Photo, depth, matte, per-lens (constituent) photo, embedded
///   thumbnail, or preview image is requested, so nothing else derived from
///   the image is produced. `applyPhotoOutputPolicy()` re-asserts this after
///   every device change, since virtual multi-lens devices support several of
///   these.
///
/// Cameras: the back camera is the best virtual device available (triple,
/// dual-wide, dual, or wide only), which switches lenses automatically as the
/// zoom factor changes, like the system Camera app. The front camera is the
/// front wide-angle camera. Every launch starts on the back camera at 1×.
///
/// Thread safety: all session configuration, device state, and the in-flight
/// delegate table are confined to `sessionQueue`; that is the invariant behind
/// `@unchecked Sendable`.
final class CameraController: NSObject, @unchecked Sendable {
    enum Position: Sendable, Equatable {
        case back, front

        var other: Position { self == .back ? .front : .back }
    }

    /// What the UI needs to know about the active camera.
    struct State: Sendable, Equatable {
        let position: Position
        let lenses: LensOptions
        let zoomFactor: CGFloat
        let canSwitchPosition: Bool
    }

    enum Status: Sendable {
        case running(State)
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
    private var input: AVCaptureDeviceInput?
    private var position: Position = .back
    private var lenses: LensOptions = .single
    /// Orients saved photos; follows the active device.
    private var captureRotationCoordinator: AVCaptureDevice.RotationCoordinator?
    /// Drives control rotation in the UI. Always tied to the back wide camera
    /// so the UI behaves the same whichever camera is active (capture angles
    /// for the front camera differ).
    private var uiRotationCoordinator: AVCaptureDevice.RotationCoordinator?
    private var rotationObservation: NSKeyValueObservation?
    private var rotationHandler: (@MainActor @Sendable (CGFloat) -> Void)?
    private var inFlight: [Int64: PhotoCaptureDelegate] = [:]

    /// Reports the back camera's horizon-level capture rotation angle on the
    /// main actor, immediately once known and then whenever the phone is
    /// turned. See `ControlRotation`.
    func setRotationHandler(_ handler: @escaping @MainActor @Sendable (CGFloat) -> Void) {
        sessionQueue.async { [self] in
            rotationHandler = handler
            observeRotation()
        }
    }

    /// Runs on `sessionQueue`.
    private func observeRotation() {
        guard let uiRotationCoordinator, let handler = rotationHandler else { return }
        rotationObservation = uiRotationCoordinator.observe(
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
            if session.isRunning, let state = currentState() {
                completion(.running(state))
            } else {
                completion(.unavailable)
            }
        }
    }

    func stop() {
        sessionQueue.async { [self] in
            if session.isRunning {
                session.stopRunning()
            }
        }
    }

    /// Switches between the back and front cameras. `completion` receives the
    /// new state, or nil if the switch wasn't possible (the previous camera
    /// stays active).
    func switchPosition(completion: @escaping @Sendable (State?) -> Void) {
        sessionQueue.async { [self] in
            guard isConfigured, let current = input,
                  let device = Self.device(for: position.other),
                  let newInput = try? AVCaptureDeviceInput(device: device)
            else {
                completion(nil)
                return
            }

            session.beginConfiguration()
            session.removeInput(current)
            if session.canAddInput(newInput) {
                session.addInput(newInput)
                input = newInput
                position = position.other
            } else {
                session.addInput(current)
            }
            applyPhotoOutputPolicy()
            session.commitConfiguration()

            if let device = input?.device, device !== current.device {
                activate(device)
                completion(currentState())
            } else {
                completion(nil)
            }
        }
    }

    /// Sets the zoom factor on the active device, clamped to its usable range.
    /// `animated` ramps smoothly (for lens buttons); otherwise it jumps (for
    /// pinch gestures, which call this continuously).
    func setZoom(_ factor: CGFloat, animated: Bool) {
        sessionQueue.async { [self] in
            guard let device = input?.device else { return }
            let target = lenses.clamp(factor)
            do {
                try device.lockForConfiguration()
                defer { device.unlockForConfiguration() }
                if animated {
                    device.ramp(toVideoZoomFactor: target, withRate: 8)
                } else {
                    device.cancelVideoZoomRamp()
                    device.videoZoomFactor = target
                }
            } catch {
                // Zoom is best effort; the camera keeps working at its current zoom.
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
            // Explicitly none of: livePhotoMovieFileURL, depth data, mattes,
            // constituent photos, embedded thumbnail, preview photo. Each would
            // produce extra image-derived data.

            if let connection = photoOutput.connection(with: .video) {
                if let angle = captureRotationCoordinator?.videoRotationAngleForHorizonLevelCapture,
                   connection.isVideoRotationAngleSupported(angle) {
                    connection.videoRotationAngle = angle
                }
                // Save front-camera photos unmirrored (as the scene really is),
                // matching the system default. The preview stays mirrored.
                if connection.isVideoMirroringSupported {
                    connection.automaticallyAdjustsVideoMirroring = false
                    connection.isVideoMirrored = false
                }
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

    // MARK: Configuration (all on sessionQueue)

    /// Returns false if no usable camera exists.
    private func configure() -> Bool {
        guard let device = Self.device(for: .back),
              let newInput = try? AVCaptureDeviceInput(device: device)
        else { return false }

        session.beginConfiguration()
        session.sessionPreset = .photo
        guard session.canAddInput(newInput), session.canAddOutput(photoOutput) else {
            session.commitConfiguration()
            return false
        }
        session.addInput(newInput)
        session.addOutput(photoOutput)
        applyPhotoOutputPolicy()
        session.commitConfiguration()

        input = newInput
        position = .back
        activate(device)

        if let backWide = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back) {
            uiRotationCoordinator = AVCaptureDevice.RotationCoordinator(device: backWide, previewLayer: nil)
            observeRotation()
        }
        return true
    }

    /// Sets up per-device state after `device` becomes the session's input.
    private func activate(_ device: AVCaptureDevice) {
        lenses = Self.lensOptions(for: device)
        captureRotationCoordinator = AVCaptureDevice.RotationCoordinator(device: device, previewLayer: nil)
        if (try? device.lockForConfiguration()) != nil {
            device.videoZoomFactor = lenses.clamp(lenses.defaultFactor)
            device.unlockForConfiguration()
        }
    }

    /// Disables every photo output feature that would produce image data
    /// beyond the single JPEG. Support varies by device, so this runs inside
    /// each configuration change, after the input is set.
    private func applyPhotoOutputPolicy() {
        photoOutput.maxPhotoQualityPrioritization = .quality
        if photoOutput.isLivePhotoCaptureSupported {
            photoOutput.isLivePhotoCaptureEnabled = false
        }
        if photoOutput.isDepthDataDeliverySupported {
            photoOutput.isDepthDataDeliveryEnabled = false
        }
        if photoOutput.isPortraitEffectsMatteDeliverySupported {
            photoOutput.isPortraitEffectsMatteDeliveryEnabled = false
        }
        photoOutput.enabledSemanticSegmentationMatteTypes = []
        if photoOutput.isVirtualDeviceConstituentPhotoDeliverySupported {
            photoOutput.isVirtualDeviceConstituentPhotoDeliveryEnabled = false
        }
    }

    private func currentState() -> State? {
        guard let device = input?.device else { return nil }
        return State(
            position: position,
            lenses: lenses,
            zoomFactor: device.videoZoomFactor,
            canSwitchPosition: Self.device(for: position.other) != nil
        )
    }

    /// The best camera for a position. Back: a virtual multi-lens device if
    /// available, so lens switching follows zoom. Front: the wide-angle camera
    /// (not TrueDepth, to keep depth features out of the pipeline entirely).
    static func device(for position: Position) -> AVCaptureDevice? {
        switch position {
        case .back:
            let preference: [AVCaptureDevice.DeviceType] = [
                .builtInTripleCamera, .builtInDualWideCamera, .builtInDualCamera, .builtInWideAngleCamera,
            ]
            for type in preference {
                if let device = AVCaptureDevice.default(type, for: .video, position: .back) {
                    return device
                }
            }
            return nil
        case .front:
            return AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front)
        }
    }

    static func lensOptions(for device: AVCaptureDevice) -> LensOptions {
        let constituents = device.constituentDevices
        guard device.isVirtualDevice, !constituents.isEmpty else {
            return LensOptions(ultraWideFirst: false, switchOverFactors: [], deviceMaxFactor: device.maxAvailableVideoZoomFactor)
        }
        return LensOptions(
            ultraWideFirst: constituents.first?.deviceType == .builtInUltraWideCamera,
            switchOverFactors: device.virtualDeviceSwitchOverVideoZoomFactors.map { CGFloat($0.doubleValue) },
            deviceMaxFactor: device.maxAvailableVideoZoomFactor
        )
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
