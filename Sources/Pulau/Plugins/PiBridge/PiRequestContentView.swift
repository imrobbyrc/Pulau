import AppKit
import SwiftUI

private struct PiRequestDetailsHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

private struct PiRequestNaturalWidthKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

struct PiRequestContentView: View {
    @ObservedObject var store: PiSessionCenterStore
    let request: PiAgentRequest
    let onOpenSessions: () -> Void
    var contentPadding = EdgeInsets(top: Design.spacingL, leading: 24, bottom: Design.spacingL, trailing: 24)
    var islandContent = false
    var contentWidth: CGFloat? = nil
    var onNaturalWidthChange: ((CGFloat) -> Void)? = nil
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .caption) private var smallSize = 11.0
    @ScaledMetric(relativeTo: .body) private var bodySize = 12.0
    @ScaledMetric(relativeTo: .headline) private var titleSize = 15.0
    @ScaledMetric(relativeTo: .caption) private var codeSize = 10.0
    @State private var requestDetailsHeight: CGFloat = 0
    @State private var copiedSummary = false
    @State private var copyFeedbackCount = 0

    private var requestTransition: AnyTransition {
        reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.985, anchor: .top))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: request.kind == .approval
                    ? "hand.raised.fill"
                    : request.kind == .credential ? "key.fill" : "questionmark.circle.fill")
                    .foregroundStyle(request.kind == .approval
                        ? .white.opacity(0.75)
                        : request.kind == .credential ? Color.mint.opacity(0.85) : .white.opacity(0.75))
                    .accessibilityHidden(true)
                Text(store.sessionName(for: request.sessionId))
                    .font(.system(size: smallSize, weight: .medium))
                    .foregroundStyle(.white.opacity(0.7))
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 4)
                if islandContent, let position = store.pendingRequestPosition(for: request.id) {
                    HStack(spacing: 4) {
                        Button {
                            IslandHaptics.trigger(.alignment)
                            store.selectPendingRequest(offset: -1)
                        } label: {
                            Image(systemName: "chevron.left")
                                .font(.system(size: 8.5, weight: .semibold))
                                .foregroundStyle(.white.opacity(0.75))
                                .frame(width: 16, height: 16)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(IslandMicroPressButtonStyle(pressedScale: 0.86))
                        .accessibilityLabel("Previous pending request")

                        Text("\(position.index)/\(position.total)")
                            .font(.mono(9, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.75))
                            .monospacedDigit()
                            .contentTransition(.numericText())
                            .animation(Motion.micro, value: position.index)

                        Button {
                            IslandHaptics.trigger(.alignment)
                            store.selectPendingRequest(offset: 1)
                        } label: {
                            Image(systemName: "chevron.right")
                                .font(.system(size: 8.5, weight: .semibold))
                                .foregroundStyle(.white.opacity(0.75))
                                .frame(width: 16, height: 16)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(IslandMicroPressButtonStyle(pressedScale: 0.86))
                        .accessibilityLabel("Next pending request")
                    }
                    .padding(.horizontal, 4)
                    .padding(.vertical, 2)
                    .background(.white.opacity(0.1), in: Capsule())
                    .fixedSize()
                }
                Button("Sessions…", action: onOpenSessions)
                    .buttonStyle(.plain)
                    .font(.system(size: 11, weight: .medium))
                    .accessibilityHint("Opens the full Session Center")
                    .fixedSize()
            }

            ScrollView {
                Group {
                    requestDetails
                        .id(request.id)
                        .transition(requestTransition)
                }
                .animation(Motion.content, value: request.id)
                .background {
                    GeometryReader { geometry in
                        Color.clear.preference(key: PiRequestDetailsHeightKey.self, value: geometry.size.height)
                    }
                }
            }
            .frame(width: contentWidth.map { max(1, $0 - contentPadding.leading - contentPadding.trailing) })
            .frame(height: scrollViewportHeight)
            .fixedSize(horizontal: contentWidth == nil, vertical: false)
            .scrollIndicators(.visible)
            .onPreferenceChange(PiRequestDetailsHeightKey.self) { height in
                guard height.isFinite, height > 0, abs(requestDetailsHeight - height) >= 1 else { return }
                requestDetailsHeight = height
            }

            if let message = statusMessage {
                Text(message)
                    .font(.system(size: smallSize))
                    .foregroundStyle(.white.opacity(0.75))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.updatesFrequently)
            }

            if request.state == .deliveryUnknown {
                HStack {
                    if let summary = deliverySummary {
                        Button {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(summary, forType: .string)
                            IslandHaptics.trigger(.alignment)
                            copiedSummary = true
                            copyFeedbackCount += 1
                        } label: {
                            Group {
                                if copiedSummary {
                                    Label("Copied", systemImage: "checkmark")
                                        .foregroundStyle(.green.opacity(0.9))
                                        .transition(
                                            reduceMotion
                                                ? .opacity
                                                : .asymmetric(
                                                    insertion: .scale(scale: 0.88).combined(with: .opacity),
                                                    removal: .opacity
                                                )
                                        )
                                } else {
                                    Text("Copy summary")
                                        .foregroundStyle(.white.opacity(0.75))
                                        .transition(.opacity)
                                }
                            }
                            .animation(Motion.micro, value: copiedSummary)
                        }
                        .buttonStyle(IslandMicroPressButtonStyle(pressedScale: 0.94))
                        .accessibilityLabel(copiedSummary ? "Copied summary" : "Copy summary")
                        .accessibilityHint("Copies the request title and your response to the clipboard")
                        .task(id: "\(request.id)-\(copyFeedbackCount)") {
                            guard copiedSummary else { return }
                            do { try await Task.sleep(for: .seconds(1.5)) } catch { return }
                            copiedSummary = false
                        }
                    }
                    Spacer()
                    Button("Check Pi status") { store.requery(sessionId: request.sessionId) }
                        .disabled(!store.isSessionConnected(request.sessionId))
                }
                .font(.system(size: bodySize, weight: .semibold))
                .buttonStyle(.bordered)
            }

            if request.state == .pending {
                HStack {
                    Button("Later") { store.deferRequest(request.id) }
                        .buttonStyle(.plain)
                    Spacer()
                    if request.kind == .approval {
                        Button("Deny", role: .destructive) {
                            store.decideApproval(requestId: request.id, approved: false)
                        }
                        .disabled(!store.isSessionConnected(request.sessionId))
                        Button("Approve once") {
                            store.decideApproval(requestId: request.id, approved: true)
                        }
                        .disabled(!store.isSessionConnected(request.sessionId))
                    } else if request.kind == .question {
                        Button("Send response") { store.submitAnswers(requestId: request.id) }
                            .disabled(!store.canRespond(to: request))
                    }
                }
                .font(.system(size: bodySize, weight: .semibold))
                .buttonStyle(.bordered)
            }
        }
        .frame(width: contentWidth.map { max(1, $0 - contentPadding.leading - contentPadding.trailing) }, alignment: .leading)
        .padding(contentPadding)
        .fixedSize(horizontal: contentWidth == nil, vertical: false)
        .frame(width: contentWidth, alignment: .leading)
        .foregroundStyle(.white)
        .preferredColorScheme(.dark)
        .background {
            GeometryReader { geometry in
                Color.clear.preference(key: PiRequestNaturalWidthKey.self, value: geometry.size.width)
            }
        }
        .onPreferenceChange(PiRequestNaturalWidthKey.self) { width in
            guard contentWidth == nil, width.isFinite, width > 0 else { return }
            onNaturalWidthChange?(width)
        }
        .onChange(of: request.id) { _, _ in
            copiedSummary = false
        }
    }

    private var deliverySummary: String? {
        var lines: [String] = []
        switch request.kind {
        case .question:
            for question in request.questions {
                let values = (request.answers[question.id] ?? [])
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
                guard !values.isEmpty else { continue }
                lines.append("\(question.prompt): \(values.joined(separator: ", "))")
            }
            guard !lines.isEmpty else { return nil }
        case .approval:
            if let approval = request.approval {
                lines.append("Decision: \(approval ? "Approved" : "Denied")")
            }
            if let toolName = request.toolName, !toolName.isEmpty {
                lines.append("Tool: \(toolName)")
            }
            if let toolInput = request.toolInput, !toolInput.isEmpty {
                lines.append(toolInput)
            }
            guard !lines.isEmpty else { return nil }
        case .credential:
            return nil
        }
        return ([request.title] + lines).joined(separator: "\n")
    }

    private var scrollViewportHeight: CGFloat? {
        guard requestDetailsHeight > 0 else { return nil }
        if islandContent { return requestDetailsHeight }
        return min(requestDetailsHeight, 280)
    }

    private var requestDetails: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(request.title)
                .font(.system(size: titleSize, weight: .semibold))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            if let context = request.context, !context.isEmpty {
                Text(context)
                    .font(.system(size: bodySize))
                    .foregroundStyle(.white.opacity(0.8))
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if request.kind == .approval {
                approvalDetails
            } else if request.kind == .credential {
                credentialControls
            } else {
                ForEach(request.questions) { question in
                    questionControl(question)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var approvalDetails: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let toolName = request.toolName {
                Label(toolName, systemImage: "wrench.and.screwdriver")
                    .font(.system(size: smallSize, weight: .semibold, design: .monospaced))
                    .textSelection(.enabled)
            }
            if let toolInput = request.toolInput, !toolInput.isEmpty {
                Text(toolInput)
                    .font(.system(size: codeSize, design: .monospaced))
                    .textSelection(.enabled)
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
            }
        }
    }

    @ViewBuilder
    private var credentialControls: some View {
        if let vault = store.vault {
            CredentialRequestControls(store: store, vault: vault, request: request)
        } else {
            Label("Bitwarden vault is unavailable.", systemImage: "key.slash")
                .font(.system(size: bodySize))
                .foregroundStyle(.white.opacity(0.75))
        }
    }

    @ViewBuilder
    private func questionControl(_ question: PiQuestion) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(question.prompt + (question.required ? " *" : ""))
                .font(.system(size: bodySize, weight: .medium))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityLabel(question.required ? "\(question.prompt), required" : question.prompt)
            switch question.kind {
            case .choice:
                ForEach(question.options, id: \.self) { option in
                    let selected = store.answer(for: request.id, questionId: question.id).contains(option)
                    Button {
                        IslandHaptics.trigger(.alignment)
                        store.setAnswer([option], requestId: request.id, questionId: question.id)
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: selected ? "largecircle.fill.circle" : "circle")
                                .foregroundStyle(selected ? .white : .white.opacity(0.65))
                                .contentTransition(reduceMotion ? .opacity : .symbolEffect(.replace))
                                .accessibilityHidden(true)
                            Text(option)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                        .animation(Motion.micro, value: selected)
                    }
                    .buttonStyle(IslandMicroPressButtonStyle(pressedScale: 0.96))
                    .accessibilityValue(selected ? "Selected" : "Not selected")
                }
            case .multiSelect:
                ForEach(question.options, id: \.self) { option in
                    let selected = store.answer(for: request.id, questionId: question.id).contains(option)
                    Toggle(option, isOn: Binding(
                        get: { selected },
                        set: { value in
                            var answers = store.answer(for: request.id, questionId: question.id)
                            if value, !answers.contains(option) { answers.append(option) }
                            if !value { answers.removeAll { $0 == option } }
                            store.setAnswer(answers, requestId: request.id, questionId: question.id)
                        }
                    ))
                    .toggleStyle(.checkbox)
                    .font(.system(size: 11))
                }
            case .text:
                TextField("Your answer", text: Binding(
                    get: { store.answer(for: request.id, questionId: question.id).first ?? "" },
                    set: { store.setAnswer([$0], requestId: request.id, questionId: question.id) }
                ))
                .textFieldStyle(.roundedBorder)
                .accessibilityLabel(question.required ? "\(question.prompt), required" : question.prompt)
            }
        }
        .padding(9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 9))
        .disabled(request.state != .pending || !store.isSessionConnected(request.sessionId))
    }

    private var statusMessage: String? {
        switch request.state {
        case .pending:
            store.isSessionConnected(request.sessionId) ? nil : "Pi disconnected. This request cannot be sent until it reconnects."
        case .sending:
            request.kind == .credential ? "Sending credential to Pi…" : "Sending to Pi…"
        case .deliveryUnknown:
            "Delivery is uncertain. Check Pi before retrying; Pulau does not save a local copy."
        case .answered:
            request.kind == .credential ? "Credential delivered. It is not stored by Pulau." : "Response acknowledged by Pi."
        case .withdrawn(let reason):
            reason.map { "Pi withdrew this request: \($0)" } ?? "Pi withdrew this request."
        }
    }
}

/// Approval controls for `pulau_get_credential` requests: pick the vault item
/// and the field to release, or deny. When the vault is locked, the unlock
/// field is inline so the agent does not have to be denied while the user
/// switches surfaces.
private struct CredentialRequestControls: View {
    @ObservedObject var store: PiSessionCenterStore
    @ObservedObject var vault: BitwardenVaultStore
    let request: PiAgentRequest

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .caption) private var smallSize = 11.0
    @ScaledMetric(relativeTo: .body) private var bodySize = 12.0
    @ScaledMetric(relativeTo: .caption) private var codeSize = 10.0

    @State private var selectedItemID: String?
    @State private var selectedField: BitwardenVaultStore.Field?
    @State private var masterPassword = ""
    @FocusState private var passwordFieldFocused: Bool

    private static let maximumVisibleItems = 4

    private var requestedField: BitwardenVaultStore.Field? {
        request.credentialField.flatMap(BitwardenVaultStore.Field.init(rawValue:))
    }

    private var matches: [BitwardenVaultItem] {
        BitwardenVaultStore.filter(vault.items, query: request.credentialQuery ?? "")
    }

    private var selectedItem: BitwardenVaultItem? {
        matches.first(where: { $0.id == selectedItemID })
    }

    private var availableFields: [BitwardenVaultStore.Field] {
        guard let item = selectedItem else { return [] }
        return BitwardenVaultStore.Field.allCases.filter { field in
            switch field {
            case .username: item.username != nil
            case .password: item.password != nil
            case .totp: item.totp != nil
            case .uri: item.uri != nil
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let query = request.credentialQuery, !query.isEmpty {
                Text("Looking for “\(query)”")
                    .font(.system(size: smallSize, weight: .medium))
                    .foregroundStyle(.white.opacity(0.75))
            }
            Group {
                switch vault.phase {
                case .ready:
                    itemPicker
                case .locked, .unlocking:
                    inlineUnlock
                case .loading, .checking:
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.mini)
                        Text(vault.phase == .loading ? "Loading vault…" : "Checking Bitwarden…")
                            .font(.system(size: smallSize))
                            .foregroundStyle(.white.opacity(0.7))
                    }
                default:
                    Text("Bitwarden needs setup on the island first (CLI installed and signed in).")
                        .font(.system(size: smallSize))
                        .foregroundStyle(.white.opacity(0.7))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .animation(Motion.content, value: vault.phase)
        }
        .task(id: request.id) {
            // Sensible defaults each time a fresh request arrives: the best
            // match plus the requested field, falling back to what the item has.
            selectedItemID = matches.first?.id
            selectedField = defaultField
        }
        .onChange(of: vault.phase) { _, phase in
            // Unlocking inline reveals the picker after the card appeared;
            // apply the same sensible defaults once items are available.
            guard phase == .ready, selectedItemID == nil else { return }
            selectedItemID = matches.first?.id
            selectedField = defaultField
        }
    }

    private var defaultField: BitwardenVaultStore.Field? {
        let requested = requestedField
        if let requested, availableFields.contains(requested) { return requested }
        return availableFields.first
    }

    private var itemPicker: some View {
        VStack(alignment: .leading, spacing: 6) {
            if matches.isEmpty {
                Text("No vault items match this request.")
                    .font(.system(size: smallSize))
                    .foregroundStyle(.white.opacity(0.7))
            } else {
                ForEach(matches.prefix(Self.maximumVisibleItems)) { item in
                    itemRow(item)
                }
                fieldChips
            }

            HStack(spacing: 10) {
                Button("Deny") { store.denyCredential(requestId: request.id) }
                    .buttonStyle(.plain)
                Spacer()
                Button("Send credential") {
                    guard let itemID = selectedItemID, let field = selectedField else { return }
                    store.submitCredential(requestId: request.id, itemID: itemID, field: field)
                }
                .buttonStyle(.bordered)
                .disabled(!store.canResolveCredential(request) || selectedItemID == nil || selectedField == nil)
            }
            .font(.system(size: bodySize, weight: .semibold))
        }
    }

    private func itemRow(_ item: BitwardenVaultItem) -> some View {
        let selected = item.id == selectedItemID
        return Button {
            IslandHaptics.trigger(.alignment)
            selectedItemID = item.id
            selectedField = defaultField
        } label: {
            HStack(spacing: 6) {
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 11))
                    .foregroundStyle(selected ? Color.mint : .white.opacity(0.55))
                    .contentTransition(reduceMotion ? .opacity : .symbolEffect(.replace))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.name)
                        .font(.system(size: smallSize, weight: .medium))
                        .lineLimit(1)
                        .truncationMode(.tail)
                    if let username = item.username {
                        Text(username)
                            .font(.system(size: codeSize))
                            .foregroundStyle(.white.opacity(0.6))
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                }
                Spacer(minLength: 8)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(selected ? .white.opacity(0.14) : .white.opacity(0.06),
                        in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .contentShape(Rectangle())
            .animation(Motion.micro, value: selected)
        }
        .buttonStyle(IslandMicroPressButtonStyle(pressedScale: 0.96))
        .accessibilityLabel("Vault item \(item.name)\(selected ? ", selected" : "")")
    }

    private var fieldChips: some View {
        HStack(spacing: 6) {
            ForEach(availableFields, id: \.self) { field in
                let isSelected = field == selectedField
                Button {
                    IslandHaptics.trigger(.alignment)
                    selectedField = field
                } label: {
                    Text(field.rawValue)
                        .font(.system(size: codeSize, weight: .semibold, design: .monospaced))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(
                            isSelected ? Color.mint.opacity(0.3) : .white.opacity(0.1),
                            in: Capsule()
                        )
                        .contentShape(Capsule())
                        .animation(Motion.micro, value: isSelected)
                }
                .buttonStyle(IslandMicroPressButtonStyle(pressedScale: 0.96))
                .accessibilityLabel("Release \(field.rawValue)")
            }
            Spacer(minLength: 0)
        }
    }

    private var inlineUnlock: some View {
        VStack(alignment: .leading, spacing: 6) {
            if vault.phase == .unlocking {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.mini)
                    Text("Unlocking…")
                        .font(.system(size: smallSize))
                        .foregroundStyle(.white.opacity(0.7))
                }
            } else {
                Text("Vault locked. Unlock to answer this request.")
                    .font(.system(size: smallSize))
                    .foregroundStyle(.white.opacity(0.75))
                if vault.canUseTouchID {
                    Button {
                        vault.unlockWithTouchID()
                    } label: {
                        Label("Unlock with Touch ID", systemImage: "touchid")
                            .font(.system(size: bodySize, weight: .semibold))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .accessibilityLabel("Unlock with Touch ID")
                }
                HStack(spacing: 8) {
                    SecureField("Master password", text: $masterPassword)
                        .textFieldStyle(.roundedBorder)
                        .focused($passwordFieldFocused)
                        .onSubmit { submitUnlock() }
                        .frame(maxWidth: 220)
                        .accessibilityLabel("Bitwarden master password")
                    Button("Unlock") { submitUnlock() }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .font(.system(size: bodySize, weight: .semibold))
                        .disabled(masterPassword.isEmpty)
                }
                if let message = vault.unlockMessage {
                    Text(message)
                        .font(.system(size: codeSize))
                        .foregroundStyle(.orange.opacity(0.9))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            HStack {
                Button("Deny") { store.denyCredential(requestId: request.id) }
                    .buttonStyle(.plain)
                Spacer()
            }
            .font(.system(size: bodySize, weight: .semibold))
        }
        .onAppear { passwordFieldFocused = true }
    }

    private func submitUnlock() {
        guard !masterPassword.isEmpty else { return }
        vault.unlock(withMasterPassword: masterPassword)
        masterPassword = ""
    }
}
