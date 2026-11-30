import CryptoKit
import Foundation

/// An age recipient (public key) that files can be encrypted to.
///
/// Construct from the bech32 string, e.g. as scanned from the desktop QR code:
///
///     let recipient = try AgeRecipient("age1...")
///
/// Supported types: X25519 (`age1...`). New types (e.g. hybrid post-quantum)
/// are added as new `RecipientType` conformers selected by HRP in `init`.
public struct AgeRecipient: Sendable, Hashable, CustomStringConvertible {
    /// Canonical (lowercase, trimmed) recipient string.
    public let string: String

    let type: any RecipientType

    /// Parses and validates a recipient string. Surrounding ASCII whitespace
    /// is ignored; either all-lowercase or all-uppercase is accepted.
    public init(_ string: String) throws(AgeError) {
        let trimmed = Self.trimASCIIWhitespace(string)
        let hrp: String
        let data: [UInt8]
        do {
            (hrp, data) = try Bech32.decode(trimmed)
        } catch {
            throw .invalidRecipient(.malformedEncoding)
        }

        switch hrp {
        case "age":
            type = try X25519RecipientType(publicKey: data)
        default:
            throw .unsupportedRecipientType(hrp)
        }
        self.string = trimmed.lowercased()
    }

    /// Trims ASCII whitespace (space, \t, \n, \v, \f, \r) only. Foundation's
    /// `.whitespacesAndNewlines` also strips invisible Unicode characters such
    /// as U+200B ZERO WIDTH SPACE, which would let a key with hidden characters
    /// be accepted. Recipients are pure ASCII, so anything else must reject.
    static func trimASCIIWhitespace(_ s: String) -> String {
        let isSpace: (UInt8) -> Bool = { $0 == 0x20 || (0x09...0x0D).contains($0) }
        let bytes = Array(s.utf8)
        guard let start = bytes.firstIndex(where: { !isSpace($0) }),
              let end = bytes.lastIndex(where: { !isSpace($0) })
        else { return "" }
        return String(decoding: bytes[start...end], as: UTF8.self)
    }

    /// Short fingerprint for visual verification across devices.
    /// See `Fingerprint` for the definition.
    public var fingerprint: String {
        Fingerprint.compute(string)
    }

    public var description: String { string }

    public static func == (lhs: AgeRecipient, rhs: AgeRecipient) -> Bool {
        lhs.string == rhs.string
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(string)
    }
}

/// A recipient type: knows how to wrap a file key into a header stanza.
protocol RecipientType: Sendable {
    func wrap<R: RandomSource>(fileKey: [UInt8], rng: inout R) throws -> Stanza
}

/// The native age X25519 recipient type.
struct X25519RecipientType: RecipientType {
    static let label = Data("age-encryption.org/v1/X25519".utf8)

    let publicKey: [UInt8]

    init(publicKey: [UInt8]) throws(AgeError) {
        guard publicKey.count == 32 else { throw .invalidRecipient(.wrongKeyLength) }
        let key: Curve25519.KeyAgreement.PublicKey
        do {
            key = try Curve25519.KeyAgreement.PublicKey(rawRepresentation: publicKey)
        } catch {
            throw .invalidRecipient(.wrongKeyLength)
        }
        // A low-order point yields an all-zero shared secret for every (clamped)
        // scalar, so one trial agreement with a throwaway key detects it at parse
        // time, before the user is told the key was accepted. CryptoKit currently
        // throws for these points itself; the explicit all-zero check keeps the
        // rejection independent of that behavior.
        let probe = Curve25519.KeyAgreement.PrivateKey()
        guard let shared = try? probe.sharedSecretFromKeyAgreement(with: key),
              !shared.withUnsafeBytes({ $0.allSatisfy { $0 == 0 } })
        else {
            throw .invalidRecipient(.lowOrderPoint)
        }
        self.publicKey = publicKey
    }

    func wrap<R: RandomSource>(fileKey: [UInt8], rng: inout R) throws -> Stanza {
        var ephemeralSecret = try rng.bytes(32)
        defer { wipe(&ephemeralSecret) }

        let ephemeral = try Curve25519.KeyAgreement.PrivateKey(rawRepresentation: ephemeralSecret)
        let share = [UInt8](ephemeral.publicKey.rawRepresentation)
        let theirs = try Curve25519.KeyAgreement.PublicKey(rawRepresentation: publicKey)

        let shared: SharedSecret
        do {
            shared = try ephemeral.sharedSecretFromKeyAgreement(with: theirs)
        } catch {
            throw AgeError.invalidRecipient(.lowOrderPoint)
        }
        guard !shared.withUnsafeBytes({ $0.allSatisfy { $0 == 0 } }) else {
            throw AgeError.invalidRecipient(.lowOrderPoint)
        }

        let wrapKey = shared.hkdfDerivedSymmetricKey(
            using: SHA256.self,
            salt: share + publicKey,
            sharedInfo: Self.label,
            outputByteCount: 32
        )
        let box = try ChaChaPoly.seal(
            fileKey,
            using: wrapKey,
            nonce: ChaChaPoly.Nonce(data: [UInt8](repeating: 0, count: 12))
        )
        return Stanza(
            type: "X25519",
            args: [base64NoPad(share)],
            body: [UInt8](box.ciphertext) + [UInt8](box.tag)
        )
    }
}
