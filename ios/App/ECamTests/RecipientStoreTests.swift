import AgeEncrypt
import XCTest
@testable import ECam

final class RecipientStoreTests: XCTestCase {
    private var store: RecipientStore!

    override func setUpWithError() throws {
        store = RecipientStore(service: "ecam.tests.\(UUID().uuidString)")
    }

    override func tearDownWithError() throws {
        try store.clear()
    }

    func testEmptyWhenNothingStored() throws {
        XCTAssertEqual(try store.load(), [])
    }

    func testRoundTripAndUpdate() throws {
        let a = try AgeRecipient("age16kknlx0u6j0zvyyc9u3pm282gvac29h5emrg8ap3sskn2n08guuq2yltsn")
        let b = try AgeRecipient("age1vpf87p00xdkvy3zv6na90vsl28m0t3vqzytdqt55upq5a79llc8snfh7dh")
        try store.save([a])
        XCTAssertEqual(try store.load(), [a])
        try store.save([a, b])
        XCTAssertEqual(try store.load(), [a, b])
        try store.save([])
        XCTAssertEqual(try store.load(), [])
    }
}
