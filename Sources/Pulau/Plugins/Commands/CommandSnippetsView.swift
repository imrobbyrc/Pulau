import AppKit
import SwiftUI

/// The Command Snippets page rendered inside the expanded island. Supports
/// keyboard-first search, tool filtering, inline `{{param|default}}` filling,
/// and quick-adding snippets directly to Markdown files.
struct CommandSnippetsView: View {
    @ObservedObject var store: CommandSnippetsStore
    let width: CGFloat
    let canSwipeLeft: Bool
    let canSwipeRight: Bool
    let onSwipeLeft: () -> Void
    let onSwipeRight: () -> Void
    let onBackToUsage: () -> Void
    let onCopiedAndCollapse: () -> Void
    let onStretch: (SwipeInteraction, CGFloat) -> Void
    let onStretchReset: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    // Browse state
    @State private var selectedSnippetID: String?
    @State private var justCopiedSnippetID: String?
    @State private var collapseTask: Task<Void, Never>?
    @FocusState private var isSearchFocused: Bool

    // Fill-params state
    @State private var activeParamSnippet: CommandSnippet?
    @State private var paramValues: [String: String] = [:]
    @FocusState private var focusedParamName: String?

    // Quick-add state
    @State private var isQuickAddPresented = false
    @State private var quickAddTool = ""
    @State private var quickAddTitle = ""
    @State private var quickAddCommand = ""
    @State private var quickAddNote = ""
    @FocusState private var quickAddFocus: QuickAddField?

    private enum QuickAddField: Hashable {
        case tool
        case title
        case command
        case note
    }

    private enum ViewMode: Equatable {
        case browse
        case fillParams(String)
        case quickAdd
    }

    private static let maxUnscrolledRows = 4
    private static let maxListHeight: CGFloat = 198
    private static let paramCyan = Color(red: 0.45, green: 0.88, blue: 0.96)
    private static let copiedEmerald = Color(red: 0.25, green: 0.86, blue: 0.56)
    private static let pinnedAmber = Color(red: 0.98, green: 0.76, blue: 0.28)

    init(
        store: CommandSnippetsStore,
        width: CGFloat,
        canSwipeLeft: Bool,
        canSwipeRight: Bool,
        onSwipeLeft: @escaping () -> Void,
        onSwipeRight: @escaping () -> Void,
        onBackToUsage: @escaping () -> Void,
        onCopiedAndCollapse: @escaping () -> Void,
        onStretch: @escaping (SwipeInteraction, CGFloat) -> Void,
        onStretchReset: @escaping () -> Void
    ) {
        self.store = store
        self.width = width
        self.canSwipeLeft = canSwipeLeft
        self.canSwipeRight = canSwipeRight
        self.onSwipeLeft = onSwipeLeft
        self.onSwipeRight = onSwipeRight
        self.onBackToUsage = onBackToUsage
        self.onCopiedAndCollapse = onCopiedAndCollapse
        self.onStretch = onStretch
        self.onStretchReset = onStretchReset
    }

    private var currentMode: ViewMode {
        if let snippet = activeParamSnippet {
            return .fillParams(snippet.id)
        }
        if isQuickAddPresented {
            return .quickAdd
        }
        return .browse
    }

    private var isBrowseMode: Bool {
        currentMode == .browse
    }

    private var modeTransition: AnyTransition {
        reduceMotion
            ? .opacity
            : .opacity.combined(with: .scale(scale: 0.985, anchor: .top))
    }

    var body: some View {
        Group {
            if let snippet = activeParamSnippet {
                fillParamsContent(for: snippet)
                    .transition(modeTransition)
            } else if isQuickAddPresented {
                quickAddContent
                    .transition(modeTransition)
            } else {
                browseContent
                    .transition(modeTransition)
            }
        }
        .animation(Motion.content, value: currentMode)
        .padding(.horizontal, Design.expandedHorizontalPadding)
        .padding(.top, 36)
        .padding(.bottom, Design.expandedUsageBottomPadding)
        .frame(width: width, alignment: .topLeading)
        .background {
            GeometryReader { geometry in
                Color.clear.preference(key: IslandExpandedContentHeightKey.self, value: geometry.size.height)
            }
        }
        .foregroundStyle(.white)
        .monospacedDigit()
        .preferredColorScheme(.dark)
        .islandPageSwipe(
            isEnabled: isBrowseMode && (canSwipeLeft || canSwipeRight),
            canSwipeLeft: canSwipeLeft,
            canSwipeRight: canSwipeRight,
            onSwipeLeft: onSwipeLeft,
            onSwipeRight: onSwipeRight,
            onStretch: onStretch,
            onStretchReset: onStretchReset
        )
        .onExitCommand {
            handleEscape()
        }
        .onDisappear {
            collapseTask?.cancel()
            collapseTask = nil
            justCopiedSnippetID = nil
            isSearchFocused = false
            focusedParamName = nil
            quickAddFocus = nil
        }
    }

    // MARK: - Mode 1: Browse & Search

    @ViewBuilder
    private var browseContent: some View {
        let filtered = store.filteredSnippets
        let filteredIDs = filtered.map(\.id)
        let effectiveSelectedID = resolvedSelectedID(in: filtered)

        VStack(alignment: .leading, spacing: 8) {
            browseHeader
            searchBar(filtered: filtered)

            if !store.tools.isEmpty {
                toolChipsBar
            }

            if let error = store.lastError, !error.isEmpty {
                Text(error)
                    .font(.system(size: 10))
                    .foregroundStyle(.orange.opacity(0.9))
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if store.allSnippets.isEmpty {
                emptyLibraryState
            } else if filtered.isEmpty {
                emptyFilterState
            } else {
                snippetList(filtered: filtered, effectiveSelectedID: effectiveSelectedID)
            }

            if !store.allSnippets.isEmpty {
                browseFooter(filteredCount: filtered.count)
            }
        }
        .onAppear {
            syncSelection(with: filteredIDs)
            isSearchFocused = true
        }
        .task {
            guard isBrowseMode else { return }
            isSearchFocused = true
            await Task.yield()
            guard !Task.isCancelled, isBrowseMode else { return }
            isSearchFocused = true
        }
        .onChange(of: filteredIDs) { _, ids in
            syncSelection(with: ids)
        }
        .onKeyPress(.downArrow) {
            guard !filtered.isEmpty else { return .ignored }
            moveSelection(by: 1, in: filtered)
            return .handled
        }
        .onKeyPress(.upArrow) {
            guard !filtered.isEmpty else { return .ignored }
            moveSelection(by: -1, in: filtered)
            return .handled
        }
        .onKeyPress(.return, phases: .down) { press in
            handleReturn(modifiers: press.modifiers, in: filtered)
        }
        .contextMenu {
            Button("New Command…") { openQuickAdd() }
            Button("Open Commands Folder") { store.openCommandsFolder() }
            Button("Reload Library") { store.reload() }
            Divider()
            Button("Back to Usage") { onBackToUsage() }
        }
    }

    private var browseHeader: some View {
        HStack(spacing: 6) {
            Image(systemName: "terminal")
                .font(.system(size: 11))
                .foregroundStyle(.white.opacity(0.8))
                .accessibilityHidden(true)

            Text("COMMANDS")
                .font(.mono(8, weight: .semibold))
                .foregroundStyle(.white.opacity(0.7))

            Text("\(store.totalCount)")
                .font(.mono(8))
                .foregroundStyle(.white.opacity(0.45))
                .contentTransition(.numericText())
                .animation(Motion.value, value: store.totalCount)

            Spacer(minLength: 8)

            HStack(spacing: 4) {
                CommandMicroIconButton(
                    symbol: "plus",
                    fontSize: 10.5,
                    fontWeight: .semibold,
                    help: "Quick add command",
                    accessibilityLabel: "Quick add command"
                ) {
                    openQuickAdd()
                }

                CommandMicroIconButton(
                    symbol: "folder",
                    fontSize: 10,
                    fontWeight: .medium,
                    help: "Open commands folder",
                    accessibilityLabel: "Open commands folder"
                ) {
                    IslandHaptics.trigger(.alignment)
                    store.openCommandsFolder()
                }
            }
        }
    }

    private func searchBar(filtered: [CommandSnippet]) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(.white.opacity(0.48))
                .accessibilityHidden(true)

            TextField("Search tools or commands…", text: $store.query)
                .textFieldStyle(.plain)
                .font(.system(size: 11.5))
                .foregroundStyle(.white)
                .focused($isSearchFocused)
                .onSubmit {
                    _ = handleReturn(modifiers: Self.currentEventModifiers(), in: filtered)
                }
                .accessibilityLabel("Search tools or commands")

            if !store.query.isEmpty {
                Button {
                    store.query = ""
                    isSearchFocused = true
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.5))
                        .contentShape(Rectangle())
                }
                .buttonStyle(IslandMicroPressButtonStyle(pressedScale: 0.88))
                .help("Clear search")
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 5.5)
        .background(
            .white.opacity(0.08),
            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(.white.opacity(isSearchFocused ? 0.26 : 0.12), lineWidth: 1)
        }
        .animation(Motion.micro, value: isSearchFocused)
    }

    private var toolChipsBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 5) {
                ToolFilterChip(
                    title: "All",
                    isSelected: store.selectedToolSlug == nil
                ) {
                    store.selectedToolSlug = nil
                }

                ForEach(store.tools) { tool in
                    ToolFilterChip(
                        title: tool.name,
                        isSelected: store.selectedToolSlug == tool.slug
                    ) {
                        store.selectedToolSlug = tool.slug
                    }
                }
            }
            .padding(.vertical, 1)
        }
    }

    private var emptyLibraryState: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Save CLI commands per tool as Markdown files")
                .font(.system(size: 11))
                .foregroundStyle(.white.opacity(0.62))
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 8) {
                Button {
                    IslandHaptics.trigger(.alignment)
                    store.loadStarterPack()
                } label: {
                    Label("Load Dev Starter Pack", systemImage: "sparkles")
                        .font(.system(size: 10.5, weight: .semibold))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(
                            Self.paramCyan.opacity(0.22),
                            in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                        )
                        .overlay {
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .strokeBorder(Self.paramCyan.opacity(0.45), lineWidth: 1)
                        }
                        .foregroundStyle(.white)
                }
                .buttonStyle(IslandMicroPressButtonStyle(pressedScale: 0.96))

                Button {
                    openQuickAdd()
                } label: {
                    Text("Add Command")
                        .font(.system(size: 10.5, weight: .medium))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(
                            .white.opacity(0.10),
                            in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                        )
                        .foregroundStyle(.white.opacity(0.88))
                }
                .buttonStyle(IslandMicroPressButtonStyle(pressedScale: 0.96))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 6)
    }

    private var emptyFilterState: some View {
        Text(
            store.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? "No commands in this tool yet"
                : "No commands match “\(store.query)”"
        )
        .font(.system(size: 11))
        .foregroundStyle(.white.opacity(0.55))
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 8)
    }

    @ViewBuilder
    private func snippetList(
        filtered: [CommandSnippet],
        effectiveSelectedID: String?
    ) -> some View {
        let showToolBadge = store.selectedToolSlug == nil

        if filtered.count <= Self.maxUnscrolledRows {
            VStack(spacing: 4) {
                ForEach(filtered) { snippet in
                    snippetRow(
                        snippet: snippet,
                        isSelected: snippet.id == effectiveSelectedID,
                        showToolBadge: showToolBadge
                    )
                }
            }
            .animation(Motion.content, value: filtered.map(\.id))
        } else {
            ScrollViewReader { proxy in
                ScrollView(.vertical, showsIndicators: false) {
                    LazyVStack(spacing: 4) {
                        ForEach(filtered) { snippet in
                            snippetRow(
                                snippet: snippet,
                                isSelected: snippet.id == effectiveSelectedID,
                                showToolBadge: showToolBadge
                            )
                            .id(snippet.id)
                        }
                    }
                }
                .frame(height: Self.maxListHeight)
                .onChange(of: selectedSnippetID) { _, id in
                    guard let id else { return }
                    withAnimation(.easeOut(duration: 0.12)) {
                        proxy.scrollTo(id)
                    }
                }
            }
        }
    }

    private func snippetRow(
        snippet: CommandSnippet,
        isSelected: Bool,
        showToolBadge: Bool
    ) -> some View {
        CommandSnippetRow(
            snippet: snippet,
            isSelected: isSelected,
            isJustCopied: justCopiedSnippetID == snippet.id,
            showToolBadge: showToolBadge,
            paramColor: Self.paramCyan,
            copiedColor: Self.copiedEmerald,
            pinnedColor: Self.pinnedAmber,
            onPrimaryAction: {
                selectedSnippetID = snippet.id
                if snippet.hasParams {
                    enterParamMode(for: snippet)
                } else {
                    copyAndCollapse(snippet, renderedCommand: nil)
                }
            },
            onFillParams: {
                selectedSnippetID = snippet.id
                enterParamMode(for: snippet)
            },
            onCopyRaw: {
                selectedSnippetID = snippet.id
                copyAndCollapse(snippet, renderedCommand: nil)
            },
            onTogglePin: {
                IslandHaptics.trigger(.alignment)
                store.togglePin(snippet)
            },
            onOpenToolFile: {
                IslandHaptics.trigger(.alignment)
                store.openToolFile(slug: snippet.toolSlug)
            },
            onBackToUsage: onBackToUsage
        )
    }

    private func browseFooter(filteredCount: Int) -> some View {
        HStack(spacing: 8) {
            Text("↑↓ · ↵ copy/fill · ⇧↵ raw")
                .font(.mono(8))
                .foregroundStyle(.white.opacity(0.45))
                .lineLimit(1)

            Spacer(minLength: 6)

            if filteredCount != store.totalCount {
                Text("\(filteredCount)/\(store.totalCount)")
                    .font(.mono(8))
                    .foregroundStyle(.white.opacity(0.42))
                    .contentTransition(.numericText())
                    .animation(Motion.value, value: filteredCount)
            }
        }
    }

    // MARK: - Mode 2: Fill Params

    private func fillParamsContent(for snippet: CommandSnippet) -> some View {
        let rendered = CommandTemplate.render(snippet.command, values: paramValues)
        let isCopied = justCopiedSnippetID == snippet.id

        return VStack(alignment: .leading, spacing: 9) {
            // Header
            HStack(spacing: 7) {
                Button {
                    exitParamMode()
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 9, weight: .semibold))
                        Text("Back")
                            .font(.system(size: 10, weight: .medium))
                    }
                    .foregroundStyle(.white.opacity(0.72))
                    .contentShape(Rectangle())
                }
                .buttonStyle(IslandMicroPressButtonStyle(pressedScale: 0.94))
                .help("Back to commands (Esc)")

                Rectangle()
                    .fill(.white.opacity(Design.hairline))
                    .frame(width: 1, height: 12)

                Text(snippet.title)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .truncationMode(.tail)

                Text(snippet.tool)
                    .font(.system(size: 8.5, weight: .medium))
                    .foregroundStyle(.white.opacity(0.72))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(.white.opacity(0.10), in: Capsule())
                    .fixedSize()

                Spacer(minLength: 4)
            }

            // Parameter inputs
            Group {
                if snippet.params.count > 4 {
                    ScrollView(.vertical, showsIndicators: false) {
                        paramFieldsStack(for: snippet)
                    }
                    .frame(height: 120)
                } else {
                    paramFieldsStack(for: snippet)
                }
            }

            // Live rendered preview card
            VStack(alignment: .leading, spacing: 4) {
                Text("PREVIEW")
                    .font(.mono(7.5, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.42))

                Text(rendered)
                    .font(.mono(10.5))
                    .foregroundStyle(.white.opacity(0.92))
                    .lineLimit(3)
                    .truncationMode(.tail)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 7)
            .background(
                .white.opacity(0.06),
                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(.white.opacity(0.12), lineWidth: 1)
            }

            // Actions
            HStack(spacing: 8) {
                Button {
                    copyFilledSnippet(snippet)
                } label: {
                    HStack(spacing: 5) {
                        if isCopied {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(Self.copiedEmerald)
                            Text("Copied")
                        } else {
                            Text("Copy Command ↵")
                        }
                    }
                    .font(.system(size: 11, weight: .semibold))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(
                        isCopied ? Self.copiedEmerald.opacity(0.22) : Self.paramCyan.opacity(0.26),
                        in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                    )
                    .overlay {
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .strokeBorder(
                                isCopied ? Self.copiedEmerald.opacity(0.55) : Self.paramCyan.opacity(0.55),
                                lineWidth: 1
                            )
                    }
                    .foregroundStyle(.white)
                }
                .buttonStyle(IslandMicroPressButtonStyle(pressedScale: 0.96))

                Button {
                    copyAndCollapse(snippet, renderedCommand: nil)
                } label: {
                    Text("Copy Raw")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(.white.opacity(0.68))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(
                            .white.opacity(0.08),
                            in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                        )
                }
                .buttonStyle(IslandMicroPressButtonStyle(pressedScale: 0.95))

                Spacer(minLength: 4)

                Text("Esc back")
                    .font(.mono(8))
                    .foregroundStyle(.white.opacity(0.4))
            }
        }
        .task(id: snippet.id) {
            let target = firstFocusParamName(for: snippet, values: paramValues)
            focusedParamName = target
            await Task.yield()
            guard !Task.isCancelled, activeParamSnippet?.id == snippet.id else { return }
            focusedParamName = target
        }
        .onKeyPress(.return, phases: .down) { _ in
            copyFilledSnippet(snippet)
            return .handled
        }
    }

    private func paramFieldsStack(for snippet: CommandSnippet) -> some View {
        VStack(spacing: 6) {
            ForEach(snippet.params) { param in
                let isFocused = focusedParamName == param.name
                HStack(spacing: 8) {
                    Text(param.name)
                        .font(.mono(10, weight: .medium))
                        .foregroundStyle(Self.paramCyan)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .frame(width: 74, alignment: .leading)

                    TextField(
                        param.defaultValue.isEmpty ? "Enter \(param.name)" : param.defaultValue,
                        text: paramBinding(for: param.name)
                    )
                    .textFieldStyle(.plain)
                    .font(.mono(10.5))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(
                        .white.opacity(0.08),
                        in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                    )
                    .overlay {
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .strokeBorder(.white.opacity(isFocused ? 0.34 : 0.13), lineWidth: 1)
                    }
                    .focused($focusedParamName, equals: param.name)
                    .onSubmit {
                        copyFilledSnippet(snippet)
                    }
                    .accessibilityLabel(param.name)
                }
                .animation(Motion.micro, value: isFocused)
            }
        }
    }

    private func paramBinding(for name: String) -> Binding<String> {
        Binding(
            get: { paramValues[name] ?? "" },
            set: { paramValues[name] = $0 }
        )
    }

    // MARK: - Mode 3: Quick Add

    private var quickAddCanSave: Bool {
        !quickAddTool.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !quickAddTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !quickAddCommand.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var quickAddContent: some View {
        let detectedParams = CommandTemplate.extractParams(from: quickAddCommand)

        return VStack(alignment: .leading, spacing: 8) {
            // Header
            HStack(spacing: 7) {
                Button {
                    closeQuickAdd()
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 9, weight: .semibold))
                        Text("Back")
                            .font(.system(size: 10, weight: .medium))
                    }
                    .foregroundStyle(.white.opacity(0.72))
                    .contentShape(Rectangle())
                }
                .buttonStyle(IslandMicroPressButtonStyle(pressedScale: 0.94))
                .help("Back to commands (Esc)")

                Rectangle()
                    .fill(.white.opacity(Design.hairline))
                    .frame(width: 1, height: 12)

                Text("NEW COMMAND")
                    .font(.mono(8, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.72))

                Spacer(minLength: 4)
            }

            // Tool input + quick existing tool pills
            VStack(alignment: .leading, spacing: 5) {
                quickAddFieldRow(label: "Tool", isFocused: quickAddFocus == .tool) {
                    TextField("e.g. CrowdSec, Nginx, Git", text: $quickAddTool)
                        .textFieldStyle(.plain)
                        .font(.system(size: 11))
                        .foregroundStyle(.white)
                        .focused($quickAddFocus, equals: .tool)
                        .onSubmit { quickAddFocus = .title }
                }

                if !store.tools.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 4) {
                            ForEach(store.tools) { tool in
                                let matches = quickAddTool.trimmingCharacters(in: .whitespacesAndNewlines)
                                    .caseInsensitiveCompare(tool.name) == .orderedSame
                                ToolFilterChip(title: tool.name, isSelected: matches) {
                                    quickAddTool = tool.name
                                    if quickAddTitle.isEmpty {
                                        quickAddFocus = .title
                                    }
                                }
                            }
                        }
                    }
                }
            }

            // Title input
            quickAddFieldRow(label: "Title", isFocused: quickAddFocus == .title) {
                TextField("e.g. Ban IP address", text: $quickAddTitle)
                    .textFieldStyle(.plain)
                    .font(.system(size: 11))
                    .foregroundStyle(.white)
                    .focused($quickAddFocus, equals: .title)
                    .onSubmit { quickAddFocus = .command }
            }

            // Command input + Paste button
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .top, spacing: 6) {
                    quickAddFieldRow(label: "Cmd", isFocused: quickAddFocus == .command) {
                        TextField(
                            "sudo cscli decisions add --ip {{ip}} -d {{duration|4h}}",
                            text: $quickAddCommand,
                            axis: .vertical
                        )
                        .textFieldStyle(.plain)
                        .font(.mono(10.5))
                        .foregroundStyle(.white)
                        .lineLimit(1...3)
                        .focused($quickAddFocus, equals: .command)
                    }

                    Button {
                        if let pasted = NSPasteboard.general.string(forType: .string) {
                            let cleaned = pasted.trimmingCharacters(in: .newlines)
                            if !cleaned.isEmpty {
                                quickAddCommand = cleaned
                            }
                        }
                    } label: {
                        Text("Paste")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(.white.opacity(0.78))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 6)
                            .background(
                                .white.opacity(0.10),
                                in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                            )
                    }
                    .buttonStyle(IslandMicroPressButtonStyle(pressedScale: 0.94))
                    .help("Paste command from clipboard")
                }

                if !detectedParams.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 4) {
                            Text("Params:")
                                .font(.mono(8))
                                .foregroundStyle(.white.opacity(0.45))
                            ForEach(detectedParams) { param in
                                Text(param.defaultValue.isEmpty ? param.name : "\(param.name)=\(param.defaultValue)")
                                    .font(.mono(8.5, weight: .medium))
                                    .foregroundStyle(Self.paramCyan)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1.5)
                                    .background(Self.paramCyan.opacity(0.14), in: Capsule())
                            }
                        }
                    }
                }
            }

            // Optional note
            quickAddFieldRow(label: "Note", isFocused: quickAddFocus == .note) {
                TextField("Optional note", text: $quickAddNote)
                    .textFieldStyle(.plain)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.white)
                    .focused($quickAddFocus, equals: .note)
                    .onSubmit {
                        if quickAddCanSave {
                            saveQuickAdd()
                        }
                    }
            }

            // Actions
            HStack(spacing: 8) {
                Button {
                    saveQuickAdd()
                } label: {
                    Text("Save Command")
                        .font(.system(size: 11, weight: .semibold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(
                            quickAddCanSave ? Self.paramCyan.opacity(0.26) : .white.opacity(0.07),
                            in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                        )
                        .overlay {
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .strokeBorder(
                                    quickAddCanSave ? Self.paramCyan.opacity(0.55) : .white.opacity(0.12),
                                    lineWidth: 1
                                )
                        }
                        .foregroundStyle(.white.opacity(quickAddCanSave ? 1 : 0.4))
                }
                .buttonStyle(IslandMicroPressButtonStyle(pressedScale: 0.96))
                .disabled(!quickAddCanSave)

                Button {
                    closeQuickAdd()
                } label: {
                    Text("Cancel")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(.white.opacity(0.62))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                }
                .buttonStyle(IslandMicroPressButtonStyle(pressedScale: 0.95))

                Spacer(minLength: 4)
            }
        }
        .task {
            let initialFocus: QuickAddField = quickAddTool.isEmpty ? .tool : .title
            quickAddFocus = initialFocus
            await Task.yield()
            guard !Task.isCancelled, isQuickAddPresented else { return }
            quickAddFocus = initialFocus
        }
    }

    private func quickAddFieldRow<Content: View>(
        label: String,
        isFocused: Bool,
        @ViewBuilder content: () -> Content
    ) -> some View {
        HStack(alignment: .center, spacing: 7) {
            Text(label)
                .font(.mono(9, weight: .medium))
                .foregroundStyle(.white.opacity(0.52))
                .frame(width: 34, alignment: .leading)

            content()
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5.5)
        .background(
            .white.opacity(0.08),
            in: RoundedRectangle(cornerRadius: 7, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .strokeBorder(.white.opacity(isFocused ? 0.30 : 0.12), lineWidth: 1)
        }
        .animation(Motion.micro, value: isFocused)
    }

    // MARK: - Selection, Navigation & Actions

    private func resolvedSelectedID(in snippets: [CommandSnippet]) -> String? {
        if let selectedSnippetID, snippets.contains(where: { $0.id == selectedSnippetID }) {
            return selectedSnippetID
        }
        return snippets.first?.id
    }

    private func syncSelection(with ids: [String]) {
        if let selectedSnippetID, ids.contains(selectedSnippetID) {
            return
        }
        selectedSnippetID = ids.first
    }

    private func moveSelection(by delta: Int, in snippets: [CommandSnippet]) {
        guard !snippets.isEmpty else {
            selectedSnippetID = nil
            return
        }
        let currentIndex = resolvedSelectedID(in: snippets).flatMap { id in
            snippets.firstIndex(where: { $0.id == id })
        } ?? 0
        let nextIndex = max(0, min(snippets.count - 1, currentIndex + delta))
        selectedSnippetID = snippets[nextIndex].id
    }

    private func handleReturn(modifiers: EventModifiers, in snippets: [CommandSnippet]) -> KeyPress.Result {
        guard justCopiedSnippetID == nil else { return .handled }
        guard let targetID = resolvedSelectedID(in: snippets),
              let snippet = snippets.first(where: { $0.id == targetID }) else {
            return .ignored
        }
        selectedSnippetID = snippet.id
        if snippet.hasParams && !modifiers.contains(.shift) {
            enterParamMode(for: snippet)
        } else {
            copyAndCollapse(snippet, renderedCommand: nil)
        }
        return .handled
    }

    private func handleEscape() {
        if activeParamSnippet != nil {
            exitParamMode()
        } else if isQuickAddPresented {
            closeQuickAdd()
        } else if !store.query.isEmpty {
            store.query = ""
            isSearchFocused = true
        } else {
            onBackToUsage()
        }
    }

    private func enterParamMode(for snippet: CommandSnippet) {
        let saved = store.savedParamValues(for: snippet.id)
        var initial: [String: String] = [:]
        for param in snippet.params {
            if let savedValue = saved[param.name], !savedValue.isEmpty {
                initial[param.name] = savedValue
            } else {
                initial[param.name] = param.defaultValue
            }
        }
        paramValues = initial
        isSearchFocused = false
        activeParamSnippet = snippet
    }

    private func exitParamMode() {
        focusedParamName = nil
        activeParamSnippet = nil
        isSearchFocused = true
    }

    private func firstFocusParamName(
        for snippet: CommandSnippet,
        values: [String: String]
    ) -> String? {
        snippet.params.first(where: {
            (values[$0.name] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        })?.name ?? snippet.params.first?.name
    }

    private func copyFilledSnippet(_ snippet: CommandSnippet) {
        guard justCopiedSnippetID == nil else { return }
        let rendered = CommandTemplate.render(snippet.command, values: paramValues)
        store.rememberParamValues(paramValues, for: snippet.id)
        copyAndCollapse(snippet, renderedCommand: rendered)
    }

    private func copyAndCollapse(_ snippet: CommandSnippet, renderedCommand: String?) {
        _ = store.copy(snippet, renderedCommand: renderedCommand)
        justCopiedSnippetID = snippet.id
        IslandHaptics.trigger(.alignment)

        collapseTask?.cancel()
        collapseTask = Task {
            do {
                try await Task.sleep(for: .milliseconds(240))
            } catch {
                return
            }
            guard !Task.isCancelled else { return }
            justCopiedSnippetID = nil
            activeParamSnippet = nil
            onCopiedAndCollapse()
        }
    }

    private func openQuickAdd() {
        if let slug = store.selectedToolSlug, let tool = store.toolFile(for: slug) {
            quickAddTool = tool.name
        } else {
            quickAddTool = ""
        }
        quickAddTitle = ""
        quickAddCommand = ""
        quickAddNote = ""
        isSearchFocused = false
        isQuickAddPresented = true
    }

    private func closeQuickAdd() {
        quickAddFocus = nil
        isQuickAddPresented = false
        isSearchFocused = true
    }

    private func saveQuickAdd() {
        let toolName = quickAddTool.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = quickAddTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let command = quickAddCommand.trimmingCharacters(in: .whitespacesAndNewlines)
        let note = quickAddNote.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !toolName.isEmpty, !title.isEmpty, !command.isEmpty else { return }

        IslandHaptics.trigger(.alignment)
        if let created = store.addSnippet(
            toolName: toolName,
            title: title,
            command: command,
            note: note.isEmpty ? nil : note
        ) {
            if let slug = store.selectedToolSlug, slug != created.toolSlug {
                store.selectedToolSlug = nil
            }
            if !store.query.isEmpty {
                store.query = ""
            }
            selectedSnippetID = created.id
        }
        closeQuickAdd()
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
}

// MARK: - Command Row

private struct CommandSnippetRow: View {
    let snippet: CommandSnippet
    let isSelected: Bool
    let isJustCopied: Bool
    let showToolBadge: Bool
    let paramColor: Color
    let copiedColor: Color
    let pinnedColor: Color
    let onPrimaryAction: () -> Void
    let onFillParams: () -> Void
    let onCopyRaw: () -> Void
    let onTogglePin: () -> Void
    let onOpenToolFile: () -> Void
    let onBackToUsage: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    private var copyFeedbackTransition: AnyTransition {
        reduceMotion
            ? .opacity
            : .asymmetric(
                insertion: .scale(scale: 0.84).combined(with: .opacity),
                removal: .opacity
            )
    }

    var body: some View {
        Button(action: onPrimaryAction) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2.5) {
                    // Line 1: pin + title + tool badge + param pill
                    HStack(spacing: 5) {
                        if snippet.isPinned {
                            Image(systemName: "star.fill")
                                .font(.system(size: 8))
                                .foregroundStyle(pinnedColor)
                                .accessibilityLabel("Pinned")
                        }

                        Text(snippet.title)
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                            .truncationMode(.tail)

                        if showToolBadge {
                            Text(snippet.tool)
                                .font(.system(size: 8.5, weight: .medium))
                                .foregroundStyle(.white.opacity(0.68))
                                .padding(.horizontal, 5.5)
                                .padding(.vertical, 1.5)
                                .background(.white.opacity(0.09), in: Capsule())
                                .fixedSize()
                        }

                        if snippet.hasParams {
                            let count = snippet.params.count
                            Text("\(count) \(count == 1 ? "param" : "params")")
                                .font(.mono(8, weight: .medium))
                                .foregroundStyle(paramColor)
                                .padding(.horizontal, 5.5)
                                .padding(.vertical, 1.5)
                                .background(paramColor.opacity(0.14), in: Capsule())
                                .fixedSize()
                        }
                    }

                    // Line 2: highlighted single-line command preview
                    Text(Self.highlightedCommand(snippet.command, paramColor: paramColor))
                        .font(.mono(10))
                        .lineLimit(1)
                        .truncationMode(.tail)

                    // Optional note line when selected
                    if isSelected, let note = snippet.note, !note.isEmpty {
                        Text(note)
                            .font(.system(size: 9.5))
                            .foregroundStyle(.white.opacity(0.45))
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                trailingIndicator
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(
                .white.opacity(isSelected ? 0.13 : (isHovered ? 0.09 : 0.055)),
                in: RoundedRectangle(cornerRadius: 9, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(.white.opacity(isSelected ? 0.22 : (isHovered ? 0.10 : 0)), lineWidth: 1)
            }
            .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .buttonStyle(IslandMicroPressButtonStyle(pressedScale: 0.985))
        .onHover { isHovered = $0 }
        .animation(Motion.micro, value: isSelected)
        .animation(Motion.micro, value: isHovered)
        .animation(Motion.micro, value: isJustCopied)
        .accessibilityLabel("\(snippet.title), \(snippet.tool)")
        .accessibilityHint(snippet.hasParams ? "Opens parameter editor" : "Copies command to clipboard")
        .contextMenu {
            if snippet.hasParams {
                Button("Fill Parameters…") { onFillParams() }
                Button("Copy Raw Template") { onCopyRaw() }
            } else {
                Button("Copy Command") { onCopyRaw() }
            }
            Divider()
            Button(snippet.isPinned ? "Unpin" : "Pin") { onTogglePin() }
            Button("Open \(snippet.toolSlug).md") { onOpenToolFile() }
            Divider()
            Button("Back to Usage") { onBackToUsage() }
        }
    }

    @ViewBuilder
    private var trailingIndicator: some View {
        Group {
            if isJustCopied {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(copiedColor)
                    .transition(copyFeedbackTransition)
                    .accessibilityLabel("Copied")
            } else if snippet.hasParams {
                Image(systemName: "slider.horizontal.3")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.white.opacity(isSelected || isHovered ? 0.8 : 0.45))
                    .transition(.opacity)
            } else if isSelected || isHovered {
                Image(systemName: "doc.on.doc")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.white.opacity(isHovered ? 0.82 : 0.48))
                    .transition(.opacity)
            }
        }
        .frame(width: 18, alignment: .trailing)
    }

    private static func highlightedCommand(_ command: String, paramColor: Color) -> AttributedString {
        var result = AttributedString()
        for segment in CommandTemplate.segments(in: command) {
            switch segment {
            case .literal(let text):
                let singleLine = text
                    .replacingOccurrences(of: "\r\n", with: " ↵ ")
                    .replacingOccurrences(of: "\n", with: " ↵ ")
                    .replacingOccurrences(of: "\r", with: " ↵ ")
                var part = AttributedString(singleLine)
                part.swiftUI.foregroundColor = Color.white.opacity(0.66)
                result.append(part)
            case .param(let param):
                let token = param.defaultValue.isEmpty
                    ? "{{\(param.name)}}"
                    : "{{\(param.name)|\(param.defaultValue)}}"
                var part = AttributedString(token)
                part.swiftUI.foregroundColor = paramColor
                result.append(part)
            }
        }
        return result
    }
}

// MARK: - Tool Chip & Micro Button

private struct ToolFilterChip: View {
    let title: String
    let isSelected: Bool
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 10, weight: isSelected ? .semibold : .medium))
                .foregroundStyle(.white.opacity(isSelected ? 0.98 : (isHovered ? 0.85 : 0.6)))
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(
                    .white.opacity(isSelected ? 0.18 : (isHovered ? 0.10 : 0.05)),
                    in: Capsule()
                )
                .overlay {
                    Capsule()
                        .strokeBorder(.white.opacity(isSelected ? 0.28 : 0.08), lineWidth: 0.75)
                }
                .contentShape(Capsule())
        }
        .buttonStyle(IslandMicroPressButtonStyle(pressedScale: 0.94))
        .onHover { isHovered = $0 }
        .animation(Motion.micro, value: isSelected)
        .animation(Motion.micro, value: isHovered)
    }
}

private struct CommandMicroIconButton: View {
    let symbol: String
    var fontSize: CGFloat = 10.5
    var fontWeight: Font.Weight = .medium
    var size: CGFloat = 20
    let help: String
    let accessibilityLabel: String
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: fontSize, weight: fontWeight))
                .foregroundStyle(.white.opacity(isHovered ? 1.0 : 0.62))
                .frame(width: size, height: size)
                .background(
                    .white.opacity(isHovered ? 0.12 : 0),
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
