import Combine
import Foundation

/// Codex's browser sign-in and the shared quota polling.
@MainActor
final class CodexUsageStore: UsagePollingStore {
    enum SignInState { case signedOut, signingIn, signedIn, failed }

    @Published private(set) var signInState: SignInState = .signedOut

    private let codex: CodexUsageProvider
    private var signInTask: Task<Void, Never>?

    init() {
        let provider = CodexUsageProvider()
        codex = provider
        super.init(provider: provider)
        Task { [weak self] in await self?.loadConfiguration() }
    }

    override func loadConfiguration() async {
        do {
            let configured = try await codex.hasCredential()
            applyConfiguration(configured)
            signInState = configured ? .signedIn : .signedOut
            if configured { startPolling() }
        } catch {
            applyConfiguration(false)
            signInState = .failed
            reportFailure("Codex: unable to read Keychain.")
        }
    }

    func signIn() {
        guard signInState != .signingIn else { return }
        signInTask?.cancel()
        signInState = .signingIn
        reportFailure(nil)
        signInTask = Task { [weak self] in
            guard let self else { return }
            do {
                try await codex.signIn()
                guard !Task.isCancelled else { return }
                signInState = .signedIn
                await credentialDidChange()
            } catch {
                guard !Task.isCancelled else { return }
                signInState = .failed
                reportFailure("Codex: sign-in failed.")
            }
        }
    }

    func signOut() {
        signInTask?.cancel()
        signInTask = nil
        signInState = .signedOut
        forgetCredentials()
        Task { [weak self] in
            guard let self else { return }
            do {
                try await codex.signOut()
                await credentialDidChange()
            } catch {
                reportFailure("Codex: unable to remove credentials.")
            }
        }
    }
}
