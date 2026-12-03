import CoreFoundation
import XCTest

extension XCTestCase {
    /// Answers the owner-authentication prompt with simulated Face ID.
    /// Scripts/ui-tests.sh enrolls Face ID in the simulator first. The first
    /// use asks permission to use Face ID (NSFaceIDUsageDescription); allow it.
    @MainActor
    func authenticate(match: Bool) {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let allow = springboard.alerts.buttons["OK"]
        if allow.waitForExistence(timeout: 5) {
            allow.tap()
        }
        // Give the Face ID sheet a moment to start "scanning", then answer.
        Thread.sleep(forTimeInterval: 1.5)
        if match {
            postFaceID("com.apple.BiometricKit_Sim.pearl.match")
            return
        }
        // iOS retries a failed face automatically, and only offers Cancel
        // (alongside the passcode) after repeated failures. Keep failing until
        // it does, then cancel, as someone without the passcode would.
        let cancel = springboard.buttons["Cancel"].firstMatch
        for _ in 0..<5 where !cancel.exists {
            postFaceID("com.apple.BiometricKit_Sim.pearl.nomatch")
            _ = cancel.waitForExistence(timeout: 3)
        }
        XCTAssertTrue(cancel.exists, "the Face ID prompt never offered Cancel")
        cancel.tap()
    }

    private func postFaceID(_ name: String) {
        CFNotificationCenterPostNotification(
            CFNotificationCenterGetDarwinNotifyCenter(), CFNotificationName(name as CFString), nil, nil, true
        )
    }
}
