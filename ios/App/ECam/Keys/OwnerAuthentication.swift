import Foundation
import LocalAuthentication

/// Confirms that the device owner is present before a key change.
///
/// Anyone holding the unlocked phone could otherwise add their own key, and
/// every later photo would be readable by them too (see THREAT_MODEL.md,
/// "Key substitution attacker"). Requiring the passcode, Face ID, or Touch ID
/// stops someone who was handed the phone or found it unlocked. It can't stop
/// someone who knows or can compel the passcode; `ecam decrypt` catches that
/// case by flagging files encrypted to more keys than expected.
protocol OwnerAuthenticating: Sendable {
    /// Returns true if the owner authenticated (or the device has no
    /// passcode, so there is nothing to authenticate against).
    func authenticate(reason: String) async -> Bool
}

/// `LAPolicy.deviceOwnerAuthentication`: biometrics with passcode fallback.
struct DeviceOwnerAuthentication: OwnerAuthenticating {
    func authenticate(reason: String) async -> Bool {
        let context = LAContext()
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            // Without a passcode, whoever holds the phone already has full
            // access, so a check adds nothing. Blocking would make the app
            // unusable instead. Any other failure denies the change.
            return (error as? LAError)?.code == .passcodeNotSet
        }
        do {
            return try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)
        } catch {
            return false
        }
    }
}
