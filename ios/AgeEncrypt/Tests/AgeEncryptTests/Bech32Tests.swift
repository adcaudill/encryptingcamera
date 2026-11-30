import Testing
@testable import AgeEncrypt

struct Bech32Tests {
    // BIP-173 valid checksum vectors.
    @Test(arguments: [
        "A12UEL5L",
        "a12uel5l",
        "abcdef1qpzry9x8gf2tvdw0s3jn54khce6mua7lmqqqxw",
        "11qqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqc8247j",
        "split1checkupstagehandshakeupstreamerranterredcaperred2y9e3w",
        "?1ezyfcl",
    ])
    func validChecksums(_ s: String) throws {
        _ = try Bech32.decodeRaw(s)
    }

    @Test(arguments: [
        ("\u{20}1nwldj5", Bech32.Error.invalidCharacter),
        ("\u{7f}1axkwrx", .invalidCharacter),
        ("pzry9x0s0muk", .missingSeparator),
        ("1pzry9x0s0muk", .emptyHRP),
        ("x1b4n0q5v", .invalidCharacter),
        ("li1dgmt3", .checksumTooShort),
        ("de1lg7wt\u{ff}", .invalidCharacter),
        ("A1G7SGD8", .invalidChecksum),
        ("10a06t8", .emptyHRP),
        ("1qzzfhee", .emptyHRP),
        ("A12uEL5L", .mixedCase),
        ("a12uel5m", .invalidChecksum),
    ])
    func invalidStrings(_ s: String, _ expected: Bech32.Error) {
        #expect(throws: expected) { try Bech32.decodeRaw(s) }
    }

    @Test func roundTrip() throws {
        let data = (0..<32).map { UInt8($0 * 7 & 0xff) }
        let encoded = Bech32.encode(hrp: "age", data: data)
        let (hrp, decoded) = try Bech32.decode(encoded)
        #expect(hrp == "age")
        #expect(decoded == data)
    }

    @Test func noLengthLimit() throws {
        // Post-quantum age recipients are well over 90 characters.
        let data = (0..<1300).map { UInt8($0 & 0xff) }
        let encoded = Bech32.encode(hrp: "age1pq", data: data)
        #expect(encoded.count > 2000)
        let (hrp, decoded) = try Bech32.decode(encoded)
        #expect(hrp == "age1pq")
        #expect(decoded == data)
    }

    @Test func uppercaseDecodesToLowercaseHRP() throws {
        let encoded = Bech32.encode(hrp: "age", data: [1, 2, 3]).uppercased()
        let (hrp, decoded) = try Bech32.decode(encoded)
        #expect(hrp == "age")
        #expect(decoded == [1, 2, 3])
    }
}
