import SwiftUI

private struct PiRequestDetailsHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

private struct PiRequestNaturalHeightKey: PreferenceKey {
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
    var isPreview = false
    var islandContent = false
    var previewIconSize: CGFloat? = nil
    var previewMaxDetailsHeight: CGFloat? = nil
    var contentWidth: CGFloat? = nil
    var onNaturalHeightChange: ((CGFloat) -> Void)? = nil
    var onNaturalWidthChange: ((CGFloat) -> Void)? = nil
    @ScaledMetric(relativeTo: .caption) private var smallSize = 11.0
    @ScaledMetric(relativeTo: .body) private var bodySize = 12.0
    @ScaledMetric(relativeTo: .headline) private var titleSize = 15.0
    @ScaledMetric(relativeTo: .caption) private var codeSize = 10.0
    @State private var requestDetailsHeight: CGFloat = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: request.kind == .approval ? "hand.raised.fill" : "questionmark.circle.fill")
                    .font(previewIconSize.map { .system(size: $0) })
                    .foregroundStyle(.white.opacity(0.75))
                    .accessibilityHidden(true)
                Text(isPreview ? "Sample Pi request" : store.sessionName(for: request.sessionId))
                    .font(.system(size: smallSize, weight: .medium))
                    .foregroundStyle(.white.opacity(0.7))
                Spacer(minLength: 4)
                if isPreview {
                    Text("Preview only")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.white.opacity(0.7))
                } else {
                    Button("Sessions…", action: onOpenSessions)
                        .buttonStyle(.plain)
                        .font(.system(size: 11, weight: .medium))
                        .accessibilityHint("Opens the full Session Center")
                }
            }

            ScrollView {
                requestDetails
                    .background {
                        GeometryReader { geometry in
                            Color.clear.preference(key: PiRequestDetailsHeightKey.self, value: geometry.size.height)
                        }
                    }
            }
            .frame(width: contentWidth.map { max(1, $0 - contentPadding.leading - contentPadding.trailing) })
            .frame(height: scrollViewportHeight)
            .fixedSize(horizontal: contentWidth == nil, vertical: isPreview)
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
                    Spacer()
                    Button("Check Pi status") { store.requery(sessionId: request.sessionId) }
                        .disabled(!store.isSessionConnected(request.sessionId))
                }
                .font(.system(size: bodySize, weight: .semibold))
                .buttonStyle(.bordered)
            }

            if isPreview {
                HStack {
                    Button("Later") { }
                        .disabled(true)
                    Spacer()
                    Button("Send response") { }
                        .disabled(true)
                }
                .font(.system(size: bodySize, weight: .semibold))
                .buttonStyle(.bordered)
            } else if request.state == .pending {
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
                    } else {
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
                Color.clear.preference(
                    key: PiRequestNaturalHeightKey.self,
                    value: geometry.size.height + requestDetailsHeight - (scrollViewportHeight ?? requestDetailsHeight)
                )
                Color.clear.preference(key: PiRequestNaturalWidthKey.self, value: geometry.size.width)
            }
        }
        .onPreferenceChange(PiRequestNaturalHeightKey.self) { height in
            guard isPreview, height.isFinite, height > 0 else { return }
            onNaturalHeightChange?(height - contentPadding.top - contentPadding.bottom)
        }
        .onPreferenceChange(PiRequestNaturalWidthKey.self) { width in
            guard contentWidth == nil, width.isFinite, width > 0 else { return }
            let reported = isPreview
                ? max(1, width - contentPadding.leading - contentPadding.trailing)
                : width
            onNaturalWidthChange?(reported)
        }
    }

    private var scrollViewportHeight: CGFloat? {
        guard requestDetailsHeight > 0 else { return nil }
        if islandContent {
            guard isPreview else { return requestDetailsHeight }
            return min(requestDetailsHeight, previewMaxDetailsHeight ?? requestDetailsHeight)
        }
        guard isPreview else { return min(requestDetailsHeight, 280) }
        return min(requestDetailsHeight, previewMaxDetailsHeight ?? requestDetailsHeight)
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
    private func questionControl(_ question: PiQuestion) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(question.prompt + (question.required ? " *" : ""))
                .font(.system(size: bodySize, weight: .medium))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityLabel(question.required ? "\(question.prompt), required" : question.prompt)
            switch question.kind {
            case .choice:
                ForEach(question.options, id: \.self) { option in
                    let selected = isPreview
                        ? option == question.options.first
                        : store.answer(for: request.id, questionId: question.id).contains(option)
                    Button {
                        guard !isPreview else { return }
                        store.setAnswer([option], requestId: request.id, questionId: question.id)
                    } label: {
                        Label(option, systemImage: selected ? "largecircle.fill.circle" : "circle")
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(.plain)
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
        .disabled(isPreview || request.state != .pending || !store.isSessionConnected(request.sessionId))
    }

    private var statusMessage: String? {
        if isPreview { return "Preview only — nothing is sent to Pi." }
        return switch request.state {
        case .pending:
            store.isSessionConnected(request.sessionId) ? nil : "Pi disconnected. This request cannot be sent until it reconnects."
        case .sending:
            "Sending to Pi…"
        case .deliveryUnknown:
            "Delivery is uncertain. Check Pi before retrying; Pulau does not save a local copy."
        case .answered:
            "Response acknowledged by Pi."
        case .withdrawn(let reason):
            reason.map { "Pi withdrew this request: \($0)" } ?? "Pi withdrew this request."
        }
    }
}
