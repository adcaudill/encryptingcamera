import AgeEncrypt
import XCTest
@testable import ECam

/// The options screen: showing key changes (on by default, turning off needs
/// the owner) and hiding capture times (off by default).
@MainActor
final class SettingsTests: XCTestCase {
    private final class StubAuthenticator: OwnerAuthenticating, @unchecked Sendable {
        var allow: Bool
        private(set) var prompts = 0
        init(allow: Bool) { self.allow = allow }
        func authenticate(reason: String) async -> Bool {
            prompts += 1
            return allow
        }
    }

    private var store: RecipientStore!
    private var captureDir: URL!
    private var suiteName: String!
    private var defaults: UserDefaults!

    override func setUp() async throws {
        store = RecipientStore(service: "ecam.tests.\(UUID().uuidString)")
        captureDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        suiteName = "ecam.tests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
    }

    override func tearDown() async throws {
        try store.clear()
        try? FileManager.default.removeItem(at: captureDir)
        defaults.removePersistentDomain(forName: suiteName)
    }

    private func launch(_ auth: StubAuthenticator) throws -> AppModel {
        AppModel(
            recipientStore: store,
            captureStore: try CaptureStore(directory: captureDir),
            authenticator: auth,
            noticeStore: KeyChangeNoticeStore(defaults: defaults),
            settings: SettingsStore(defaults: defaults)
        )
    }

    func testDefaults() throws {
        let model = try launch(StubAuthenticator(allow: true))
        XCTAssertTrue(model.showKeyChanges)
        XCTAssertFalse(model.hideCaptureTimes)
    }

    func testTurningKeyChangesOffRequiresTheOwner() async throws {
        let auth = StubAuthenticator(allow: false)
        let model = try launch(auth)

        let refused = await model.setShowKeyChanges(false)
        XCTAssertFalse(refused)
        XCTAssertTrue(model.showKeyChanges)
        XCTAssertTrue(try launch(auth).showKeyChanges, "a refused change must not be saved")

        auth.allow = true
        let allowed = await model.setShowKeyChanges(false)
        XCTAssertTrue(allowed)
        XCTAssertFalse(model.showKeyChanges)
        XCTAssertFalse(try launch(auth).showKeyChanges, "the option must persist")
    }

    func testTurningKeyChangesOnDoesNotPrompt() async throws {
        let auth = StubAuthenticator(allow: true)
        let model = try launch(auth)
        await model.setShowKeyChanges(false)
        let promptsBefore = auth.prompts

        auth.allow = false
        let turnedOn = await model.setShowKeyChanges(true)
        XCTAssertTrue(turnedOn)
        XCTAssertTrue(model.showKeyChanges)
        XCTAssertEqual(auth.prompts, promptsBefore)
    }

    /// Changes made while the notice is hidden still show once it's back on.
    func testKeyChangesAreRecordedWhileHidden() async throws {
        let auth = StubAuthenticator(allow: true)
        let model = try launch(auth)
        _ = await model.addRecipient(try AgeRecipient("age16kknlx0u6j0zvyyc9u3pm282gvac29h5emrg8ap3sskn2n08guuq2yltsn"))
        await model.setShowKeyChanges(false)
        _ = await model.addRecipient(try AgeRecipient("age1vpf87p00xdkvy3zv6na90vsl28m0t3vqzytdqt55upq5a79llc8snfh7dh"))
        XCTAssertNotNil(model.keyChangeDate)
        await model.setShowKeyChanges(true)
        XCTAssertNotNil(model.keyChangeDate)
    }

    func testHidingCaptureTimes() throws {
        let model = try launch(StubAuthenticator(allow: true))
        let before = try model.captureStore.save(ciphertext: Data("existing".utf8))
        XCTAssertNotEqual(try fileDates(before).created, CaptureStore.fixedFileDate)

        // Turning it on changes existing captures and applies to new ones.
        model.setHideCaptureTimes(true)
        XCTAssertEqual(try fileDates(before).created, CaptureStore.fixedFileDate)
        XCTAssertEqual(try fileDates(before).modified, CaptureStore.fixedFileDate)
        let hidden = try model.captureStore.save(ciphertext: Data("new".utf8))
        XCTAssertEqual(try fileDates(hidden).created, CaptureStore.fixedFileDate)
        XCTAssertEqual(try fileDates(hidden).modified, CaptureStore.fixedFileDate)
        XCTAssertTrue(try launch(StubAuthenticator(allow: true)).captureStore.hidesCaptureTimes,
                      "the option must persist and reach the store")

        // Turning it off: new captures get real dates again.
        model.setHideCaptureTimes(false)
        let shown = try model.captureStore.save(ciphertext: Data("later".utf8))
        XCTAssertNotEqual(try fileDates(shown).created, CaptureStore.fixedFileDate)

        // Order stays stable (date, then name) even with identical dates.
        let names = try model.captureStore.captures().map(\.lastPathComponent)
        XCTAssertEqual(Array(names.prefix(2)), [before, hidden].map(\.lastPathComponent).sorted())
        XCTAssertEqual(names.last, shown.lastPathComponent)
    }

    private func fileDates(_ url: URL) throws -> (created: Date?, modified: Date?) {
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        return (attributes[.creationDate] as? Date, attributes[.modificationDate] as? Date)
    }
}
