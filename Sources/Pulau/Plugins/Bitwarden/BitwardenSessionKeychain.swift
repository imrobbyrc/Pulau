import Foundation
import Security

/// Stores the `bw` session key in the login Keychain so the vault stays
/// unlocked across Pulau relaunches until the auto-lock timer or an explicit
/// lock discards it. Same generic-password pattern as CodexTokenKeychain.
///
/// Optionally also stores the master password itself in a device-only
/// (`ThisDeviceOnly`, unlocked-only) Keychain item. The item is readable only
/// by Pulau without a Keychain approval prompt, and Pulau requires a successful
/// Touch ID evaluation (BitwardenBiometry) before reading or using it.
/// Note: a `.userPresence` SecAccessControl cannot be used here — on macOS it
/// needs a `keychain-access-groups` entitlement, which an Apple Development
/// signed app without a provisioning profile does not have (`errSecMissingEntitlement`).
struct BitwardenSessionKeychain: Sendable {
    private let service = "com.robby.Pulau.bitwarden"
    private let sessionAccount = "bw-session"
    private let masterAccount = "bw-master"

    // MARK: - Session key

    func save(_ sessionKey: String) throws {
        let data = Data(sessionKey.utf8)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: sessionAccount,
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
        try read(account: sessionAccount)
    }

    // MARK: - Master password (Touch ID-gated)

    /// Saves the master password so Touch ID can later release it. The item is
    /// device-only and readable only while the Mac is unlocked. The biometry
    /// gate is procedural (callers run `BitwardenBiometry.authenticate` first);
    /// hardware-enforced `SecAccessControl(.biometryCurrentSet)` needs a
    /// keychain-access-groups entitlement this app's signing lacks (verified:
    /// SecItemAdd fails with errSecMissingEntitlement -34018).
    func saveMasterPassword(_ password: String) throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: masterAccount,
        ]
        SecItemDelete(query as CFDictionary)
        var item = query
        item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        item[kSecValueData as String] = Data(password.utf8)
        let status = SecItemAdd(item as CFDictionary, nil)
        guard status == errSecSuccess else { throw BitwardenKeychainError.status(status) }
    }

    /// Reads the stored master password. Callers must run
    /// `BitwardenBiometry.authenticate` successfully first.
    func loadMasterPassword() throws -> String {
        guard let value = try read(account: masterAccount), !value.isEmpty else {
            throw BitwardenKeychainError.invalidData
        }
        return value
    }

    /// Whether a stored master password exists, without reading its data.
    func hasMasterPassword() -> Bool {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: masterAccount,
            kSecReturnAttributes as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        return status == errSecSuccess
    }

    func deleteMasterPassword() throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: masterAccount,
        ]
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw BitwardenKeychainError.status(status)
        }
    }

    // MARK: - Shared

    func delete() throws {
        try deleteMasterPassword()
        try deleteSessionKey()
    }

    /// Discards only the CLI session key; the stored master password survives
    /// an auto-lock or manual lock so Touch ID still works.
    func deleteSessionKey() throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: sessionAccount,
        ]
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw BitwardenKeychainError.status(status)
        }
    }

    private func read(account: String) throws -> String? {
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
}

enum BitwardenKeychainError: Error {
    case status(OSStatus)
    case invalidData
    case accessControl(CFError?)
}
