import AgeEncrypt
import Foundation
import Security

/// Persists the configured age recipients (public keys) in the Keychain.
///
/// Recipients are not secret, but the Keychain with
/// `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly` keeps them out of
/// backups and off other devices, and makes casual tampering harder than a
/// plist would.
struct RecipientStore: Sendable {
    enum StoreError: Error {
        case keychain(OSStatus)
        case corrupt
    }

    let service: String
    private let account = "recipients"

    init(service: String = "ecam.recipients") {
        self.service = service
    }

    func load() throws -> [AgeRecipient] {
        var query = baseQuery
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne

        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound { return [] }
        guard status == errSecSuccess else { throw StoreError.keychain(status) }
        guard let data = item as? Data,
              let strings = try? JSONDecoder().decode([String].self, from: data)
        else { throw StoreError.corrupt }
        // Every stored string was validated before saving; a failure here means
        // the item was altered, so refuse to use any of it.
        do {
            return try strings.map { try AgeRecipient($0) }
        } catch {
            throw StoreError.corrupt
        }
    }

    func save(_ recipients: [AgeRecipient]) throws {
        let data = try JSONEncoder().encode(recipients.map(\.string))
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
        var status = SecItemUpdate(baseQuery as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            let add = baseQuery.merging(attributes) { $1 }
            status = SecItemAdd(add as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw StoreError.keychain(status) }
    }

    func clear() throws {
        let status = SecItemDelete(baseQuery as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw StoreError.keychain(status)
        }
    }

    private var baseQuery: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrSynchronizable as String: false,
        ]
    }
}
