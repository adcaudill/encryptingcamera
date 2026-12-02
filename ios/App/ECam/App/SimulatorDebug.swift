#if DEBUG && targetEnvironment(simulator)
import AgeEncrypt
import Foundation

/// Simulator-only hooks for end-to-end testing without a camera. Compiled out
/// of device and release builds.
///
///   -debugRecipient age1...       configure this key (skips QR scan + confirmation)
///   -debugSimulateCaptures N      run N simulated captures at launch
///   -debugCameraCaptures N        take N photos through the real capture path
///                                 (CameraController) once the camera is running.
///                                 Needs a simulated camera, e.g. static-sim-cam
///   -debugPresentSheet NAME       open a sheet (keys, captures, addKey), e.g.
///                                 to check the privacy cover hides it
extension AppModel {
    func applySimulatorLaunchArguments() {
        let defaults = UserDefaults.standard
        if let key = defaults.string(forKey: "debugRecipient"), let recipient = try? AgeRecipient(key) {
            addRecipientForSimulatorTesting(recipient)
        }
        let count = defaults.integer(forKey: "debugSimulateCaptures")
        for _ in 0..<count {
            simulateCapture()
        }
        pendingCameraCaptures = max(0, defaults.integer(forKey: "debugCameraCaptures"))
        if let name = defaults.string(forKey: "debugPresentSheet"), let sheet = Sheet(rawValue: name) {
            activeSheet = sheet
        }
    }

    /// Takes the photos requested with -debugCameraCaptures, exactly as the
    /// shutter button does. Called when the camera starts running.
    func takePendingCameraCaptures() {
        let count = pendingCameraCaptures
        pendingCameraCaptures = 0
        for _ in 0..<count {
            capture()
        }
    }
}
#endif
