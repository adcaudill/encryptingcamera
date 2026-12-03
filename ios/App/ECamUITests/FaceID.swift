import CoreFoundation
import XCTest

/// Answers owner-authentication prompts with simulated Face ID.
/// Scripts/ui-tests.sh enrolls Face ID in the simulator first.
extension XCTestCase {
    /// Authenticates with a matching face. `done` is the test's own success
    /// condition (e.g. the next screen appeared).
    ///
    /// A match only counts while the Face ID sheet is scanning, and how soon
    /// that starts varies, so the match is repeated until `done` holds rather
    /// than sent once after a fixed delay. A match sent with no prompt
    /// showing does nothing.
    @MainActor
    func passFaceID(until done: () -> Bool, timeout: TimeInterval = 30) {
        allowFaceIDIfAsked()
        // The passcode screen may be hosted in the app or in SpringBoard.
        let passcodePrompt = NSPredicate(format: "label BEGINSWITH 'Enter iPhone Passcode'")
        let passcode = [XCUIApplication(), XCUIApplication(bundleIdentifier: "com.apple.springboard")]
            .map { $0.staticTexts.containing(passcodePrompt).firstMatch }
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            // iOS falls back to the passcode when Face ID isn't enrolled (or
            // is locked out after repeated failures). A face can't answer
            // that, so fail now with the reason instead of timing out.
            if passcode.contains(where: \.exists) {
                XCTFail("iOS asked for the passcode instead of Face ID: simulated Face ID isn't enrolled, or is locked out after failed attempts (see Scripts/ui-tests.sh)")
                return
            }
            postFaceID("com.apple.BiometricKit_Sim.pearl.match")
            let attemptEnd = Date().addingTimeInterval(2)
            while Date() < attemptEnd {
                if done() { return }
                RunLoop.current.run(until: Date().addingTimeInterval(0.25))
            }
        }
        XCTFail("Face ID didn't complete with a matching face within \(Int(timeout)) s")
    }

    /// Fails authentication: non-matching faces, then Cancel.
    ///
    /// iOS retries a failed face automatically, and only offers Cancel
    /// (alongside the passcode) after repeated failures. Keep failing until it
    /// does, then cancel, as someone without the passcode would. Face ID locks
    /// out after five failures until a successful match, so tests that fail it
    /// should come after one that passes it.
    @MainActor
    func failFaceID() {
        allowFaceIDIfAsked()
        // Give the Face ID sheet a moment to start scanning.
        Thread.sleep(forTimeInterval: 1.5)
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let cancel = springboard.buttons["Cancel"].firstMatch
        for _ in 0..<5 where !cancel.exists {
            postFaceID("com.apple.BiometricKit_Sim.pearl.nomatch")
            _ = cancel.waitForExistence(timeout: 3)
        }
        XCTAssertTrue(cancel.exists, "the Face ID prompt never offered Cancel")
        cancel.tap()
    }

    /// The first use in an install asks permission to use Face ID
    /// (NSFaceIDUsageDescription); allow it.
    @MainActor
    private func allowFaceIDIfAsked() {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let allow = springboard.alerts.buttons["OK"]
        if allow.waitForExistence(timeout: 5) {
            allow.tap()
        }
    }

    private func postFaceID(_ name: String) {
        CFNotificationCenterPostNotification(
            CFNotificationCenterGetDarwinNotifyCenter(), CFNotificationName(name as CFString), nil, nil, true
        )
    }
}
