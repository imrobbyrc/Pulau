import Combine
import Foundation

/// Claude Code's OAuth token and the shared quota polling. There is no
/// sign-in surface here: the token comes from `claude` itself (env var or
/// `~/.claude/.credentials.json`), refreshed by the CLI when it runs.
@MainActor
final class ClaudeUsageStore: UsagePollingStore {
    init() {
        super.init(provider: ClaudeUsageProvider())
        Task { [weak self] in await self?.loadConfiguration() }
    }
}
