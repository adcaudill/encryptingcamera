import XCTest

/// Camera behaviour with the simulated camera (static-sim-cam 0.2+): photos
/// in every device orientation, and lens switching. The tests take the
/// photos; Scripts/ui-tests.sh decrypts and checks them afterwards (it holds
/// the private key): each must display upright, and each lens's photos must
/// carry that lens's EXIF.
///
/// Input (TEST_RUNNER_-prefixed for xcodebuild):
///   ECAM_UI_RECIPIENT  an age public key to configure
final class CameraUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    override func tearDown() {
        // Leave the simulator upright for the next scenario.
        MainActor.assumeIsolated { XCUIDevice.shared.orientation = .portrait }
    }

    /// One photo in each device orientation, in this order: portrait,
    /// landscape left, landscape right, upside down. (The app's interface
    /// stays portrait; the photo's orientation follows the device.)
    @MainActor
    func testPhotosInEachOrientation() throws {
        let app = try launchWithKey()
        let orientations: [UIDeviceOrientation] = [.portrait, .landscapeLeft, .landscapeRight, .portraitUpsideDown]
        for (i, orientation) in orientations.enumerated() {
            XCUIDevice.shared.orientation = orientation
            // Let the rotation coordinator report the new angle.
            Thread.sleep(forTimeInterval: 1.5)
            takePhoto(app, expectingCount: i + 1)
        }
    }

    /// With ultra wide, wide, and telephoto lenses (`set --lenses
    /// ultrawide,wide,tele`): the lens buttons appear, and photos are taken
    /// at 0.5, 3, then 1, in that order.
    @MainActor
    func testLensButtons() throws {
        let app = try launchWithKey()
        let ultraWide = app.buttons["Zoom 0.5 times"]
        let wide = app.buttons["Zoom 1 times"]
        let tele = app.buttons["Zoom 3 times"]
        XCTAssertTrue(ultraWide.waitForExistence(timeout: 15), "no lens buttons (is --lenses set?)")
        XCTAssertTrue(wide.exists)
        XCTAssertTrue(tele.exists)

        for (i, lens) in [ultraWide, tele, wide].enumerated() {
            lens.tap()
            wait(until: "selected == true", lens, "the lens button didn't become active")
            // Lens buttons ramp the zoom; let it settle on the lens.
            Thread.sleep(forTimeInterval: 1.5)
            takePhoto(app, expectingCount: i + 1)
        }
    }

    // MARK: Helpers

    /// Launches with a key configured (-debugRecipient), on the camera screen.
    @MainActor
    private func launchWithKey() throws -> XCUIApplication {
        let recipient = try XCTUnwrap(ProcessInfo.processInfo.environment["ECAM_UI_RECIPIENT"],
                                      "ECAM_UI_RECIPIENT not set")
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.injectStaticSimCam()
        app.launchArguments += ["-debugRecipient", recipient]
        app.launch()
        let shutter = app.buttons["Take encrypted photo"]
        XCTAssertTrue(shutter.waitForExistence(timeout: 15), "the camera screen didn't appear")
        wait(until: "isEnabled == true", shutter, "the camera didn't start")
        return app
    }

    @MainActor
    private func takePhoto(_ app: XCUIApplication, expectingCount count: Int) {
        app.buttons["Take encrypted photo"].tap()
        XCTAssertTrue(app.buttons["Encrypted captures, \(count)"].waitForExistence(timeout: 15),
                      "photo \(count) wasn't saved")
    }

    @MainActor
    private func wait(until predicate: String, _ element: XCUIElement, _ message: String) {
        let expectation = XCTNSPredicateExpectation(predicate: NSPredicate(format: predicate), object: element)
        XCTAssertEqual(XCTWaiter().wait(for: [expectation], timeout: 15), .completed, message)
    }
}
