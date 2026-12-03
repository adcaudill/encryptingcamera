import XCTest

/// The options screen. Starts with a key already configured
/// (-debugRecipient), so it opens on the camera screen.
///
/// Input (TEST_RUNNER_-prefixed for xcodebuild):
///   ECAM_UI_RECIPIENT  an age public key to configure
final class OptionsUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor
    func testOptions() throws {
        let recipient = try XCTUnwrap(ProcessInfo.processInfo.environment["ECAM_UI_RECIPIENT"],
                                      "ECAM_UI_RECIPIENT not set")
        let app = XCUIApplication()
        app.injectStaticSimCam()
        app.launchArguments += ["-debugRecipient", recipient]
        app.launch()

        // The key count shows by default.
        XCTAssertTrue(app.buttons["Public keys, 1"].waitForExistence(timeout: 15), "no key count on the camera screen")
        app.buttons["Options"].tap()

        let showKeyChanges = app.switches["Show key changes"]
        let hideCaptureTimes = app.switches["Hide capture times"]
        XCTAssertTrue(showKeyChanges.waitForExistence(timeout: 10), "the options screen didn't open")
        XCTAssertEqual(showKeyChanges.value as? String, "1", "key changes should be shown by default")
        XCTAssertEqual(hideCaptureTimes.value as? String, "0", "capture times should be visible by default")
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label BEGINSWITH 'Version '")).firstMatch.exists,
                      "About doesn't show the version")

        // Turning key changes off needs the owner; with a matching face it
        // turns off. (Done before the failing case: repeated non-matching
        // faces lock Face ID out until a successful match.)
        toggle(showKeyChanges)
        passFaceID(until: { showKeyChanges.value as? String == "0" })
        wait(until: "value == '0'", showKeyChanges, "didn't turn off after authentication")

        // Hiding capture times needs no authentication.
        toggle(hideCaptureTimes)
        wait(until: "value == '1'", hideCaptureTimes, "didn't turn on")

        // Back on the camera screen, the key count is gone.
        app.buttons["Done"].tap()
        XCTAssertTrue(app.buttons["Public keys"].waitForExistence(timeout: 10), "the key count is still shown")

        // Turning it back on needs no authentication.
        app.buttons["Options"].tap()
        XCTAssertTrue(showKeyChanges.waitForExistence(timeout: 10))
        toggle(showKeyChanges)
        wait(until: "value == '1'", showKeyChanges, "didn't turn back on")

        // A failed Face ID leaves it on, with an explanation.
        toggle(showKeyChanges)
        failFaceID()
        let refused = app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "Key changes are still shown")).firstMatch
        XCTAssertTrue(refused.waitForExistence(timeout: 10), "no message after failed authentication")
        XCTAssertEqual(showKeyChanges.value as? String, "1", "turned off without authentication")

        app.buttons["Done"].tap()
        XCTAssertTrue(app.buttons["Public keys, 1"].waitForExistence(timeout: 10), "the key count isn't shown again")
    }

    /// Taps the switch control inside the row (tapping the row's label
    /// doesn't toggle it), once it's hittable, e.g. after a Face ID sheet.
    @MainActor
    private func toggle(_ row: XCUIElement) {
        let control = row.switches.firstMatch.exists ? row.switches.firstMatch : row
        wait(until: "hittable == true", control, "the switch isn't tappable")
        control.tap()
    }

    @MainActor
    private func wait(until predicate: String, _ element: XCUIElement, _ message: String) {
        let expectation = XCTNSPredicateExpectation(predicate: NSPredicate(format: predicate), object: element)
        XCTAssertEqual(XCTWaiter().wait(for: [expectation], timeout: 15), .completed, message)
    }
}
