import AVFoundation
import AgeEncrypt
import Observation
import UIKit

@MainActor
@Observable
final class AppModel {
    enum Sheet: String, Identifiable {
        case keys, captures, addKey, settings
        var id: String { rawValue }
    }

    enum CameraStatus {
        case stopped, starting, running, unauthorized, unavailable
    }

    private(set) var recipients: [AgeRecipient] = []
    /// When the keys last changed, until the user dismisses the notice. Not
    /// set by the very first key setup. See `KeyChangeNoticeStore`.
    private(set) var keyChangeDate: Date?
    /// Option: show the key count and the key-change notice (on by default).
    /// Changes are recorded either way, so turning it back on shows any
    /// change made while it was off.
    private(set) var showKeyChanges: Bool
    /// Option: give captures a fixed file date (off by default).
    private(set) var hideCaptureTimes: Bool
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
    #if DEBUG && targetEnvironment(simulator)
    /// Photos to take once the camera runs (-debugCameraCaptures). See SimulatorDebug.
    var pendingCameraCaptures = 0
    #endif

    let camera = CameraController()
    let captureStore: CaptureStore
    private let recipientStore: RecipientStore
    private let authenticator: any OwnerAuthenticating
    private let noticeStore: KeyChangeNoticeStore
    private let settings: SettingsStore
    private let now: () -> Date

    init(
        recipientStore: RecipientStore = RecipientStore(),
        captureStore: CaptureStore,
        authenticator: any OwnerAuthenticating = DeviceOwnerAuthentication(),
        noticeStore: KeyChangeNoticeStore = KeyChangeNoticeStore(),
        settings: SettingsStore = SettingsStore(),
        now: @escaping () -> Date = Date.init
    ) {
        self.recipientStore = recipientStore
        self.captureStore = captureStore
        self.authenticator = authenticator
        self.noticeStore = noticeStore
        self.settings = settings
        self.now = now
        showKeyChanges = settings.showKeyChanges
        hideCaptureTimes = settings.hideCaptureTimes
        captureStore.hidesCaptureTimes = hideCaptureTimes
        do {
            recipients = try recipientStore.load()
        } catch {
            alertMessage = "Your saved public keys could not be read. Please scan your key again."
        }
        keyChangeDate = noticeStore.load()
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

    enum KeyChangeResult: Equatable {
        case changed
        /// The owner didn't authenticate; nothing was changed.
        case notAuthenticated
        /// Saving failed; nothing was changed.
        case saveFailed
    }

    /// Adds a recipient the user has confirmed by fingerprint, once the device
    /// owner authenticates (see `OwnerAuthenticating`).
    func addRecipient(_ recipient: AgeRecipient) async -> KeyChangeResult {
        guard !recipients.contains(recipient) else { return .changed }
        guard await authenticator.authenticate(
            reason: "Confirm it's you to add a key. New photos will be encrypted to it."
        ) else { return .notAuthenticated }
        // Re-read after the suspension: the list may have changed meanwhile.
        guard !recipients.contains(recipient) else { return .changed }
        return persist(recipients + [recipient])
    }

    /// Removes a recipient once the device owner authenticates.
    func removeRecipient(_ recipient: AgeRecipient) async -> KeyChangeResult {
        guard await authenticator.authenticate(reason: "Confirm it's you to remove this key.") else {
            return .notAuthenticated
        }
        return persist(recipients.filter { $0 != recipient })
    }

    /// Hides the key-change notice until the keys change again.
    func dismissKeyChangeNotice() {
        keyChangeDate = nil
        noticeStore.save(nil)
    }

    private func persist(_ updated: [AgeRecipient]) -> KeyChangeResult {
        do {
            try recipientStore.save(updated)
        } catch {
            return .saveFailed
        }
        // Every change after the first key setup raises the notice. Setting up
        // the first key changes nothing the user could have missed, but adding
        // one after all keys were removed still updates a pending notice.
        if !recipients.isEmpty || keyChangeDate != nil {
            keyChangeDate = now()
            noticeStore.save(keyChangeDate)
        }
        recipients = updated
        return .changed
    }

    // MARK: Options

    /// Turns the key count and key-change notice on or off. Turning them off
    /// hides evidence of a key change, so it requires the device owner, like
    /// a key change itself. Returns whether the option now has `on`'s value.
    @discardableResult
    func setShowKeyChanges(_ on: Bool) async -> Bool {
        guard on != showKeyChanges else { return true }
        if !on {
            guard await authenticator.authenticate(
                reason: "Confirm it's you to stop showing key changes on the camera screen."
            ) else { return false }
        }
        showKeyChanges = on
        settings.showKeyChanges = on
        return true
    }

    /// Turns hidden capture times on or off. Turning them on also gives
    /// existing captures the fixed file date; their real dates can't be
    /// restored by turning it off again.
    func setHideCaptureTimes(_ on: Bool) {
        hideCaptureTimes = on
        settings.hideCaptureTimes = on
        captureStore.hidesCaptureTimes = on
        if on {
            do {
                try captureStore.hideCaptureTimes(of: captureStore.captures())
            } catch {
                alertMessage = "Some photos' file dates could not be changed."
            }
        }
    }

    #if DEBUG && targetEnvironment(simulator)
    /// Simulator end-to-end tests only: configures a key with no prompt.
    func addRecipientForSimulatorTesting(_ recipient: AgeRecipient) {
        guard !recipients.contains(recipient) else { return }
        _ = persist(recipients + [recipient])
    }
    #endif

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
                        #if DEBUG && targetEnvironment(simulator)
                        self.takePendingCameraCaptures()
                        #endif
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
    /// The canary color filling simulated captures (sRGB 0x5AC32E). The
    /// end-to-end leak scan (Scripts/leak_scan.py) searches the container for
    /// raw pixels of this color, so an uncompressed buffer of a capture is
    /// found even though it has no file signature. Keep the two in sync.
    static let simulatedCaptureCanary = (red: 0x5A, green: 0xC3, blue: 0x2E)

    /// The simulator has no camera. This renders a test image in memory and
    /// runs it through the same encrypt-and-store path as a real capture, so
    /// storage and export can be exercised.
    func simulateCapture() {
        // 8-bit sRGB at scale 1, so the render buffer holds the canary's
        // exact byte values.
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.preferredRange = .standard
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 1200, height: 1600), format: format)
        let image = renderer.image { ctx in
            let c = Self.simulatedCaptureCanary
            UIColor(red: CGFloat(c.red) / 255, green: CGFloat(c.green) / 255, blue: CGFloat(c.blue) / 255, alpha: 1)
                .setFill()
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
