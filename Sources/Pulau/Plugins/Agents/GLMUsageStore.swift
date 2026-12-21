import Combine
import Foundation

/// GLM's API key and the shared quota polling.
@MainActor
final class GLMUsageStore: UsagePollingStore {
    private let zai: ZAIUsageProvider

    init() {
        let provider = ZAIUsageProvider()
        zai = provider
        super.init(provider: provider)
        Task { [weak self] in await self?.loadConfiguration() }
    }

    func setKey(_ value: String) {
        let key = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return }
        stopPolling()
        Task { [weak self] in
            guard let self else { return }
            do {
                try await zai.setKey(key)
                await credentialDidChange()
            } catch {
                reportFailure("Unable to save GLM key in Keychain.")
            }
        }
    }

    func removeKey() {
        forgetCredentials()
        Task { [weak self] in
            guard let self else { return }
            do {
                try await zai.removeKey()
                await credentialDidChange()
            } catch {
                reportFailure("Unable to remove GLM key from Keychain.")
            }
        }
    }
}
