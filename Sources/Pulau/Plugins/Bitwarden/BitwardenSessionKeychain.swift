import Foundation
import LocalAuthentication
import Security

/// Stores the `bw` session key in the login Keychain so the vault stays
/// unlocked across Pulau relaunches until the auto-lock timer or an explicit
/// lock discards it. Same generic-password pattern as CodexTokenKeychain.
///
/// Optionally also stores the master password itself under a biometric access
/// control (`.userPresence`): reading it requires a successful LocalAuthentication
/// evaluation, which is what powers Touch ID unlock.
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
        try read(account: sessionAccount, context: nil)
    }

    // MARK: - Master password (biometry-protected)

    /// Saves the master password so Touch ID can later release it. The item
    /// is device-only and requires user presence (biometry or passcode).
    func saveMasterPassword(_ password: String) throws {
        var accessError: Unmanaged<CFError>?
        guard let access = SecAccessControlCreateWithFlags(
            nil,
            kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
            .userPresence,
            &accessError
        ) else {
            throw BitwardenKeychainError.accessControl(accessError?.takeRetainedValue())
        }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: masterAccount,
        ]
        SecItemDelete(query as CFDictionary)
        var item = query
        item[kSecAttrAccessControl as String] = access
        item[kSecValueData as String] = Data(password.utf8)
        let status = SecItemAdd(item as CFDictionary, nil)
        guard status == errSecSuccess else { throw BitwardenKeychainError.status(status) }
    }

    /// Reads the stored master password. Pass the LAContext that already
    /// completed a successful biometric evaluation so no second prompt shows.
    func loadMasterPassword(context: LAContext?) throws -> String {
        guard let value = try read(account: masterAccount, context: context), !value.isEmpty else {
            throw BitwardenKeychainError.invalidData
        }
        return value
    }

    /// Whether a biometry-protected master password exists, without
    /// triggering the biometry prompt (attribute-only query, UI skipped).
    func hasMasterPassword() -> Bool {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: masterAccount,
            kSecReturnAttributes as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
            kSecUseAuthenticationUI as String: kSecUseAuthenticationUISkip,
        ]
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        return status == errSecSuccess || status == errSecInteractionNotAllowed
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

    /// Discards only the CLI session key; the biometry-protected master
    /// password survives an auto-lock or manual lock so Touch ID still works.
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

    private func read(account: String, context: LAContext?) throws -> String? {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        if let context { query[kSecUseAuthenticationContext as String] = context }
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
