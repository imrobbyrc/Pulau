import Combine
import Foundation

/// Stable identity for a quota provider, so a reading, a threshold baseline,
/// and a quota notification all name the provider the same way.
enum UsageProviderID: String, CaseIterable, Sendable {
    case codex
    case glm
    case claude
    case antigravity

    /// Name used on the island bubble, the expanded usage page, and Settings.
    var displayName: String {
        switch self {
        case .codex: "Codex"
        case .glm: "GLM"
        case .claude: "Claude"
        case .antigravity: "Antigravity"
        }
    }

    /// SVG asset name under Resources/ProviderIcons (falls back to a dashed circle).
    var iconAsset: String {
        switch self {
        case .codex: "codex"
        case .glm: "zai"
        case .claude: "claude"
        case .antigravity: "antigravity"
        }
    }
}

/// One quota window as the island renders it: how much is left and when it refills.
struct UsageWindow: Equatable, Sendable {
    let remainingPercent: Double
    let resetAt: Date?
}

/// A provider's quota normalized across vendors, whatever each calls its windows.
struct UsageReading: Equatable, Sendable {
    var primary: UsageWindow?
    var secondary: UsageWindow?
    var planName: String?
}

/// A failure that is safe to show on the island, with the server's own retry hint.
struct UsageFailure: Error {
    let message: String
    var retryAfter: TimeInterval?
}

/// One vendor's quota behind the shape the island already draws.
///
/// A provider owns its credential, so the polling store never learns how a
/// vendor authenticates: Codex runs an OAuth flow, GLM stores an API key.
protocol UsageProvider: Sendable {
    var id: UsageProviderID { get }
    var displayName: String { get }

    /// Whether a credential is stored. Throws when the credential store itself
    /// cannot be read, which the concrete store reports to the user.
    func hasCredential() async throws -> Bool

    /// One reading. Throws ``UsageFailure`` for anything worth showing.
    func fetchReading() async throws -> UsageReading
}

extension UsageProvider {
    /// A credential store that cannot be read counts as not configured here;
    /// ``UsagePollingStore/loadConfiguration()`` reports the failure itself.
    func isConfigured() async -> Bool { (try? await hasCredential()) ?? false }
}

/// Polling delay after consecutive failures.
enum UsageBackoff {
    /// Healthy polling interval: the quota windows move slower than this.
    static let pollInterval: TimeInterval = 300
    static let maximumDelay: TimeInterval = 3600

    /// Keeps the healthy interval after the first failure, then doubles per
    /// consecutive failure up to an hour, so a broken endpoint or an expired
    /// credential stops costing a request every five minutes.
    static func delay(afterFailures failures: Int) -> TimeInterval {
        guard failures > 0 else { return pollInterval }
        return min(maximumDelay, pollInterval * pow(2, Double(min(failures - 1, 4))))
    }
}

/// Shared polling for every quota provider: one task, a generation guard so a
/// stale refresh cannot publish, exponential backoff that honours the server's
/// `Retry-After`, and the published reading every island surface draws.
///
/// Concrete stores keep their own authentication surface (Codex's browser
/// sign-in, GLM's pasted key) and hand polling to this class.
@MainActor
class UsagePollingStore: ObservableObject {
    let provider: any UsageProvider

    @Published private(set) var isConfigured = false
    @Published private(set) var loading = false
    @Published private(set) var primaryRemaining: Double?
    @Published private(set) var primaryResetAt: Date?
    @Published private(set) var secondaryRemaining: Double?
    @Published private(set) var secondaryResetAt: Date?
    @Published private(set) var planName: String?
    @Published private(set) var error: String?

    /// Called with the primary window's remaining percent on every successful read.
    var onQuotaUpdate: ((Double) -> Void)?
    /// Called when the stored credential changes, so quota alerts start clean.
    var onCredentialsChanged: (() -> Void)?

    nonisolated(unsafe) private var loop: Task<Void, Never>?
    private var generation = UUID()
    private var delay = UsageBackoff.pollInterval
    private var failures = 0
    private var retryNotBefore = Date.distantPast

    init(provider: any UsageProvider) {
        self.provider = provider
    }

    deinit {
        loop?.cancel()
    }

    /// Reads the stored credential at launch and starts polling when there is one.
    func loadConfiguration() async {
        do {
            let configured = try await provider.hasCredential()
            applyConfiguration(configured)
            if configured { startPolling() }
        } catch {
            applyConfiguration(false)
            reportFailure("\(provider.displayName): unable to read Keychain.")
        }
    }

    /// Starts polling when a credential is present. Safe to call repeatedly.
    func startPolling() {
        guard isConfigured else { return }
        restart()
    }

    func stopPolling() {
        loop?.cancel()
        loop = nil
        generation = UUID()
        loading = false
    }

    /// Re-reads the stored credential after a sign-in, sign-out, or key change,
    /// dropping the old reading so the island never shows one account's quota
    /// under another's name.
    func credentialDidChange() async {
        stopPolling()
        clearReading()
        resetBackoff()
        applyConfiguration(await provider.isConfigured())
        onCredentialsChanged?()
        startPolling()
    }

    /// Forgets the credential immediately: stops polling and drops the reading
    /// before the Keychain removal completes.
    func forgetCredentials() {
        stopPolling()
        clearReading()
        applyConfiguration(false)
    }

    func refreshNow() {
        guard isConfigured else { return }
        restart()
    }

    /// One refresh without scheduling, so tests need no timers.
    func refresh() async {
        let id = generation
        loading = true
        defer { if generation == id { loading = false } }
        do {
            let reading = try await provider.fetchReading()
            guard !Task.isCancelled, generation == id else { return }
            apply(reading)
            reportFailure(nil)
            resetBackoff()
            if let remaining = reading.primary?.remainingPercent { onQuotaUpdate?(remaining) }
        } catch {
            guard !Task.isCancelled, generation == id else { return }
            if let failure = error as? UsageFailure {
                reportFailure(failure.message)
                if let retry = failure.retryAfter { retryNotBefore = Date().addingTimeInterval(retry) }
            } else {
                reportFailure("\(provider.displayName): unavailable; retrying.")
            }
            failures += 1
            delay = UsageBackoff.delay(afterFailures: failures)
        }
    }

    // MARK: - Subclass hooks

    /// Records the credential state without touching the reading.
    func applyConfiguration(_ configured: Bool) {
        isConfigured = configured
    }

    /// Shows a message on the island, or clears it with `nil`.
    func reportFailure(_ message: String?) {
        error = message
    }

    // MARK: - Private

    private func restart() {
        loop?.cancel()
        let id = UUID()
        generation = id
        loop = Task { [weak self] in
            while !Task.isCancelled {
                guard let wait = self?.retryWait(for: id) else { return }
                if wait > 0 {
                    do { try await Task.sleep(for: .seconds(wait)) } catch { return }
                }
                guard !Task.isCancelled else { return }
                if await self?.runPollingRefresh(for: id) != true { return }
                guard !Task.isCancelled, let nextDelay = self?.nextPollDelay(for: id) else { return }
                do { try await Task.sleep(for: .seconds(nextDelay)) } catch { return }
            }
        }
    }

    private func retryWait(for id: UUID) -> TimeInterval? {
        guard generation == id else { return nil }
        return retryNotBefore.timeIntervalSinceNow
    }

    private func runPollingRefresh(for id: UUID) async -> Bool {
        guard generation == id else { return false }
        await refresh()
        return generation == id
    }

    private func nextPollDelay(for id: UUID) -> TimeInterval? {
        guard generation == id else { return nil }
        return delay
    }

    private func apply(_ reading: UsageReading) {
        primaryRemaining = reading.primary?.remainingPercent
        primaryResetAt = reading.primary?.resetAt
        secondaryRemaining = reading.secondary?.remainingPercent
        secondaryResetAt = reading.secondary?.resetAt
        planName = reading.planName
    }

    private func clearReading() {
        primaryRemaining = nil
        primaryResetAt = nil
        secondaryRemaining = nil
        secondaryResetAt = nil
        planName = nil
        error = nil
    }

    private func resetBackoff() {
        delay = UsageBackoff.pollInterval
        failures = 0
        retryNotBefore = .distantPast
    }
}
