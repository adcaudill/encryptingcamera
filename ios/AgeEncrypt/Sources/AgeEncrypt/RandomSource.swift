import Foundation
import Security

/// Source of randomness for encryption.
///
/// `package` access so the test-support target can supply a deterministic
/// implementation for known-answer tests. Code outside this Swift package (the
/// iOS app) can only reach the public API, which always uses the system RNG.
package protocol RandomSource {
    mutating func bytes(_ count: Int) throws -> [UInt8]
}

/// Cryptographically secure randomness from the OS (`SecRandomCopyBytes`).
package struct SystemRandomSource: RandomSource {
    package init() {}

    package mutating func bytes(_ count: Int) throws -> [UInt8] {
        var buffer = [UInt8](repeating: 0, count: count)
        let status = buffer.withUnsafeMutableBytes { raw in
            SecRandomCopyBytes(kSecRandomDefault, count, raw.baseAddress!)
        }
        guard status == errSecSuccess else { throw AgeError.randomGenerationFailed }
        return buffer
    }
}

/// Best-effort zeroing of a buffer holding key material.
@inline(never)
func wipe(_ bytes: inout [UInt8]) {
    bytes.withUnsafeMutableBytes { raw in
        guard let base = raw.baseAddress, raw.count > 0 else { return }
        _ = memset_s(base, raw.count, 0, raw.count)
    }
}
