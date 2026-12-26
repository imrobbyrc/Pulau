import AppKit
import SwiftUI

/// The Bitwarden vault page rendered inside the expanded island. Dark notch
/// styling mirrors the usage card; passwords are never displayed, only copied.
struct BitwardenVaultView: View {
    @ObservedObject var store: BitwardenVaultStore
    let onBack: () -> Void
    var showHeaderBackButton: Bool = true
    var canSwipeLeft: Bool = false
    var onSwipeLeft: () -> Void = {}
    var onStretch: (SwipeInteraction, CGFloat) -> Void = { _, _ in }
    var onStretchReset: () -> Void = {}

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var masterPassword = ""
    @State private var showPasswordEntry = false
    @State private var selectedItemID: String?
    @State private var syncSpinAngle: Double = 0
    @FocusState private var passwordFieldFocused: Bool
    @FocusState private var searchFieldFocused: Bool

    /// Uniform row metrics keep the list viewport height deterministic, which
    /// is what the island's measured-height pass expects.
    static let rowStep: CGFloat = 38
    static let maxVisibleRows = 6

    private var phaseTransition: AnyTransition {
        reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.985, anchor: .top))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            Group {
                switch store.phase {
                case .disabled, .checking:
                    statusLine(store.isEnabled ? "Checking Bitwarden…" : "Vault disabled")
                        .transition(phaseTransition)
                case .cliMissing:
                    cliMissingContent
                        .transition(phaseTransition)
                case .loggedOut:
                    loggedOutContent
                        .transition(phaseTransition)
                case .locked, .unlocking:
                    lockedContent
                        .transition(phaseTransition)
                case .loading:
                    statusLine("Loading vault…")
                        .transition(phaseTransition)
                case .failed(let message):
                    failedContent(message)
                        .transition(phaseTransition)
                case .ready:
                    readyContent
                        .transition(phaseTransition)
                }
            }
            .animation(Motion.content, value: store.phase)
        }
        .padding(.horizontal, Design.expandedHorizontalPadding)
        .padding(.top, showHeaderBackButton ? Design.notchContentTopClearance : 36)
        .padding(.bottom, Design.expandedUsageBottomPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .foregroundStyle(.white)
        .monospacedDigit()
        .preferredColorScheme(.dark)
        .onExitCommand { onBack() }
        .task(id: store.phase) {
            guard store.phase == .ready else { return }
            searchFieldFocused = true
            await Task.yield()
            guard !Task.isCancelled, store.phase == .ready else { return }
            searchFieldFocused = true
        }
    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: 8) {
            if showHeaderBackButton {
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
                    canSwipeLeft: canSwipeLeft,
                    canSwipeRight: true,
                    onSwipeLeft: onSwipeLeft,
                    onSwipeRight: onBack,
                    onStretch: onStretch,
                    onStretchReset: onStretchReset
                )

                Rectangle().fill(.white.opacity(Design.hairline)).frame(width: 1, height: 14)
            }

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
                VaultMicroIconButton(
                    symbol: "lock.fill",
                    fontSize: 10,
                    fontWeight: .semibold,
                    help: "Lock vault now",
                    accessibilityLabel: "Lock vault now"
                ) {
                    IslandHaptics.trigger(.alignment)
                    store.lock()
                }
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
                .keyboardShortcut(.defaultAction)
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
        .animation(Motion.content, value: store.phase)
        .animation(Motion.micro, value: showPasswordEntry)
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
        let resultIDs = results.map(\.id)
        let effectiveSelectedID = resolvedSelectedID(in: results)

        VStack(alignment: .leading, spacing: 8) {
            TextField("Search vault", text: $store.query)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 12))
                .frame(maxWidth: .infinity)
                .focused($searchFieldFocused)
                .onSubmit {
                    _ = handleReturn(modifiers: Self.currentEventModifiers(), in: results)
                }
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
                        BitwardenVaultRow(
                            item: item,
                            store: store,
                            isSelected: item.id == effectiveSelectedID,
                            onSelect: { selectedItemID = item.id }
                        )
                    }
                }
                .islandPageSwipe(
                    isEnabled: true,
                    canSwipeLeft: canSwipeLeft,
                    canSwipeRight: true,
                    onSwipeLeft: onSwipeLeft,
                    onSwipeRight: onBack,
                    onStretch: onStretch,
                    onStretchReset: onStretchReset
                )
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 4) {
                            ForEach(results) { item in
                                BitwardenVaultRow(
                                    item: item,
                                    store: store,
                                    isSelected: item.id == effectiveSelectedID,
                                    onSelect: { selectedItemID = item.id }
                                )
                                .id(item.id)
                            }
                        }
                    }
                    .frame(height: CGFloat(Self.maxVisibleRows) * Self.rowStep)
                    .onChange(of: selectedItemID) { _, id in
                        guard let id else { return }
                        withAnimation(.easeOut(duration: 0.12)) {
                            proxy.scrollTo(id)
                        }
                    }
                }
                .islandPageSwipe(
                    isEnabled: true,
                    canSwipeLeft: canSwipeLeft,
                    canSwipeRight: true,
                    onSwipeLeft: onSwipeLeft,
                    onSwipeRight: onBack,
                    onStretch: onStretch,
                    onStretchReset: onStretchReset
                )
            }

            footer(resultCount: results.count)
        }
        .onAppear {
            syncSelection(with: resultIDs)
            searchFieldFocused = true
        }
        .onChange(of: resultIDs) { _, ids in
            syncSelection(with: ids)
        }
        .onKeyPress(.downArrow) {
            guard !results.isEmpty else { return .ignored }
            moveSelection(by: 1, in: results)
            return .handled
        }
        .onKeyPress(.upArrow) {
            guard !results.isEmpty else { return .ignored }
            moveSelection(by: -1, in: results)
            return .handled
        }
        .onKeyPress(.return, phases: .down) { press in
            handleReturn(modifiers: press.modifiers, in: results)
        }
    }

    private func resolvedSelectedID(in results: [BitwardenVaultItem]) -> String? {
        if let selectedItemID, results.contains(where: { $0.id == selectedItemID }) {
            return selectedItemID
        }
        return results.first?.id
    }

    private func syncSelection(with ids: [String]) {
        if let selectedItemID, ids.contains(selectedItemID) {
            return
        }
        selectedItemID = ids.first
    }

    private func moveSelection(by delta: Int, in results: [BitwardenVaultItem]) {
        guard !results.isEmpty else {
            selectedItemID = nil
            return
        }
        let currentIndex = selectedItemID.flatMap { id in
            results.firstIndex(where: { $0.id == id })
        } ?? 0
        let nextIndex = max(0, min(results.count - 1, currentIndex + delta))
        selectedItemID = results[nextIndex].id
    }

    private func handleReturn(modifiers: EventModifiers, in results: [BitwardenVaultItem]) -> KeyPress.Result {
        guard let targetID = resolvedSelectedID(in: results),
              let item = results.first(where: { $0.id == targetID }) else {
            return .ignored
        }
        let field: BitwardenVaultStore.Field
        if modifiers.contains(.command) {
            field = item.totp != nil ? .totp : item.primaryField
        } else if modifiers.contains(.option) {
            field = item.username != nil ? .username : item.primaryField
        } else {
            field = item.primaryField
        }
        selectedItemID = item.id
        store.copy(field, of: item)
        return .handled
    }

    private static func currentEventModifiers() -> EventModifiers {
        let flags = NSEvent.modifierFlags.intersection(.deviceIndependentFlagsMask)
        var modifiers: EventModifiers = []
        if flags.contains(.command) { modifiers.insert(.command) }
        if flags.contains(.option) { modifiers.insert(.option) }
        if flags.contains(.shift) { modifiers.insert(.shift) }
        if flags.contains(.control) { modifiers.insert(.control) }
        return modifiers
    }

    private func footer(resultCount: Int) -> some View {
        HStack(spacing: 8) {
            Text(resultCount == store.items.count
                ? "\(store.items.count) logins"
                : "\(resultCount) of \(store.items.count) logins")
                .font(.mono(8))
                .foregroundStyle(.white.opacity(0.55))
                .lineLimit(1)

            if resultCount > 0 {
                Text("↑↓ · ↵ copy")
                    .font(.mono(8))
                    .foregroundStyle(.white.opacity(0.45))
                    .lineLimit(1)
                    .help("↑↓ select · ↵ copy password · ⌘↵ copy code · ⌥↵ copy username")
            }

            Spacer(minLength: 6)

            Text(store.autoLockMinutes == 0
                ? "Locks when Pulau quits"
                : "Auto-locks after \(store.autoLockMinutes) min")
                .font(.mono(8))
                .foregroundStyle(.white.opacity(0.45))
                .lineLimit(1)

            VaultMicroIconButton(
                symbol: "arrow.triangle.2.circlepath",
                fontSize: 10,
                fontWeight: .semibold,
                rotationDegrees: syncSpinAngle,
                help: "Sync vault from Bitwarden",
                accessibilityLabel: "Sync vault from Bitwarden"
            ) {
                if !reduceMotion {
                    syncSpinAngle += 360
                }
                IslandHaptics.trigger(.alignment)
                store.syncVault()
            }
        }
    }
}

// MARK: - Vault row

/// One login. The whole text block copies the most useful field (password,
/// falling back to TOTP, then username); trailing icons copy specific fields.
private struct BitwardenVaultRow: View {
    let item: BitwardenVaultItem
    @ObservedObject var store: BitwardenVaultStore
    let isSelected: Bool
    var onSelect: () -> Void = {}
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false
    @State private var copiedField: BitwardenVaultStore.Field?
    @State private var feedbackGeneration = 0

    private var primaryField: BitwardenVaultStore.Field {
        item.primaryField
    }

    private var copyFeedbackTransition: AnyTransition {
        reduceMotion
            ? .opacity
            : .asymmetric(
                insertion: .scale(scale: 0.84).combined(with: .opacity),
                removal: .opacity
            )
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
                VaultTOTPChip(configuration: configuration) {
                    copy(.totp)
                }
            }

            HStack(spacing: 4) {
                if let copiedField {
                    Label(copiedField.rawValue, systemImage: "checkmark")
                        .labelStyle(.titleAndIcon)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.green.opacity(0.9))
                        .accessibilityLabel("Copied \(copiedField.rawValue)")
                        .transition(copyFeedbackTransition)
                } else {
                    HStack(spacing: 4) {
                        if item.username != nil {
                            iconButton(symbol: "person.crop.square", field: .username, help: "Copy username")
                        }
                        if item.password != nil {
                            iconButton(symbol: "key.fill", field: .password, help: "Copy password")
                        }
                        if item.uri != nil {
                            iconButton(symbol: "link", field: .uri, help: "Copy URL")
                        }
                    }
                    .transition(.opacity)
                }
            }
            .animation(Motion.micro, value: copiedField)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
        .frame(height: 34)
        .background(
            .white.opacity(isSelected ? 0.13 : (isHovered ? 0.09 : 0.06)),
            in: RoundedRectangle(cornerRadius: 9, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(.white.opacity(isSelected ? 0.22 : (isHovered ? 0.10 : 0)), lineWidth: 1)
        }
        .onHover { isHovered = $0 }
        .animation(Motion.micro, value: isSelected)
        .animation(Motion.micro, value: isHovered)
        .onChange(of: store.lastCopy) { _, feedback in
            guard let feedback, feedback.itemID == item.id else { return }
            IslandHaptics.trigger(.alignment)
            copiedField = feedback.field
            feedbackGeneration += 1
        }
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

    private func iconButton(symbol: String, field: BitwardenVaultStore.Field, help: String) -> some View {
        VaultMicroIconButton(
            symbol: symbol,
            fontSize: 11,
            fontWeight: .medium,
            help: help,
            accessibilityLabel: "\(help) for \(item.name)"
        ) {
            copy(field)
        }
    }

    private func copy(_ field: BitwardenVaultStore.Field) {
        onSelect()
        store.copy(field, of: item)
    }
}

/// Hoverable icon button with a subtle halo and tactile micro-press feedback.
private struct VaultMicroIconButton: View {
    let symbol: String
    var fontSize: CGFloat = 11
    var fontWeight: Font.Weight = .medium
    var size: CGFloat = 22
    var rotationDegrees: Double = 0
    let help: String
    let accessibilityLabel: String
    let action: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: fontSize, weight: fontWeight))
                .foregroundStyle(.white.opacity(isHovered ? 1.0 : 0.62))
                .rotationEffect(.degrees(rotationDegrees))
                .animation(reduceMotion ? nil : .smooth(duration: 0.45), value: rotationDegrees)
                .frame(width: size, height: size)
                .background(
                    .white.opacity(isHovered ? 0.10 : 0),
                    in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(IslandMicroPressButtonStyle(pressedScale: 0.88))
        .onHover { isHovered = $0 }
        .animation(Motion.micro, value: isHovered)
        .help(help)
        .accessibilityLabel(accessibilityLabel)
    }
}

/// Live TOTP code chip with smooth numeric countdown and hover lift; clicking copies.
private struct VaultTOTPChip: View {
    let configuration: TOTPGenerator.Configuration
    let onCopy: () -> Void

    @State private var isHovered = false

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let code = TOTPGenerator.code(for: configuration, at: context.date) ?? "------"
            let remaining = TOTPGenerator.secondsRemaining(period: configuration.period, at: context.date)
            Button(action: onCopy) {
                HStack(spacing: 4) {
                    Text(code.groupedForDisplay)
                        .font(.mono(10, weight: .semibold))
                        .contentTransition(.numericText())
                        .animation(Motion.value, value: code)
                    Text("\(remaining)s")
                        .font(.mono(8))
                        .foregroundStyle(.white.opacity(0.55))
                        .monospacedDigit()
                        .contentTransition(.numericText(countsDown: true))
                        .animation(Motion.value, value: remaining)
                }
                .fixedSize()
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(.white.opacity(isHovered ? 0.17 : 0.10), in: Capsule())
                .contentShape(Capsule())
            }
            .buttonStyle(IslandMicroPressButtonStyle(pressedScale: 0.94))
            .onHover { isHovered = $0 }
            .animation(Motion.micro, value: isHovered)
            .help("Copy one-time code")
            .accessibilityLabel("One-time code \(code), \(remaining) seconds left")
        }
    }
}

private extension BitwardenVaultItem {
    var primaryField: BitwardenVaultStore.Field {
        if password != nil { return .password }
        if totp != nil { return .totp }
        return .username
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
