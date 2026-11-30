import CryptoKit
import Foundation

/// Encrypt-only implementation of the age v1 format (https://age-encryption.org/v1).
///
/// Output is a standard binary age file: decryptable with `age -d` or any
/// conforming implementation. This module never decrypts or parses ciphertext.
public enum Age {
    static let version = "age-encryption.org/v1"
    static let chunkSize = 64 * 1024

    /// Encrypts `plaintext` to every recipient in `recipients`.
    ///
    /// The whole file is produced in memory. That suits photos (a few MB). The
    /// caller is responsible for the lifetime of `plaintext`.
    public static func encrypt(_ plaintext: Data, to recipients: [AgeRecipient]) throws -> Data {
        var rng = SystemRandomSource()
        return try encrypt(plaintext, to: recipients, using: &rng)
    }

    /// Encryption with an explicit randomness source. Visible only within this
    /// Swift package, for known-answer tests.
    package static func encrypt<R: RandomSource>(
        _ plaintext: Data, to recipients: [AgeRecipient], using rng: inout R
    ) throws -> Data {
        guard !recipients.isEmpty else { throw AgeError.noRecipients }

        var fileKey = try rng.bytes(16)
        defer { wipe(&fileKey) }

        // Header: version line, one stanza per recipient, then the MAC line.
        // The MAC covers everything up to and including "---".
        var header = version + "\n"
        for recipient in recipients {
            header += try recipient.type.wrap(fileKey: fileKey, rng: &rng).encoded()
        }
        header += "---"

        let macKey = hkdf(fileKey, salt: [], info: "header")
        let mac = HMAC<SHA256>.authenticationCode(for: Data(header.utf8), using: macKey)
        header += " " + base64NoPad(Data(mac)) + "\n"

        // Payload: 16-byte nonce, then the STREAM-encrypted plaintext.
        let nonce = try rng.bytes(16)
        let payloadKey = hkdf(fileKey, salt: nonce, info: "payload")

        let chunkCount = max(1, (plaintext.count + chunkSize - 1) / chunkSize)
        var out = Data(capacity: header.utf8.count + 16 + plaintext.count + chunkCount * 16)
        out.append(contentsOf: header.utf8)
        out.append(contentsOf: nonce)
        try streamSeal(plaintext, key: payloadKey, chunkCount: chunkCount, into: &out)
        return out
    }

    /// STREAM construction: ChaCha20-Poly1305 over 64 KiB chunks. Each nonce is
    /// an 11-byte big-endian chunk counter followed by a flag byte, 0x01 for
    /// the last chunk and 0x00 otherwise. The last chunk is empty only when the
    /// whole plaintext is empty.
    private static func streamSeal(
        _ plaintext: Data, key: SymmetricKey, chunkCount: Int, into out: inout Data
    ) throws {
        var nonce = [UInt8](repeating: 0, count: 12)
        for i in 0..<chunkCount {
            var counter = UInt64(i)
            for j in 0..<8 {
                nonce[10 - j] = UInt8(truncatingIfNeeded: counter)
                counter >>= 8
            }
            nonce[11] = (i == chunkCount - 1) ? 0x01 : 0x00

            let start = plaintext.startIndex + i * chunkSize
            let end = min(start + chunkSize, plaintext.endIndex)
            let box = try ChaChaPoly.seal(
                plaintext[start..<end], using: key, nonce: ChaChaPoly.Nonce(data: nonce)
            )
            out.append(box.ciphertext)
            out.append(box.tag)
        }
    }

    private static func hkdf(_ ikm: [UInt8], salt: [UInt8], info: String) -> SymmetricKey {
        HKDF<SHA256>.deriveKey(
            inputKeyMaterial: SymmetricKey(data: ikm),
            salt: salt,
            info: Data(info.utf8),
            outputByteCount: 32
        )
    }
}
