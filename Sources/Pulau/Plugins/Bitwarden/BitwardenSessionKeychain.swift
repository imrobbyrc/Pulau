import Foundation
import Security

/// Stores the `bw` session key in the login Keychain so the vault stays
/// unlocked across Pulau relaunches until the auto-lock timer or an explicit
/// lock discards it. Same generic-password pattern as CodexTokenKeychain.
struct BitwardenSessionKeychain: Sendable {
    private let service = "com.robby.Pulau.bitwarden"
    private let account = "bw-session"

    func save(_ sessionKey: String) throws {
        let data = Data(sessionKey.utf8)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        let update: [String: Any] = [kSecValueData as String: data]
        let status = SecItemUpdate(query as CFDictionary, update as CFDictionary)
        if status == errSecItemNotFound {
            var item = query
            item[kSecValueData as String] = data
            item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            let added = SecItemAdd(item as CFDictionary, nil)
            guard added == errSecSuccess else { throw BitwardenKeychainError.status(added) }
        } else if status != errSecSuccess {
            throw BitwardenKeychainError.status(status)
        }
    }

    func load() throws -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw BitwardenKeychainError.status(status) }
        guard let data = result as? Data,
              let key = String(data: data, encoding: .utf8), !key.isEmpty else {
            throw BitwardenKeychainError.invalidData
        }
        return key
    }

    func delete() throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw BitwardenKeychainError.status(status)
        }
    }
}

enum BitwardenKeychainError: Error {
    case status(OSStatus)
    case invalidData
}
