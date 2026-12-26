import SwiftUI

/// The Bitwarden vault page rendered inside the expanded island. Dark notch
/// styling mirrors the usage card; passwords are never displayed, only copied.
struct BitwardenVaultView: View {
    @ObservedObject var store: BitwardenVaultStore
    let onBack: () -> Void
    var onStretch: (SwipeInteraction, CGFloat) -> Void = { _, _ in }
    var onStretchReset: () -> Void = {}

    @State private var masterPassword = ""
    @State private var showPasswordEntry = false
    @FocusState private var passwordFieldFocused: Bool

    /// Uniform row metrics keep the list viewport height deterministic, which
    /// is what the island's measured-height pass expects.
    static let rowStep: CGFloat = 38
    static let maxVisibleRows = 6

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            switch store.phase {
            case .disabled, .checking:
                statusLine(store.isEnabled ? "Checking Bitwarden…" : "Vault disabled")
            case .cliMissing:
                cliMissingContent
            case .loggedOut:
                loggedOutContent
            case .locked, .unlocking:
                lockedContent
            case .loading:
                statusLine("Loading vault…")
            case .failed(let message):
                failedContent(message)
            case .ready:
                readyContent
            }
        }
        .padding(.horizontal, Design.expandedHorizontalPadding)
        .padding(.top, Design.notchContentTopClearance)
        .padding(.bottom, Design.expandedUsageBottomPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .foregroundStyle(.white)
        .monospacedDigit()
        .preferredColorScheme(.dark)
        .onExitCommand { onBack() }
    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: 8) {
            Button(action: onBack) {
                HStack(spacing: 3) {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 9, weight: .semibold))
                    Text("Usage")
                        .font(.system(size: 10, weight: .medium))
                }
                .foregroundStyle(.white.opacity(0.7))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Back to usage (swipe right)")
            .islandPageSwipe(
                isEnabled: true,
                onSwipeRight: onBack,
                onStretch: onStretch,
                onStretchReset: onStretchReset
            )

            Rectangle().fill(.white.opacity(Design.hairline)).frame(width: 1, height: 14)

            Image(systemName: "key.horizontal.fill")
                .font(.system(size: 11))
                .foregroundStyle(.white.opacity(0.8))
                .accessibilityHidden(true)
            Text("BITWARDEN")
                .font(.mono(8, weight: .semibold))
                .foregroundStyle(.white.opacity(0.7))

            Spacer(minLength: 8)

            if let email = store.email {
                Text(email)
                    .font(.mono(8))
                    .foregroundStyle(.white.opacity(0.5))
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            if store.phase == .ready {
                Button {
                    store.lock()
                } label: {
                    Image(systemName: "lock.fill")
                        .font(.system(size: 10, weight: .semibold))
                }
                .buttonStyle(.plain)
                .foregroundStyle(.white.opacity(0.7))
                .help("Lock vault now")
                .accessibilityLabel("Lock vault now")
            }
        }
    }

    // MARK: - Setup states

    private var cliMissingContent: some View {
        setupContent(
            title: "Bitwarden CLI is not installed",
            command: "brew install bitwarden-cli",
            caption: "Run it in Terminal, then check again. Pulau talks to the vault through the CLI."
        )
    }

    private var loggedOutContent: some View {
        setupContent(
            title: "Bitwarden CLI is not signed in",
            command: "bw login",
            caption: "Sign in once in Terminal (email, master password, 2FA), then check again."
        )
    }

    private func setupContent(title: String, command: String, caption: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
            HStack(spacing: 8) {
                CopyFeedbackButton(text: command, title: "Copy command")
                    .labelsHidden()
                    .controlSize(.small)
                Button("Check again") { store.refresh() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .font(.system(size: 11, weight: .semibold))
            }
            Text(caption)
                .font(.system(size: 10))
                .foregroundStyle(.white.opacity(0.62))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var lockedContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(store.phase == .unlocking ? "Unlocking…" : "Vault locked")
                .font(.system(size: 12, weight: .semibold))
            if store.phase == .unlocking {
                ProgressView()
                    .controlSize(.small)
            } else if store.canUseTouchID && !showPasswordEntry {
                Button {
                    store.unlockWithTouchID()
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "touchid")
                            .font(.system(size: 13, weight: .medium))
                        Text("Unlock with Touch ID")
                            .font(.system(size: 12, weight: .semibold))
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .accessibilityLabel("Unlock with Touch ID")
                if let message = store.unlockMessage {
                    Text(message)
                        .font(.system(size: 10))
                        .foregroundStyle(.orange.opacity(0.9))
                        .fixedSize(horizontal: false, vertical: true)
                }
                Button("Use master password instead") { showPasswordEntry = true }
                    .buttonStyle(.plain)
                    .font(.system(size: 10))
                    .foregroundStyle(.white.opacity(0.62))
            } else {
                HStack(spacing: 8) {
                    SecureField("Master password", text: $masterPassword)
                        .textFieldStyle(.roundedBorder)
                        .focused($passwordFieldFocused)
                        .onSubmit { submitUnlock() }
                        .frame(maxWidth: 260)
                        .accessibilityLabel("Bitwarden master password")
                    Button("Unlock") { submitUnlock() }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .font(.system(size: 11, weight: .semibold))
                        .disabled(masterPassword.isEmpty)
                }
                if let message = store.unlockMessage {
                    Text(message)
                        .font(.system(size: 10))
                        .foregroundStyle(.orange.opacity(0.9))
                        .fixedSize(horizontal: false, vertical: true)
                }
                if !store.isTouchIDEnabled {
                    HStack(spacing: 5) {
                        Toggle("Store password for Touch ID", isOn: $store.isTouchIDEnabled)
                            .toggleStyle(.checkbox)
                            .font(.system(size: 10))
                            .fixedSize()
                        Text("(device-only, released by Touch ID)")
                            .font(.system(size: 9))
                            .foregroundStyle(.white.opacity(0.5))
                    }
                } else if !store.hasStoredMasterPassword {
                    Text("Your next successful unlock stores the password for Touch ID.")
                        .font(.system(size: 10))
                        .foregroundStyle(.white.opacity(0.62))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Text("The session key stays in your Keychain; the vault re-locks after inactivity.")
                .font(.system(size: 10))
                .foregroundStyle(.white.opacity(0.62))
                .fixedSize(horizontal: false, vertical: true)
        }
        .onAppear { passwordFieldFocused = showPasswordEntry }
    }

    private func submitUnlock() {
        guard !masterPassword.isEmpty else { return }
        store.unlock(withMasterPassword: masterPassword)
        masterPassword = ""
    }

    private func failedContent(_ message: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Bitwarden could not be reached")
                .font(.system(size: 12, weight: .semibold))
            Text(message)
                .font(.system(size: 10))
                .foregroundStyle(.white.opacity(0.62))
                .fixedSize(horizontal: false, vertical: true)
            Button("Try again") { store.refresh() }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .font(.system(size: 11, weight: .semibold))
        }
    }

    private func statusLine(_ text: String) -> some View {
        HStack(spacing: 8) {
            ProgressView()
                .controlSize(.small)
            Text(text)
                .font(.system(size: 11))
                .foregroundStyle(.white.opacity(0.7))
        }
    }

    // MARK: - Ready state

    @ViewBuilder
    private var readyContent: some View {
        let results = store.filteredItems
        VStack(alignment: .leading, spacing: 8) {
            TextField("Search vault", text: $store.query)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 12))
                .frame(maxWidth: .infinity)
                .accessibilityLabel("Search vault items")

            if results.isEmpty {
                Text(store.items.isEmpty ? "No login items in the vault" : "No items match “\(store.query)”")
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.6))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 8)
                    .islandPageSwipe(
                        isEnabled: true,
                        onSwipeRight: onBack,
                        onStretch: onStretch,
                        onStretchReset: onStretchReset
                    )
            } else if results.count <= Self.maxVisibleRows {
                VStack(spacing: 4) {
                    ForEach(results) { item in
                        BitwardenVaultRow(item: item, store: store)
                    }
                }
                .islandPageSwipe(
                    isEnabled: true,
                    onSwipeRight: onBack,
                    onStretch: onStretch,
                    onStretchReset: onStretchReset
                )
            } else {
                ScrollView {
                    LazyVStack(spacing: 4) {
                        ForEach(results) { item in
                            BitwardenVaultRow(item: item, store: store)
                        }
                    }
                }
                .frame(height: CGFloat(Self.maxVisibleRows) * Self.rowStep)
                .islandPageSwipe(
                    isEnabled: true,
                    onSwipeRight: onBack,
                    onStretch: onStretch,
                    onStretchReset: onStretchReset
                )
            }

            footer(resultCount: results.count)
        }
    }

    private func footer(resultCount: Int) -> some View {
        HStack(spacing: 8) {
            Text(resultCount == store.items.count
                ? "\(store.items.count) logins"
                : "\(resultCount) of \(store.items.count) logins")
                .font(.mono(8))
                .foregroundStyle(.white.opacity(0.55))

            Spacer(minLength: 8)

            Text(store.autoLockMinutes == 0
                ? "Locks when Pulau quits"
                : "Auto-locks after \(store.autoLockMinutes) min")
                .font(.mono(8))
                .foregroundStyle(.white.opacity(0.45))

            Button {
                store.syncVault()
            } label: {
                Image(systemName: "arrow.triangle.2.circlepath")
                    .font(.system(size: 10, weight: .semibold))
            }
            .buttonStyle(.plain)
            .foregroundStyle(.white.opacity(0.6))
            .help("Sync vault from Bitwarden")
            .accessibilityLabel("Sync vault from Bitwarden")
        }
    }
}

// MARK: - Vault row

/// One login. The whole text block copies the most useful field (password,
/// falling back to TOTP, then username); trailing icons copy specific fields.
private struct BitwardenVaultRow: View {
    let item: BitwardenVaultItem
    @ObservedObject var store: BitwardenVaultStore
    @State private var copiedField: BitwardenVaultStore.Field?
    @State private var feedbackGeneration = 0

    private var primaryField: BitwardenVaultStore.Field {
        if item.password != nil { return .password }
        if item.totp != nil { return .totp }
        return .username
    }

    var body: some View {
        HStack(spacing: 8) {
            Button {
                copy(primaryField)
            } label: {
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 4) {
                        Text(item.name)
                            .font(.system(size: 12, weight: .medium))
                            .lineLimit(1)
                            .truncationMode(.tail)
                        if item.isFavorite {
                            Image(systemName: "star.fill")
                                .font(.system(size: 8))
                                .foregroundStyle(.yellow.opacity(0.85))
                                .accessibilityLabel("Favorite")
                        }
                    }
                    Text(item.username ?? "No username")
                        .font(.system(size: 10))
                        .foregroundStyle(.white.opacity(0.62))
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(rowAccessibilityLabel)

            if let configuration = item.totp {
                totpChip(configuration)
            }

            if copiedField == nil {
                if item.username != nil {
                    iconButton(symbol: "person.crop.square", field: .username, help: "Copy username")
                }
                if item.password != nil {
                    iconButton(symbol: "key.fill", field: .password, help: "Copy password")
                }
                if item.uri != nil {
                    iconButton(symbol: "link", field: .uri, help: "Copy URL")
                }
            } else {
                Label(copiedField!.rawValue, systemImage: "checkmark")
                    .labelStyle(.titleAndIcon)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.green.opacity(0.9))
                    .accessibilityLabel("Copied \(copiedField!.rawValue)")
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
        .frame(height: 34)
        .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .task(id: feedbackGeneration) {
            guard copiedField != nil else { return }
            do { try await Task.sleep(for: .seconds(1.6)) } catch { return }
            copiedField = nil
        }
    }

    private var rowAccessibilityLabel: String {
        var parts = ["\(item.name)"]
        if let username = item.username { parts.append(username) }
        parts.append("copies \(primaryField.rawValue)")
        return parts.joined(separator: ", ")
    }

    /// Live TOTP code with the seconds left in its window; clicking copies.
    private func totpChip(_ configuration: TOTPGenerator.Configuration) -> some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let code = TOTPGenerator.code(for: configuration, at: context.date) ?? "------"
            let remaining = TOTPGenerator.secondsRemaining(period: configuration.period, at: context.date)
            Button {
                copy(.totp)
            } label: {
                HStack(spacing: 4) {
                    Text(code.groupedForDisplay)
                        .font(.mono(10, weight: .semibold))
                    Text("\(remaining)s")
                        .font(.mono(8))
                        .foregroundStyle(.white.opacity(0.55))
                        .monospacedDigit()
                }
                .fixedSize()
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(.white.opacity(0.1), in: Capsule())
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .help("Copy one-time code")
            .accessibilityLabel("One-time code \(code), \(remaining) seconds left")
        }
    }

    private func iconButton(symbol: String, field: BitwardenVaultStore.Field, help: String) -> some View {
        Button {
            copy(field)
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.white.opacity(0.65))
                .frame(width: 22, height: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel("\(help) for \(item.name)")
    }

    private func copy(_ field: BitwardenVaultStore.Field) {
        store.copy(field, of: item)
        copiedField = field
        feedbackGeneration += 1
    }
}

private extension String {
    /// "123456" → "123 456" — the shape authenticator apps show.
    var groupedForDisplay: String {
        guard count == 6 else { return self }
        let index = index(startIndex, offsetBy: 3)
        return "\(self[..<index]) \(self[index...])"
    }
}
