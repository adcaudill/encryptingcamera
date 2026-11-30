#if DEBUG && targetEnvironment(simulator)
import AgeEncrypt
import Foundation

/// Simulator-only hooks for end-to-end testing without a camera. Compiled out
/// of device and release builds.
///
///   -debugRecipient age1...       configure this key (skips QR scan + confirmation)
///   -debugSimulateCaptures N      run N simulated captures at launch
extension AppModel {
    func applySimulatorLaunchArguments() {
        let defaults = UserDefaults.standard
        if let key = defaults.string(forKey: "debugRecipient"), let recipient = try? AgeRecipient(key) {
            addRecipient(recipient)
        }
        let count = defaults.integer(forKey: "debugSimulateCaptures")
        for _ in 0..<count {
            simulateCapture()
        }
    }
}
#endif
