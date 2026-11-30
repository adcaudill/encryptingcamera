import AgeEncryptTestSupport
import Foundation
import Testing
@testable import AgeEncrypt

struct EncryptTests {
    let recipients = try! fixtureRecipients.map(AgeRecipient.init)

    @Test func requiresRecipients() {
        #expect(throws: AgeError.noRecipients) { try Age.encrypt(Data("x".utf8), to: []) }
    }

    @Test func headerStructure() throws {
        let out = try Age.encrypt(Data("hello".utf8), to: recipients)
        let text = String(decoding: out.prefix(400), as: UTF8.self)
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)

        #expect(lines[0] == "age-encryption.org/v1")
        #expect(lines[1].hasPrefix("-> X25519 "))
        #expect(lines[1].split(separator: " ")[2].count == 43)  // 32-byte share
        #expect(lines[2].count == 43)  // 32-byte wrapped key: one line < 64 cols
        #expect(lines[3].hasPrefix("-> X25519 "))
        #expect(lines[5].hasPrefix("--- "))
        #expect(lines[5].count == 4 + 43)  // 32-byte MAC
        #expect(!lines[0...5].contains { $0.contains("=") })  // unpadded base64
    }

    @Test(arguments: [0, 1, 65535, 65536, 65537, 131072, 131073])
    func payloadLength(_ size: Int) throws {
        let out = try Age.encrypt(Data(count: size), to: [recipients[0]])
        let headerEnd = try #require(out.firstRange(of: Data("\n--- ".utf8)))
        let macLineEnd = try #require(out[headerEnd.upperBound...].firstIndex(of: UInt8(ascii: "\n")))
        let payload = out.count - (macLineEnd + 1)
        let chunks = max(1, (size + 65535) / 65536)
        #expect(payload == 16 + size + 16 * chunks)
    }

    @Test func randomizedPerCall() throws {
        let pt = Data("same input".utf8)
        let a = try Age.encrypt(pt, to: recipients)
        let b = try Age.encrypt(pt, to: recipients)
        #expect(a != b)
    }

    @Test func handlesDataSlices() throws {
        // Data slices have non-zero startIndex; chunking must use relative offsets.
        let big = Data((0..<200_000).map { UInt8($0 & 0xff) })
        let slice = big[70_000..<200_000]
        var rng1 = SeededRandomSource(seed: [7])
        var rng2 = SeededRandomSource(seed: [7])
        let fromSlice = try Age.encrypt(slice, to: recipients, using: &rng1)
        let fromCopy = try Age.encrypt(Data(slice), to: recipients, using: &rng2)
        #expect(fromSlice == fromCopy)
    }

    @Test func emptyPlaintextIsOneChunk() throws {
        let out = try Age.encrypt(Data(), to: [recipients[0]])
        let headerEnd = try #require(out.firstRange(of: Data("\n--- ".utf8)))
        let macLineEnd = try #require(out[headerEnd.upperBound...].firstIndex(of: UInt8(ascii: "\n")))
        #expect(out.count - (macLineEnd + 1) == 16 + 16)
    }
}

/// Known-answer tests. The fixtures were produced by this implementation with
/// a seeded RNG and verified to decrypt with the reference Go implementation
/// (see Scripts/interop.sh). Any change to the output bytes fails here.
struct KnownAnswerTests {
    struct Case: Decodable {
        let name: String
        let seed: String
        let identities: [Int]
    }

    static func fixture(_ name: String) throws -> Data {
        let url = try #require(Bundle.module.url(forResource: "Fixtures/\(name)", withExtension: nil))
        return try Data(contentsOf: url)
    }

    static let cases: [Case] = {
        let data = try! fixture("kat.json")
        return try! JSONDecoder().decode([Case].self, from: data)
    }()

    @Test(arguments: cases.map(\.name))
    func matchesFixture(_ name: String) throws {
        let c = try #require(Self.cases.first { $0.name == name })
        let recipients = try c.identities.map { try AgeRecipient(fixtureRecipients[$0]) }
        var rng = try #require(SeededRandomSource(hexSeed: c.seed))
        let out = try Age.encrypt(Self.fixture("\(name).plain"), to: recipients, using: &rng)
        #expect(out == (try Self.fixture("\(name).age")))
    }
}
