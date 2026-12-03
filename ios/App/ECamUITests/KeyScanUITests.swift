import CoreFoundation
import CryptoKit
import XCTest

/// Drives key setup through the real QR scanner, with a simulated camera
/// (static-sim-cam) showing a generated QR code.
///
/// Each test expects a specific camera source, so run them one at a time
/// with Scripts/ui-tests.sh, which sets the source, resets the app's state,
/// and checks the results from outside (for example, that the photo taken
/// decrypts with the scanned key).
///
/// Input (TEST_RUNNER_-prefixed for xcodebuild):
///   ECAM_UI_RECIPIENT  the age public key the QR code contains, where needed
final class KeyScanUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
    }

    // MARK: Scenarios

    /// QR code: ECAM_UI_RECIPIENT. Scans the key, checks the fingerprint the
    /// app shows against the shared definition, confirms, then takes a photo.
    /// The script decrypts the photo with the matching private key.
    @MainActor
    func testScanningAKeyAddsItAndPhotosAreEncryptedToIt() throws {
        let recipient = try XCTUnwrap(ProcessInfo.processInfo.environment["ECAM_UI_RECIPIENT"],
                                      "ECAM_UI_RECIPIENT not set")
        startScanning()

        XCTAssertTrue(app.navigationBars["Confirm key"].waitForExistence(timeout: 15),
                      "the scanner didn't read the key")
        let shown = app.staticTexts["fingerprint"]
        XCTAssertTrue(shown.exists)
        XCTAssertEqual(shown.label, Self.spokenFingerprint(Self.fingerprint(of: recipient)),
                       "the app shows a different fingerprint than the key's")

        app.buttons["Fingerprint matches"].tap()

        // The camera screen appears once the key is accepted.
        let shutter = app.buttons["Take encrypted photo"]
        passFaceID(until: { shutter.exists })
        XCTAssertTrue(shutter.waitForExistence(timeout: 15), "the camera screen didn't appear")
        wait(until: "isEnabled == true", shutter, "the camera didn't start")
        shutter.tap()
        let captures = app.buttons["Encrypted captures, 1"]
        XCTAssertTrue(captures.waitForExistence(timeout: 15), "the photo wasn't saved")
    }

    /// QR code: ECAM_UI_RECIPIENT. Adding a key requires the device owner: when
    /// Face ID doesn't match, the key must not be added.
    @MainActor
    func testFailedAuthenticationAddsNoKey() {
        startScanning()
        XCTAssertTrue(app.navigationBars["Confirm key"].waitForExistence(timeout: 15),
                      "the scanner didn't read the key")
        app.buttons["Fingerprint matches"].tap()
        failFaceID()

        let refused = app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "The key wasn't added")).firstMatch
        XCTAssertTrue(refused.waitForExistence(timeout: 15), "no message that the key wasn't added")
        XCTAssertTrue(app.navigationBars["Confirm key"].exists, "left the confirmation screen")
        app.buttons["Cancel"].tap()
        XCTAssertTrue(app.buttons["Scan public key"].waitForExistence(timeout: 5), "a key was added")
        XCTAssertFalse(app.buttons["Take encrypted photo"].exists)
    }

    /// QR code: an AGE-SECRET-KEY. It must be refused with the specific warning.
    @MainActor
    func testScanningASecretKeyIsRefused() {
        startScanning()
        expectRefusal(containing: "That's a secret key")
    }

    /// QR code: something that isn't an age key at all (a URL).
    @MainActor
    func testScanningAnotherCodeIsRefused() {
        startScanning()
        expectRefusal(containing: "isn't a valid age public key")
    }

    /// QR code: ECAM_UI_RECIPIENT with a leading U+200B ZERO WIDTH SPACE. A
    /// key with invisible characters must not be accepted (see the parser's
    /// ASCII-only trimming).
    @MainActor
    func testScanningAKeyWithAHiddenCharacterIsRefused() {
        startScanning()
        expectRefusal(containing: "isn't a valid age public key")
    }

    /// QR code: ECAM_UI_RECIPIENT. "Doesn't match" must not add the key.
    @MainActor
    func testDoesntMatchAddsNoKey() {
        startScanning()
        XCTAssertTrue(app.navigationBars["Confirm key"].waitForExistence(timeout: 15),
                      "the scanner didn't read the key")
        app.buttons["Doesn't match"].tap()
        // Scanning resumes, and since the same QR code is still in front of
        // the camera it's read and offered again. Cancel from there.
        app.buttons["Cancel"].tap()

        // Still on setup: no key was added, so the camera screen never appears.
        XCTAssertTrue(app.buttons["Scan public key"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Take encrypted photo"].exists)
    }

    // MARK: Helpers

    /// Launches the app with the simulated camera and, from first launch (no
    /// keys), opens the scanner.
    @MainActor
    private func startScanning() {
        app = XCUIApplication()
        app.injectStaticSimCam()
        app.launch()
        let scan = app.buttons["Scan public key"]
        XCTAssertTrue(scan.waitForExistence(timeout: 15), "setup screen didn't appear (is the app's state reset?)")
        scan.tap()
        // A valid key is read as soon as the scanner opens, so the sheet may
        // already have moved on to "Confirm key".
        let sheet = app.navigationBars.matching(
            NSPredicate(format: "identifier IN %@", ["Scan public key", "Confirm key"])
        ).firstMatch
        XCTAssertTrue(sheet.waitForExistence(timeout: 10), "the scanner didn't open")
    }

    /// The scanner shows an error containing `text` and never offers the key.
    @MainActor
    private func expectRefusal(containing text: String) {
        let error = app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
        XCTAssertTrue(error.waitForExistence(timeout: 15), "no refusal containing \"\(text)\"")
        XCTAssertFalse(app.navigationBars["Confirm key"].exists, "the key was offered for confirmation")
    }

    @MainActor
    private func wait(until predicate: String, _ element: XCUIElement, _ message: String) {
        let expectation = XCTNSPredicateExpectation(predicate: NSPredicate(format: predicate), object: element)
        XCTAssertEqual(XCTWaiter().wait(for: [expectation], timeout: 15), .completed, message)
    }

    /// The fingerprint, implemented here from its definition in
    /// design/ARCHITECTURE.md rather than with the app's code:
    /// hex(SHA-256(lowercase recipient))[0:20], in 5 groups of 4.
    static func fingerprint(of recipient: String) -> String {
        let hex = SHA256.hash(data: Data(recipient.lowercased().utf8)).map { String(format: "%02x", $0) }.joined()
        let prefix = Array(hex.prefix(20))
        return stride(from: 0, to: 20, by: 4).map { String(prefix[$0..<$0 + 4]) }.joined(separator: " ")
    }

    /// The accessibility label FingerprintText gives a fingerprint.
    static func spokenFingerprint(_ fingerprint: String) -> String {
        "Fingerprint " + fingerprint.map { String($0) }.joined(separator: " ")
    }
}
