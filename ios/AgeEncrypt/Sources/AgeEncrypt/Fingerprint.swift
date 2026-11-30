import CryptoKit
import Foundation

/// Recipient fingerprint, shared by the iOS app and the desktop CLI:
///
///     hex(SHA-256(lowercase recipient string))[0:20], in 5 groups of 4
///
/// e.g. `3f9a 0c12 77be 91d4 e605`. 80 bits is ample for a visual comparison
/// to detect a substituted key.
enum Fingerprint {
    static func compute(_ recipient: String) -> String {
        let digest = SHA256.hash(data: Data(recipient.lowercased().utf8))
        let hex = digest.prefix(10).map { String(format: "%02x", $0) }.joined()
        var groups = [String]()
        var index = hex.startIndex
        while index < hex.endIndex {
            let next = hex.index(index, offsetBy: 4)
            groups.append(String(hex[index..<next]))
            index = next
        }
        return groups.joined(separator: " ")
    }
}
