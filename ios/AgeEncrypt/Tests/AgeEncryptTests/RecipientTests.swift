import Testing
@testable import AgeEncrypt

/// Recipients for the test identities in Fixtures/identities.txt (derived with age-keygen -y).
let fixtureRecipients = [
    "age16kknlx0u6j0zvyyc9u3pm282gvac29h5emrg8ap3sskn2n08guuq2yltsn",
    "age1vpf87p00xdkvy3zv6na90vsl28m0t3vqzytdqt55upq5a79llc8snfh7dh",
]

struct RecipientTests {
    @Test func parsesValidRecipient() throws {
        let r = try AgeRecipient(fixtureRecipients[0])
        #expect(r.string == fixtureRecipients[0])
    }

    @Test func acceptsUppercaseAndCanonicalizes() throws {
        // The desktop may encode the QR uppercased for alphanumeric mode.
        let r = try AgeRecipient(fixtureRecipients[0].uppercased())
        #expect(r.string == fixtureRecipients[0])
        #expect(r == (try AgeRecipient(fixtureRecipients[0])))
    }

    @Test func trimsWhitespace() throws {
        let r = try AgeRecipient("  \(fixtureRecipients[1])\n")
        #expect(r.string == fixtureRecipients[1])
    }

    @Test(arguments: ["\u{0B}", "\u{0C}", "\r\n", "\t "])
    func trimsASCIIWhitespace(_ ws: String) throws {
        #expect(try AgeRecipient(ws + fixtureRecipients[0] + ws).string == fixtureRecipients[0])
    }

    // Found by differential fuzzing: Foundation's whitespace trimming removed
    // U+200B, so a key with a hidden leading character was accepted. Only ASCII
    // whitespace may be trimmed; everything else must reject.
    @Test(arguments: ["\u{200B}", "\u{FEFF}", "\u{00A0}", "\u{2028}", "\u{3000}", "\u{85}", "\u{180E}"])
    func rejectsNonASCIIWhitespace(_ ch: String) {
        #expect(throws: AgeError.invalidRecipient(.malformedEncoding)) { try AgeRecipient(ch + fixtureRecipients[0]) }
        #expect(throws: AgeError.invalidRecipient(.malformedEncoding)) { try AgeRecipient(fixtureRecipients[0] + ch) }
    }

    @Test func rejectsUnicodeThatCaseMapsToASCII() {
        // U+212A KELVIN SIGN lowercases to ASCII 'k' under Unicode case mapping.
        // A recipient spelled with it must not be accepted as the 'k' version.
        let spoofed = fixtureRecipients[0].replacingOccurrences(of: "k", with: "\u{212A}")
        #expect(spoofed != fixtureRecipients[0])
        #expect(throws: AgeError.invalidRecipient(.malformedEncoding)) { try AgeRecipient(spoofed) }
        #expect(throws: AgeError.invalidRecipient(.malformedEncoding)) { try AgeRecipient(spoofed.uppercased()) }
    }

    @Test func rejectsGarbage() {
        #expect(throws: AgeError.invalidRecipient(.malformedEncoding)) {
            try AgeRecipient("https://example.com/not-a-key")
        }
        #expect(throws: AgeError.invalidRecipient(.malformedEncoding)) {
            try AgeRecipient("")
        }
    }

    @Test func rejectsBadChecksum() {
        var s = fixtureRecipients[0]
        let last = s.removeLast()
        s.append(last == "q" ? "p" : "q")
        #expect(throws: AgeError.invalidRecipient(.malformedEncoding)) { try AgeRecipient(s) }
    }

    @Test func rejectsSecretKey() {
        // A user scanning the wrong QR must not have their identity accepted.
        #expect(throws: AgeError.unsupportedRecipientType("age-secret-key-")) {
            try AgeRecipient("AGE-SECRET-KEY-1ZGSZY2YDPT7GJVVVS5MLKVQ9K8PKHJZULP67NL9E7ZWG6U0SUXCSP4Y980")
        }
    }

    @Test func rejectsUnknownType() {
        let s = Bech32.encode(hrp: "agx", data: [UInt8](repeating: 9, count: 32))
        #expect(throws: AgeError.unsupportedRecipientType("agx")) { try AgeRecipient(s) }
    }

    @Test(arguments: [0, 31, 33, 64])
    func rejectsWrongLength(_ length: Int) {
        let s = Bech32.encode(hrp: "age", data: [UInt8](repeating: 9, count: length))
        #expect(throws: AgeError.invalidRecipient(.wrongKeyLength)) { try AgeRecipient(s) }
    }

    @Test(arguments: [
        // Low-order points on Curve25519 (little-endian u-coordinates).
        [UInt8](repeating: 0, count: 32),
        [1] + [UInt8](repeating: 0, count: 31),
        [0xe0, 0xeb, 0x7a, 0x7c, 0x3b, 0x41, 0xb8, 0xae, 0x16, 0x56, 0xe3, 0xfa, 0xf1, 0x9f, 0xc4, 0x6a,
         0xda, 0x09, 0x8d, 0xeb, 0x9c, 0x32, 0xb1, 0xfd, 0x86, 0x62, 0x05, 0x16, 0x5f, 0x49, 0xb8, 0x00],
    ])
    func rejectsLowOrderPoints(_ point: [UInt8]) {
        let s = Bech32.encode(hrp: "age", data: point)
        #expect(throws: AgeError.invalidRecipient(.lowOrderPoint)) { try AgeRecipient(s) }
    }

    @Test func fingerprint() throws {
        // printf '%s' age16kknlx... | shasum -a 256 | cut -c1-20
        let r = try AgeRecipient(fixtureRecipients[0])
        #expect(r.fingerprint == "e949 c50c 3ee6 903b 653c")
        #expect(try AgeRecipient(fixtureRecipients[0].uppercased()).fingerprint == r.fingerprint)
    }
}
