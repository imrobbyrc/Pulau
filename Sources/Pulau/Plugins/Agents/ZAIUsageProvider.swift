import Foundation
import Security

/// Legacy login keychain: data-protection keychain fails with
/// errSecMissingEntitlement (-34018) for this app's signing context.
private actor GLMKeychain {
    private var query: [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: "com.robby.Pulau.glm",
         kSecAttrAccount: "api-key"]
    }
    func load() throws -> String? {
        var q = query
        q[kSecReturnData] = true
        q[kSecMatchLimit] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data, let key = String(data: data, encoding: .utf8) else {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(status))
        }
        return key
    }
    func save(_ key: String) throws {
        var q = query
        let data = Data(key.utf8)
        q[kSecValueData] = data
        q[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        var status = SecItemAdd(q as CFDictionary, nil)
        if status == errSecDuplicateItem {
            status = SecItemUpdate(query as CFDictionary, [kSecValueData: data] as CFDictionary)
        }
        guard status == errSecSuccess else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
    }
    func remove() throws {
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(status))
        }
    }
}

/// GLM quota behind ``UsageProvider``: an API key in the Keychain, then two
/// requests (quota, then the plan name, which may fail on its own).
struct ZAIUsageProvider: UsageProvider {
    let id = UsageProviderID.glm
    let displayName = "GLM"

    private let keychain = GLMKeychain()
    private let client = ZAIUsageClient()

    func hasCredential() async throws -> Bool {
        try await keychain.load() != nil
    }

    func setKey(_ value: String) async throws {
        try await keychain.save(value)
    }

    func removeKey() async throws {
        try await keychain.remove()
    }

    func fetchReading() async throws -> UsageReading {
        guard let key = try await keychain.load() else {
            throw UsageFailure(message: "GLM: invalid API key.")
        }
        do {
            let data = try await client.quota(apiKey: key)
            let limits = try ZAIUsageMapper.quota(data)
            guard let session = limits.first(where: { $0.kind == .fiveHour }) else {
                throw UsageFailure(message: "GLM usage unavailable; retrying.")
            }
            var subscription: Data?
            do { subscription = try await client.subscription(apiKey: key) }
            catch let http as ZAIUsageClient.HTTPError where http.status == 429 { throw http }
            catch { subscription = nil }
            return UsageReading(
                primary: UsageWindow(remainingPercent: session.remainingPercent, resetAt: session.resetAt),
                secondary: limits.first(where: { $0.kind == .weekly })
                    .map { UsageWindow(remainingPercent: $0.remainingPercent, resetAt: $0.resetAt) },
                planName: subscription.flatMap(ZAIUsageMapper.planName)
            )
        } catch let http as ZAIUsageClient.HTTPError {
            let message = http.status == 401 || http.status == 403
                ? "GLM: invalid API key."
                : "GLM request failed (HTTP \(http.status))."
            throw UsageFailure(message: message, retryAfter: http.retryAfter)
        } catch let parse as ZAIUsageMapper.ParseError {
            switch parse {
            case .noCodingPlan: throw UsageFailure(message: "No active GLM Coding Plan.")
            case .unauthorized: throw UsageFailure(message: "GLM: invalid API key.")
            case .invalidResponse: throw UsageFailure(message: "GLM usage unavailable; retrying.")
            }
        }
    }
}
