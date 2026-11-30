import Testing
@testable import AgeEncrypt

/// Randomized property tests for the recipient parser, the only code on the
/// phone that handles untrusted input (scanned QR codes).
///
/// Swift traps on out-of-bounds access and integer overflow, so any such bug
/// crashes the test run. These run on every `swift test`. Deeper differential
/// fuzzing against the reference Go implementation is in Interop/fuzzparse.go
/// (`Scripts/interop.sh fuzz-parse`).
struct ParserPropertyTests {
    /// SplitMix64: small, fast, deterministic. Fixed seeds keep failures reproducible.
    struct Rng {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9e37_79b9_7f4a_7c15
            var z = state
            z = (z ^ (z >> 30)) &* 0xbf58_476d_1ce4_e5b9
            z = (z ^ (z >> 27)) &* 0x94d0_49bb_1331_11eb
            return z ^ (z >> 31)
        }
        mutating func int(_ bound: Int) -> Int { Int(next() % UInt64(bound)) }
        mutating func bytes(_ n: Int) -> [UInt8] { (0..<n).map { _ in UInt8(truncatingIfNeeded: next()) } }
    }

    static let alphabet: [Character] = Array("qpzry9x8gf2tvdw0s3jn54khce6mua7lQPZRY9X8GF2TVDW0S3JN54KHCE6MUA7L1bBiIoO!~ \t\n-_") + ["é", "０", "\u{FFFD}", "😀", "\u{0}"]

    static func mutate(_ s: String, _ rng: inout Rng) -> String {
        var chars = Array(s)
        guard !chars.isEmpty else { return String(alphabet[rng.int(alphabet.count)]) }
        let i = rng.int(chars.count)
        switch rng.int(6) {
        case 0: chars[i] = alphabet[rng.int(alphabet.count)]
        case 1: chars.remove(at: i)
        case 2: chars.insert(alphabet[rng.int(alphabet.count)], at: i)
        case 3: chars = Array(chars[..<i])
        case 4: chars += chars[i...]
        default: return s.uppercased()
        }
        return String(chars)
    }

    /// Invariants that must hold for every accepted recipient.
    static func checkAccepted(_ r: AgeRecipient, input: String) {
        #expect(r.string == r.string.lowercased())
        #expect(r.string.hasPrefix("age1"))
        #expect(r.string == AgeRecipient.trimASCIIWhitespace(input).lowercased())
        #expect((try? AgeRecipient(r.string)) == r, "canonical form must re-parse to itself")
        #expect(r.fingerprint.count == 24)
    }

    @Test(arguments: [1, 2, 3, 4] as [UInt64])
    func mutatedRecipients(seed: UInt64) {
        var rng = Rng(state: seed)
        let valid = fixtureRecipients + (0..<6).map { _ in Bech32.encode(hrp: "age", data: rng.bytes(32)) }
        for _ in 0..<10_000 {
            var s = valid[rng.int(valid.count)]
            for _ in 0..<(1 + rng.int(3)) {
                s = Self.mutate(s, &rng)
            }
            if let r = try? AgeRecipient(s) {
                Self.checkAccepted(r, input: s)
            }
        }
    }

    @Test(arguments: [5, 6] as [UInt64])
    func validChecksumArbitraryPayloads(seed: UInt64) {
        // Inputs that pass the checksum, so they reach HRP, length, padding, and
        // point validation rather than stopping at the checksum.
        var rng = Rng(state: seed)
        let hrps = ["age", "ag", "agex", "age1pq", "a", "x", "age-secret-key-", "a1b"]
        for _ in 0..<10_000 {
            let hrp = hrps[rng.int(hrps.count)]
            let data = rng.bytes(rng.int(80))
            let s = Bech32.encode(hrp: hrp, data: data)
            let result = Result { try AgeRecipient(s) }
            if hrp == "age" && data.count == 32 {
                // Only low-order points may be rejected here.
                if case .failure(let error) = result {
                    #expect(error as? AgeError == .invalidRecipient(.lowOrderPoint))
                }
            } else {
                #expect(throws: (any Error).self) { try result.get() }
            }
            if case .success(let r) = result { Self.checkAccepted(r, input: s) }
        }
    }

    @Test func bech32RoundTrip() throws {
        var rng = Rng(state: 7)
        for _ in 0..<5_000 {
            // HRPs may contain any printable ASCII, including '1' (the separator
            // is the last '1'), but must be lowercase for encode().
            let hrpLength = 1 + rng.int(10)
            let hrp = String((0..<hrpLength).map { _ in
                var c = UInt8(33 + rng.int(94))
                if c >= 65 && c <= 90 { c += 32 }
                return Character(Unicode.Scalar(c))
            })
            let data = rng.bytes(rng.int(300))
            let (decodedHRP, decoded) = try Bech32.decode(Bech32.encode(hrp: hrp, data: data))
            #expect(decodedHRP == hrp)
            #expect(decoded == data)
        }
    }

    @Test func arbitraryStringsNeverCrash() {
        var rng = Rng(state: 8)
        for _ in 0..<20_000 {
            let length = rng.int(120)
            let s = String((0..<length).map { _ in Self.alphabet[rng.int(Self.alphabet.count)] })
            _ = try? AgeRecipient(s)
            _ = try? Bech32.decodeRaw(s)
        }
    }
}
