import SwiftUI

/// Codex and GLM usage account configuration and live quota readouts.
struct UsageSettingsPane: View {
    @ObservedObject var codex: CodexUsageStore
    @ObservedObject var glm: GLMUsageStore
    @ObservedObject var claude: ClaudeUsageStore
    @ObservedObject var antigravity: AGYUsageStore
    @State private var glmAPIKey = ""

    var body: some View {
        Form {
            codexSection
            glmSection
            claudeSection
            antigravitySection
        }
        .formStyle(.grouped)
    }

    // MARK: - Codex

    private var codexSection: some View {
        Section {
            LabeledContent("Status") {
                SettingsStatusIndicator(text: codexStatusText, color: codexStatusColor)
            }

            if codex.isConfigured {
                QuotaWindowRow(
                    title: "5-hour remaining",
                    remaining: codex.primaryRemaining,
                    resetAt: codex.primaryResetAt,
                    loading: codex.loading
                )

                if let weekly = codex.secondaryRemaining {
                    QuotaWindowRow(
                        title: "Weekly remaining",
                        remaining: weekly,
                        resetAt: codex.secondaryResetAt,
                        loading: false
                    )
                }
            }

            if let error = codex.error, !error.isEmpty {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(codex.signInState == .failed ? .red : .orange)
            }

            HStack {
                if codex.isConfigured {
                    Button("Refresh") {
                        codex.refreshNow()
                    }
                    .disabled(codex.loading)

                    Button("Sign Out", role: .destructive) {
                        codex.signOut()
                    }
                } else {
                    Button(codex.signInState == .signingIn ? "Signing In…" : "Sign In with ChatGPT…") {
                        codex.signIn()
                    }
                    .disabled(codex.signInState == .signingIn)
                }
            }
        } header: {
            Text("Codex")
        }
    }

    // MARK: - GLM

    private var glmSection: some View {
        Section {
            LabeledContent("Status") {
                SettingsStatusIndicator(text: glmStatusText, color: glmStatusColor)
            }

            if glm.isConfigured {
                QuotaWindowRow(
                    title: "5-hour remaining",
                    remaining: glm.primaryRemaining,
                    resetAt: glm.primaryResetAt,
                    loading: glm.loading
                )

                if let weekly = glm.secondaryRemaining {
                    QuotaWindowRow(
                        title: "Weekly remaining",
                        remaining: weekly,
                        resetAt: glm.secondaryResetAt,
                        loading: false
                    )
                }
            }

            if let error = glm.error, !error.isEmpty {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            HStack(spacing: 8) {
                SecureField("Z.ai API key", text: $glmAPIKey)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(saveGLMKey)

                Button(glm.isConfigured ? "Update Key" : "Save Key", action: saveGLMKey)
                    .disabled(trimmedGLMKey.isEmpty)
            }

            if glm.isConfigured {
                HStack {
                    Button("Refresh") {
                        glm.refreshNow()
                    }
                    .disabled(glm.loading)

                    Button("Remove Key", role: .destructive) {
                        glm.removeKey()
                    }
                }
            }
        } header: {
            Text("GLM")
        } footer: {
            Text("Credentials are stored in macOS Keychain and polled every 5 minutes with automatic backoff on errors. Quota alerts appear on the island at 50%, 30%, 10%, and 0%.")
        }
    }

    // MARK: - Claude

    private var claudeSection: some View {
        Section {
            LabeledContent("Status") {
                SettingsStatusIndicator(text: claudeStatusText, color: claudeStatusColor)
            }

            if claude.isConfigured {
                QuotaWindowRow(
                    title: "5-hour remaining",
                    remaining: claude.primaryRemaining,
                    resetAt: claude.primaryResetAt,
                    loading: claude.loading
                )

                if let weekly = claude.secondaryRemaining {
                    QuotaWindowRow(
                        title: "Weekly remaining",
                        remaining: weekly,
                        resetAt: claude.secondaryResetAt,
                        loading: false
                    )
                }
            }

            if let error = claude.error, !error.isEmpty {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            if claude.isConfigured {
                Button("Refresh") {
                    claude.refreshNow()
                }
                .disabled(claude.loading)
            }
        } header: {
            Text("Claude")
        } footer: {
            Text("Reads the Claude Code OAuth token created by running `claude` (env CLAUDE_CODE_OAUTH_TOKEN, ~/.claude/.credentials.json, or the Claude Code keychain entry). Sign in from the CLI; Pulau never stores or refreshes the token.")
        }
    }

    // MARK: - Antigravity

    private var antigravitySection: some View {
        Section {
            LabeledContent("Status") {
                SettingsStatusIndicator(text: agyStatusText, color: agyStatusColor)
            }

            if antigravity.isConfigured {
                QuotaWindowRow(
                    title: "5-hour remaining",
                    remaining: antigravity.primaryRemaining,
                    resetAt: antigravity.primaryResetAt,
                    loading: antigravity.loading
                )

                if let weekly = antigravity.secondaryRemaining {
                    QuotaWindowRow(
                        title: "Weekly remaining",
                        remaining: weekly,
                        resetAt: antigravity.secondaryResetAt,
                        loading: false
                    )
                }
            }

            if let error = antigravity.error, !error.isEmpty {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            if antigravity.isConfigured {
                Button("Refresh") {
                    antigravity.refreshNow()
                }
                .disabled(antigravity.loading)
            }
        } header: {
            Text("Antigravity")
        } footer: {
            Text("Reads quota via the `agy` CLI (AGY_BINARY, PATH, or ~/.gemini/bin/agy) using the same signed-in Google account as Antigravity. Set AGY_BINARY in launchd to point at a custom binary.")
        }
    }

    // MARK: - Helpers

    private var codexStatusColor: Color {
        switch codex.signInState {
        case .signedIn: .green
        case .signingIn: .orange
        case .failed: .red
        case .signedOut: .secondary
        }
    }

    private var codexStatusText: String {
        let base: String = switch codex.signInState {
        case .signedIn: "Signed in"
        case .signingIn: "Signing in…"
        case .failed: "Sign-in failed"
        case .signedOut: "Signed out"
        }
        if codex.signInState == .signedIn, let plan = codex.planName, !plan.isEmpty {
            return "\(base) · \(plan)"
        }
        return base
    }

    private var glmStatusColor: Color {
        if glm.error != nil { return .red }
        return glm.isConfigured ? .green : .secondary
    }

    private var glmStatusText: String {
        let base: String
        if glm.error != nil {
            base = glm.isConfigured ? "Error" : "Not configured"
        } else if glm.isConfigured {
            base = "Configured"
        } else {
            base = "Not configured"
        }
        if glm.isConfigured, let plan = glm.planName, !plan.isEmpty {
            return "\(base) · \(plan)"
        }
        return base
    }

    private var claudeStatusColor: Color {
        if claude.error != nil { return .red }
        return claude.isConfigured ? .green : .secondary
    }

    private var claudeStatusText: String {
        let base: String
        if claude.error != nil {
            base = claude.isConfigured ? "Error" : "Not signed in"
        } else if claude.isConfigured {
            base = "Configured"
        } else {
            base = "Not signed in"
        }
        if claude.isConfigured, let plan = claude.planName, !plan.isEmpty {
            return "\(base) · \(plan)"
        }
        return base
    }

    private var agyStatusColor: Color {
        if antigravity.error != nil { return .red }
        return antigravity.isConfigured ? .green : .secondary
    }

    private var agyStatusText: String {
        let base: String
        if antigravity.error != nil {
            base = antigravity.isConfigured ? "Error" : "Not configured"
        } else if antigravity.isConfigured {
            base = "Configured"
        } else {
            base = "Not configured"
        }
        if antigravity.isConfigured, let plan = antigravity.planName, !plan.isEmpty {
            return "\(base) · \(plan)"
        }
        return base
    }

    private var trimmedGLMKey: String {
        glmAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func saveGLMKey() {
        let key = trimmedGLMKey
        guard !key.isEmpty else { return }
        glm.setKey(key)
        glmAPIKey = ""
    }
}

private struct QuotaWindowRow: View {
    let title: String
    let remaining: Double?
    let resetAt: Date?
    let loading: Bool

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            LabeledContent(title) {
                HStack(spacing: 6) {
                    if let remaining {
                        Text("\(Int(remaining.rounded()))%")
                            .monospacedDigit()
                            .foregroundStyle(.primary)
                        if let resetAt, let countdown = ResetCountdown.text(until: resetAt, now: context.date) {
                            Text("· resets in \(countdown)")
                                .font(.caption)
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                    } else {
                        Text(loading ? "Loading…" : "—")
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }
}
