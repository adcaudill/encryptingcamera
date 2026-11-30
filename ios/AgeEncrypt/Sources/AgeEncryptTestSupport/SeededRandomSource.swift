import AgeEncrypt
import CryptoKit
import Foundation

/// Deterministic byte stream for known-answer tests: SHA-256(seed ‖ counter_be64)
/// blocks, concatenated. NOT secure randomness; never use outside tests.
package struct SeededRandomSource: RandomSource {
    private let seed: [UInt8]
    private var counter: UInt64 = 0
    private var buffer: [UInt8] = []

    package init(seed: [UInt8]) {
        self.seed = seed
    }

    package init?(hexSeed: String) {
        guard let bytes = [UInt8](hex: hexSeed) else { return nil }
        self.init(seed: bytes)
    }

    package mutating func bytes(_ count: Int) throws -> [UInt8] {
        while buffer.count < count {
            var block = seed
            withUnsafeBytes(of: counter.bigEndian) { block.append(contentsOf: $0) }
            buffer.append(contentsOf: SHA256.hash(data: block))
            counter += 1
        }
        let out = Array(buffer.prefix(count))
        buffer.removeFirst(count)
        return out
    }
}

extension [UInt8] {
    package init?(hex: String) {
        let chars = Array(hex.utf8)
        guard chars.count % 2 == 0 else { return nil }
        var out = [UInt8]()
        out.reserveCapacity(chars.count / 2)
        for i in stride(from: 0, to: chars.count, by: 2) {
            guard let byte = UInt8(String(decoding: chars[i...(i + 1)], as: UTF8.self), radix: 16)
            else { return nil }
            out.append(byte)
        }
        self = out
    }
}
