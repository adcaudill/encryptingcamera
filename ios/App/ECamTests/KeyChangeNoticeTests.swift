import AgeEncrypt
import XCTest
@testable import ECam

/// The camera screen shows a notice after the keys change (issue #7).
@MainActor
final class KeyChangeNoticeTests: XCTestCase {
    private struct AllowAll: OwnerAuthenticating {
        let allow: Bool
        func authenticate(reason: String) async -> Bool { allow }
    }

    private var store: RecipientStore!
    private var captureDir: URL!
    private var suiteName: String!
    private var defaults: UserDefaults!
    private var clock = Date(timeIntervalSince1970: 1_800_000_000)

    private let a = try! AgeRecipient("age16kknlx0u6j0zvyyc9u3pm282gvac29h5emrg8ap3sskn2n08guuq2yltsn")
    private let b = try! AgeRecipient("age1vpf87p00xdkvy3zv6na90vsl28m0t3vqzytdqt55upq5a79llc8snfh7dh")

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

    /// A model as at app launch, sharing this test's Keychain and defaults.
    private func launch(allow: Bool = true) throws -> AppModel {
        AppModel(
            recipientStore: store,
            captureStore: try CaptureStore(directory: captureDir),
            authenticator: AllowAll(allow: allow),
            noticeStore: KeyChangeNoticeStore(defaults: defaults),
            now: { [unowned self] in clock }
        )
    }

    func testFirstKeySetupShowsNoNotice() async throws {
        let model = try launch()
        _ = await model.addRecipient(a)
        XCTAssertNil(model.keyChangeDate)
    }

    func testAddingAKeyShowsNoticeThatSurvivesRelaunchUntilDismissed() async throws {
        var model = try launch()
        _ = await model.addRecipient(a)
        clock = clock.addingTimeInterval(60)
        _ = await model.addRecipient(b)
        XCTAssertEqual(model.keyChangeDate, clock)

        model = try launch()
        XCTAssertEqual(model.keyChangeDate, clock, "the notice must survive a relaunch")

        model.dismissKeyChangeNotice()
        XCTAssertNil(model.keyChangeDate)
        XCTAssertNil(try launch().keyChangeDate, "dismissal must persist")
    }

    func testRemovingAKeyShowsNotice() async throws {
        let model = try launch()
        _ = await model.addRecipient(a)
        _ = await model.addRecipient(b)
        model.dismissKeyChangeNotice()

        clock = clock.addingTimeInterval(60)
        _ = await model.removeRecipient(a)
        XCTAssertEqual(model.keyChangeDate, clock)
    }

    /// Removing every key and adding another must not look like a fresh setup.
    func testReplacingAllKeysKeepsNotice() async throws {
        let model = try launch()
        _ = await model.addRecipient(a)
        _ = await model.removeRecipient(a)
        XCTAssertNotNil(model.keyChangeDate)
        clock = clock.addingTimeInterval(60)
        _ = await model.addRecipient(b)
        XCTAssertEqual(model.keyChangeDate, clock)
        XCTAssertEqual(model.recipients, [b])
    }

    func testRefusedChangeShowsNoNotice() async throws {
        _ = await (try launch()).addRecipient(a)
        let model = try launch(allow: false)
        let result = await model.addRecipient(b)
        XCTAssertEqual(result, .notAuthenticated)
        XCTAssertNil(model.keyChangeDate)
    }
}
