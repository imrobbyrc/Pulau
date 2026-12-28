import Combine
import Foundation

/// Antigravity quota polling. The `agy` CLI owns the Google OAuth credential;
/// this store only polls its `/usage` output every 5 minutes.
@MainActor
final class AGYUsageStore: UsagePollingStore {
    init() {
        super.init(provider: AGYUsageProvider())
        Task { [weak self] in await self?.loadConfiguration() }
    }
}
