/// Errors thrown by AgeEncrypt.
public enum AgeError: Error, Equatable, Sendable {
    /// `encrypt` was called with an empty recipient list.
    case noRecipients

    /// The string is not a valid age recipient.
    case invalidRecipient(InvalidRecipientReason)

    /// The string is valid bech32, but not a recipient type this library supports.
    /// The associated value is the bech32 human-readable part.
    case unsupportedRecipientType(String)

    /// The system random number generator failed.
    case randomGenerationFailed
}

public enum InvalidRecipientReason: Equatable, Sendable {
    /// Not valid bech32 (bad characters, mixed case, bad checksum, ...).
    case malformedEncoding
    /// The decoded key has the wrong length for its type.
    case wrongKeyLength
    /// The X25519 public key is a low-order point and would yield an all-zero shared secret.
    case lowOrderPoint
}
