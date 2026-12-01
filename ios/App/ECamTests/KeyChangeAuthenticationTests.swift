import AgeEncrypt
import XCTest
@testable import ECam

/// Key changes must require device-owner authentication (THREAT_MODEL.md,
/// "Key substitution attacker").
@MainActor
final class KeyChangeAuthenticationTests: XCTestCase {
    private final class StubAuthenticator: OwnerAuthenticating, @unchecked Sendable {
        var allow: Bool
        private(set) var reasons: [String] = []
        init(allow: Bool) { self.allow = allow }
        func authenticate(reason: String) async -> Bool {
            reasons.append(reason)
            return allow
        }
    }

    private var store: RecipientStore!
    private var captureDir: URL!

    private let a = try! AgeRecipient("age16kknlx0u6j0zvyyc9u3pm282gvac29h5emrg8ap3sskn2n08guuq2yltsn")
    private let b = try! AgeRecipient("age1vpf87p00xdkvy3zv6na90vsl28m0t3vqzytdqt55upq5a79llc8snfh7dh")

    override func setUp() async throws {
        store = RecipientStore(service: "ecam.tests.\(UUID().uuidString)")
        captureDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    }

    override func tearDown() async throws {
        try store.clear()
        try? FileManager.default.removeItem(at: captureDir)
    }

    private func model(_ auth: StubAuthenticator) throws -> AppModel {
        AppModel(recipientStore: store, captureStore: try CaptureStore(directory: captureDir), authenticator: auth)
    }

    func testAddRequiresAuthentication() async throws {
        let auth = StubAuthenticator(allow: false)
        let model = try model(auth)

        let denied = await model.addRecipient(a)
        XCTAssertEqual(denied, .notAuthenticated)
        XCTAssertEqual(model.recipients, [])
        XCTAssertEqual(try store.load(), [], "nothing may be persisted without authentication")
        XCTAssertEqual(auth.reasons.count, 1)

        auth.allow = true
        let added = await model.addRecipient(a)
        XCTAssertEqual(added, .changed)
        XCTAssertEqual(model.recipients, [a])
        XCTAssertEqual(try store.load(), [a])
    }

    func testRemoveRequiresAuthentication() async throws {
        let auth = StubAuthenticator(allow: true)
        let model = try model(auth)
        _ = await model.addRecipient(a)
        _ = await model.addRecipient(b)

        auth.allow = false
        let denied = await model.removeRecipient(a)
        XCTAssertEqual(denied, .notAuthenticated)
        XCTAssertEqual(model.recipients, [a, b])
        XCTAssertEqual(try store.load(), [a, b])

        auth.allow = true
        let removed = await model.removeRecipient(a)
        XCTAssertEqual(removed, .changed)
        XCTAssertEqual(model.recipients, [b])
        XCTAssertEqual(try store.load(), [b])
    }

    func testAddingExistingKeyDoesNotPrompt() async throws {
        let auth = StubAuthenticator(allow: true)
        let model = try model(auth)
        _ = await model.addRecipient(a)
        let again = await model.addRecipient(a)
        XCTAssertEqual(again, .changed)
        XCTAssertEqual(auth.reasons.count, 1)
        XCTAssertEqual(model.recipients, [a])
    }
}
