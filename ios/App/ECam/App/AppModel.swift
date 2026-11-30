import AVFoundation
import AgeEncrypt
import Observation
import UIKit

@MainActor
@Observable
final class AppModel {
    enum Sheet: String, Identifiable {
        case keys, captures, addKey
        var id: String { rawValue }
    }

    enum CameraStatus {
        case stopped, starting, running, unauthorized, unavailable
    }

    private(set) var recipients: [AgeRecipient] = []
    private(set) var captureCount = 0
    private(set) var cameraStatus: CameraStatus = .stopped
    /// Incremented when the exposure happens; drives the shutter flash.
    private(set) var shutterTick = 0
    /// Accumulated clockwise rotation (degrees) that keeps control icons
    /// upright as the phone turns. See `ControlRotation`.
    private(set) var controlRotation: Double = 0
    /// The active camera (position, lenses, zoom), once running.
    private(set) var cameraState: CameraController.State?
    /// Whether a front/back switch is in progress (disables the switch button).
    private(set) var isSwitchingCamera = false
    var activeSheet: Sheet?
    var alertMessage: String?

    let camera = CameraController()
    let captureStore: CaptureStore
    private let recipientStore: RecipientStore

    init(recipientStore: RecipientStore = RecipientStore(), captureStore: CaptureStore) {
        self.recipientStore = recipientStore
        self.captureStore = captureStore
        do {
            recipients = try recipientStore.load()
        } catch {
            alertMessage = "Your saved public keys could not be read. Please scan your key again."
        }
        refreshCaptures()
        camera.setRotationHandler { [weak self] captureAngle in
            guard let self else { return }
            controlRotation = ControlRotation.next(
                from: controlRotation, toward: ControlRotation.target(forCaptureAngle: captureAngle)
            )
        }
        #if DEBUG && targetEnvironment(simulator)
        applySimulatorLaunchArguments()
        #endif
    }

    // MARK: Recipients

    /// Adds a recipient the user has confirmed by fingerprint.
    func addRecipient(_ recipient: AgeRecipient) {
        guard !recipients.contains(recipient) else { return }
        persist(recipients + [recipient])
    }

    func removeRecipient(_ recipient: AgeRecipient) {
        persist(recipients.filter { $0 != recipient })
    }

    private func persist(_ updated: [AgeRecipient]) {
        do {
            try recipientStore.save(updated)
            recipients = updated
        } catch {
            alertMessage = "The key change could not be saved."
        }
    }

    // MARK: Captures

    func refreshCaptures() {
        captureCount = (try? captureStore.captures().count) ?? 0
    }

    func captureURLs() -> [URL] {
        (try? captureStore.captures()) ?? []
    }

    func deleteCaptures(_ urls: [URL]) {
        do {
            try captureStore.delete(urls)
        } catch {
            alertMessage = "Some captures could not be deleted."
        }
        refreshCaptures()
    }

    // MARK: Camera

    /// Starts or stops the camera. It runs only while the app is active, a key
    /// is configured, and no sheet is covering the viewfinder.
    func setCameraActive(_ active: Bool) {
        guard active else {
            camera.stop()
            cameraStatus = .stopped
            return
        }
        guard cameraStatus != .starting && cameraStatus != .running else { return }
        cameraStatus = .starting
        Task {
            guard await Self.cameraAuthorized() else {
                cameraStatus = .unauthorized
                return
            }
            camera.start { status in
                Task { @MainActor in
                    // Ignore a late result if the camera was stopped meanwhile.
                    guard self.cameraStatus == .starting else { return }
                    switch status {
                    case .running(let state):
                        self.cameraState = state
                        self.cameraStatus = .running
                    case .unavailable:
                        self.cameraStatus = .unavailable
                    }
                }
            }
        }
    }

    /// Switches between the back and front cameras.
    func switchCamera() {
        guard cameraStatus == .running, !isSwitchingCamera else { return }
        isSwitchingCamera = true
        camera.switchPosition { state in
            Task { @MainActor in
                if let state { self.cameraState = state }
                self.isSwitchingCamera = false
            }
        }
    }

    /// Moves to a lens button's zoom, ramping smoothly.
    func selectZoom(_ option: ZoomOption) {
        setZoom(option.factor, animated: true)
    }

    /// Sets the zoom directly (pinch gestures). The factor is clamped to the
    /// active camera's range.
    func setZoom(_ factor: CGFloat, animated: Bool = false) {
        guard let state = cameraState else { return }
        let clamped = state.lenses.clamp(factor)
        cameraState = CameraController.State(
            position: state.position, lenses: state.lenses,
            zoomFactor: clamped, canSwitchPosition: state.canSwitchPosition
        )
        camera.setZoom(clamped, animated: animated)
    }

    func capture() {
        guard !recipients.isEmpty else { return }
        camera.capture(
            recipients: recipients,
            store: captureStore,
            willCapture: {
                Task { @MainActor in self.shutterTick += 1 }
            },
            completion: { result in
                Task { @MainActor in
                    if case .failure(let error) = result {
                        self.alertMessage = "The photo was not saved: \(error.localizedDescription)"
                    }
                    self.refreshCaptures()
                }
            }
        )
    }

    private static func cameraAuthorized() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: true
        case .notDetermined: await AVCaptureDevice.requestAccess(for: .video)
        default: false
        }
    }

    #if DEBUG && targetEnvironment(simulator)
    /// The simulator has no camera. This renders a test image in memory and
    /// runs it through the same encrypt-and-store path as a real capture, so
    /// storage and export can be exercised.
    func simulateCapture() {
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 1200, height: 1600))
        let image = renderer.image { ctx in
            UIColor.systemTeal.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 1200, height: 1600))
            let text = "Simulated capture\n\(Date().formatted())" as NSString
            text.draw(at: CGPoint(x: 80, y: 700), withAttributes: [.font: UIFont.boldSystemFont(ofSize: 72)])
        }
        guard var jpeg = image.jpegData(compressionQuality: 0.9) else { return }
        defer { jpeg.resetBytes(in: 0..<jpeg.count) }
        do {
            try captureStore.save(ciphertext: Age.encrypt(jpeg, to: recipients))
            shutterTick += 1
        } catch {
            alertMessage = "Simulated capture failed: \(error.localizedDescription)"
        }
        refreshCaptures()
    }
    #endif
}
