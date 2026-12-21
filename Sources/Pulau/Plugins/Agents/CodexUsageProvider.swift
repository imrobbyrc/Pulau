import Foundation

/// Codex quota behind ``UsageProvider``: the OAuth credential in the Keychain
/// and one request to the usage endpoint.
struct CodexUsageProvider: UsageProvider {
    let id = UsageProviderID.codex
    let displayName = "Codex"

    private let auth = CodexAuth()
    private let client = CodexUsageClient()

    func hasCredential() async throws -> Bool {
        try await auth.hasCredentials()
    }

    func signIn() async throws { try await auth.signIn() }

    func signOut() async throws { try await auth.signOut() }

    func fetchReading() async throws -> UsageReading {
        do {
            let usage = try await client.usage(auth: auth)
            return UsageReading(
                primary: usage.primary.map(UsageWindow.init),
                secondary: usage.secondary.map(UsageWindow.init),
                planName: usage.planName
            )
        } catch let http as CodexUsageClient.HTTPError {
            throw UsageFailure(message: "Codex: unavailable; retrying.", retryAfter: http.retryAfter)
        }
    }
}

private extension UsageWindow {
    init(_ window: CodexUsageMapper.Window) {
        self.init(remainingPercent: window.remainingPercent, resetAt: window.resetAt)
    }
}
