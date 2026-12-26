import AppKit
import SwiftUI

/// The Clipboard History page rendered inside the expanded island. Displays up
/// to 5 recent text and image clips with source app icons, hex color swatches,
/// image thumbnails, and keyboard-first re-copy.
struct ClipboardHistoryView: View {
    @ObservedObject var store: ClipboardHistoryStore
    let width: CGFloat
    let canSwipeLeft: Bool
    let canSwipeRight: Bool
    let onSwipeLeft: () -> Void
    let onSwipeRight: () -> Void
    let onBackToUsage: () -> Void
    let onStretch: (SwipeInteraction, CGFloat) -> Void
    let onStretchReset: () -> Void

    @State private var isClearHovered = false
    @State private var selectedItemID: UUID?
    @State private var lastCopiedItemID: UUID?
    @State private var copyFeedbackToken = 0
    @FocusState private var isListFocused: Bool

    init(
        store: ClipboardHistoryStore,
        width: CGFloat,
        canSwipeLeft: Bool,
        canSwipeRight: Bool,
        onSwipeLeft: @escaping () -> Void,
        onSwipeRight: @escaping () -> Void,
        onBackToUsage: @escaping () -> Void,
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
        self.onStretch = onStretch
        self.onStretchReset = onStretchReset
    }

    private var itemIDs: [UUID] {
        store.items.map(\.id)
    }

    private var effectiveSelectedID: UUID? {
        if let selectedItemID, store.items.contains(where: { $0.id == selectedItemID }) {
            return selectedItemID
        }
        return store.items.first?.id
    }

    var body: some View {
        let currentSelectedID = effectiveSelectedID

        VStack(alignment: .leading, spacing: 10) {
            header

            if store.items.isEmpty {
                Text("Copy text or images anywhere to save up to \(ClipboardHistoryStore.maxItems) recent clips")
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.55))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 6)
            } else {
                TimelineView(.periodic(from: .now, by: 30)) { context in
                    VStack(spacing: 4) {
                        ForEach(store.items) { item in
                            ClipboardHistoryRow(
                                item: item,
                                now: context.date,
                                isSelected: item.id == currentSelectedID,
                                copyTriggerToken: lastCopiedItemID == item.id ? copyFeedbackToken : 0,
                                onCopy: { copyItem(item) },
                                onRemove: { removeItem(item) },
                                onClearAll: { clearAllItems() },
                                onBackToUsage: onBackToUsage
                            )
                        }
                    }
                    .animation(Motion.content, value: itemIDs)
                }

                footer
            }
        }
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
        .focusable()
        .focusEffectDisabled()
        .focused($isListFocused)
        .onAppear {
            syncSelection(with: itemIDs)
            isListFocused = true
        }
        .task {
            isListFocused = true
            await Task.yield()
            guard !Task.isCancelled else { return }
            isListFocused = true
        }
        .onChange(of: itemIDs) { _, ids in
            syncSelection(with: ids)
        }
        .onDisappear {
            isClearHovered = false
            isListFocused = false
        }
        .onExitCommand { onBackToUsage() }
        .onKeyPress(.downArrow) {
            guard !store.items.isEmpty else { return .ignored }
            moveSelection(by: 1)
            return .handled
        }
        .onKeyPress(.upArrow) {
            guard !store.items.isEmpty else { return .ignored }
            moveSelection(by: -1)
            return .handled
        }
        .onKeyPress(.return, phases: .down) { _ in
            guard let targetID = effectiveSelectedID,
                  let item = store.items.first(where: { $0.id == targetID }) else {
                return .ignored
            }
            copyItem(item)
            return .handled
        }
        .onKeyPress(.delete) {
            guard !store.items.isEmpty else { return .ignored }
            deleteSelectedItem()
            return .handled
        }
        .onKeyPress(.deleteForward) {
            guard !store.items.isEmpty else { return .ignored }
            deleteSelectedItem()
            return .handled
        }
        .islandPageSwipe(
            isEnabled: canSwipeLeft || canSwipeRight,
            canSwipeLeft: canSwipeLeft,
            canSwipeRight: canSwipeRight,
            onSwipeLeft: onSwipeLeft,
            onSwipeRight: onSwipeRight,
            onStretch: onStretch,
            onStretchReset: onStretchReset
        )
        .contextMenu {
            if !store.items.isEmpty {
                Button("Clear All") {
                    clearAllItems()
                }
                Divider()
            }
            Button("Back to Usage") { onBackToUsage() }
        }
    }

    // MARK: - Selection & Actions

    private func syncSelection(with ids: [UUID]) {
        if let selectedItemID, ids.contains(selectedItemID) {
            return
        }
        selectedItemID = ids.first
    }

    private func moveSelection(by delta: Int) {
        let items = store.items
        guard !items.isEmpty else {
            selectedItemID = nil
            return
        }
        let currentIndex = effectiveSelectedID.flatMap { id in
            items.firstIndex(where: { $0.id == id })
        } ?? 0
        let nextIndex = max(0, min(items.count - 1, currentIndex + delta))
        selectedItemID = items[nextIndex].id
    }

    private func copyItem(_ item: ClipboardItem) {
        IslandHaptics.trigger(.alignment)
        selectedItemID = item.id
        store.copy(item)
        lastCopiedItemID = item.id
        copyFeedbackToken += 1
    }

    private func removeItem(_ item: ClipboardItem) {
        let items = store.items
        if selectedItemID == item.id, let index = items.firstIndex(where: { $0.id == item.id }) {
            if index + 1 < items.count {
                selectedItemID = items[index + 1].id
            } else if index > 0 {
                selectedItemID = items[index - 1].id
            } else {
                selectedItemID = nil
            }
        }
        IslandHaptics.trigger(.alignment)
        store.remove(item)
    }

    private func deleteSelectedItem() {
        guard let targetID = effectiveSelectedID,
              let item = store.items.first(where: { $0.id == targetID }) else {
            return
        }
        removeItem(item)
    }

    private func clearAllItems() {
        IslandHaptics.trigger(.alignment)
        selectedItemID = nil
        lastCopiedItemID = nil
        store.clearAll()
    }

    // MARK: - Header & Footer

    private var header: some View {
        HStack(spacing: 6) {
            Image(systemName: "doc.on.clipboard")
                .font(.system(size: 11))
                .foregroundStyle(.white.opacity(0.8))
                .accessibilityHidden(true)
            Text("CLIPBOARD")
                .font(.mono(8, weight: .semibold))
                .foregroundStyle(.white.opacity(0.7))
            Text("\(store.items.count)/\(ClipboardHistoryStore.maxItems)")
                .font(.mono(8))
                .foregroundStyle(.white.opacity(0.45))
                .contentTransition(.numericText())
                .animation(Motion.value, value: store.items.count)

            Spacer(minLength: 8)

            if !store.items.isEmpty {
                Button {
                    clearAllItems()
                } label: {
                    Text("Clear")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.white.opacity(isClearHovered ? 0.96 : 0.6))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(
                            .white.opacity(isClearHovered ? 0.1 : 0),
                            in: RoundedRectangle(cornerRadius: 5, style: .continuous)
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(IslandMicroPressButtonStyle(pressedScale: 0.9))
                .onHover { isClearHovered = $0 }
                .animation(Motion.micro, value: isClearHovered)
                .help("Clear clipboard history")
                .accessibilityLabel("Clear clipboard history")
            }
        }
    }

    private var footer: some View {
        HStack(spacing: 8) {
            Text("↑↓ · ↵ copy")
                .font(.mono(8))
                .foregroundStyle(.white.opacity(0.45))
                .lineLimit(1)
                .help("↑↓ select · ↵ copy · ⌫ remove")

            Spacer(minLength: 6)
        }
    }

    static func relativeTime(from date: Date, to now: Date) -> String {
        let elapsed = max(0, Int(now.timeIntervalSince(date)))
        if elapsed < 60 { return "now" }
        if elapsed < 3_600 { return "\(elapsed / 60)m" }
        if elapsed < 86_400 { return "\(elapsed / 3_600)h" }
        return "\(elapsed / 86_400)d"
    }
}

// MARK: - Clipboard row

private struct ClipboardHistoryRow: View {
    let item: ClipboardItem
    let now: Date
    let isSelected: Bool
    let copyTriggerToken: Int
    let onCopy: () -> Void
    let onRemove: () -> Void
    let onClearAll: () -> Void
    let onBackToUsage: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false
    @State private var isRemoveHovered = false
    @State private var showCopied = false
    @State private var feedbackGeneration = 0

    private var copyFeedbackTransition: AnyTransition {
        reduceMotion
            ? .opacity
            : .asymmetric(
                insertion: .scale(scale: 0.84).combined(with: .opacity),
                removal: .opacity
            )
    }

    private var sourceAppURL: URL? {
        guard let bundleID = item.sourceBundleID,
              !bundleID.isEmpty,
              case let .application(appURL) = NotificationIconSource.resolve(bundleIdentifier: bundleID) else {
            return nil
        }
        return appURL
    }

    private var sourceAppDisplayName: String {
        if let bundleID = item.sourceBundleID, !bundleID.isEmpty {
            let resolved = AppDisplayNameCache.displayName(for: bundleID)
            if resolved != bundleID {
                return resolved
            }
        }
        if let appName = item.sourceAppName?.trimmingCharacters(in: .whitespacesAndNewlines),
           !appName.isEmpty {
            return appName
        }
        if let bundleID = item.sourceBundleID, !bundleID.isEmpty {
            return AppDisplayNameCache.displayName(for: bundleID)
        }
        return "Copied"
    }

    private var relativeTimeText: String {
        ClipboardHistoryView.relativeTime(from: item.copiedAt, to: now)
    }

    var body: some View {
        Button {
            onCopy()
        } label: {
            HStack(spacing: 8) {
                leadingVisual

                VStack(alignment: .leading, spacing: 1) {
                    titleContent

                    Text("\(sourceAppDisplayName) · \(relativeTimeText)")
                        .font(.system(size: 9))
                        .foregroundStyle(.white.opacity(0.5))
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                HStack(spacing: 4) {
                    if showCopied {
                        Label("Copied", systemImage: "checkmark")
                            .labelStyle(.titleAndIcon)
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.green.opacity(0.9))
                            .accessibilityLabel("Copied")
                            .transition(copyFeedbackTransition)
                    } else if isHovered {
                        // Reserve trailing space for the overlaid remove button.
                        Color.clear
                            .frame(width: 20, height: 20)
                    }
                }
                .animation(Motion.micro, value: showCopied)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .frame(minHeight: 34)
            .background(
                .white.opacity(isSelected ? 0.13 : (isHovered ? 0.09 : 0.06)),
                in: RoundedRectangle(cornerRadius: 9, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(.white.opacity(isSelected ? 0.22 : (isHovered ? 0.10 : 0)), lineWidth: 1)
            }
            .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .buttonStyle(IslandMicroPressButtonStyle(pressedScale: 0.98))
        .overlay(alignment: .trailing) {
            if isHovered && !showCopied {
                Button {
                    onRemove()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(.white.opacity(isRemoveHovered ? 0.96 : 0.55))
                        .frame(width: 20, height: 20)
                        .background(
                            .white.opacity(isRemoveHovered ? 0.12 : 0),
                            in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(IslandMicroPressButtonStyle(pressedScale: 0.88))
                .onHover { isRemoveHovered = $0 }
                .animation(Motion.micro, value: isRemoveHovered)
                .padding(.trailing, 8)
                .transition(.opacity)
                .help("Remove clip")
                .accessibilityLabel("Remove clip")
            }
        }
        .onHover { hovering in
            isHovered = hovering
            if !hovering {
                isRemoveHovered = false
            }
        }
        .animation(Motion.micro, value: isSelected)
        .animation(Motion.micro, value: isHovered)
        .animation(Motion.micro, value: showCopied)
        .accessibilityLabel("\(item.preview), from \(sourceAppDisplayName), \(relativeTimeText)")
        .accessibilityHint(item.isImage ? "Copies this image to the clipboard" : "Copies this text to the clipboard")
        .contextMenu {
            Button("Copy") { onCopy() }
            Button("Remove") { onRemove() }
            Divider()
            Button("Clear All") { onClearAll() }
            Button("Back to Usage") { onBackToUsage() }
        }
        .onChange(of: copyTriggerToken) { _, token in
            guard token > 0 else { return }
            showCopied = true
            feedbackGeneration += 1
        }
        .task(id: feedbackGeneration) {
            guard showCopied else { return }
            do { try await Task.sleep(for: .seconds(1.4)) } catch { return }
            showCopied = false
        }
    }

    @ViewBuilder
    private var leadingVisual: some View {
        switch item.kind {
        case .image(_, let thumbnailData, _, _):
            ZStack(alignment: .bottomTrailing) {
                Group {
                    if let thumbnail = NSImage(data: thumbnailData) {
                        Image(nsImage: thumbnail)
                            .resizable()
                            .interpolation(.high)
                            .scaledToFill()
                    } else {
                        Image(systemName: "photo")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.white.opacity(0.7))
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .background(.white.opacity(0.1))
                    }
                }
                .frame(width: 32, height: 22)
                .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .strokeBorder(.white.opacity(0.16), lineWidth: 0.75)
                }

                if let appURL = sourceAppURL {
                    Image(nsImage: AppIconCache.icon(for: appURL))
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(contentMode: .fit)
                        .frame(width: 12, height: 12)
                        .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
                        .shadow(color: .black.opacity(0.45), radius: 1.5, y: 0.5)
                        .offset(x: 2, y: 2)
                }
            }
            .accessibilityHidden(true)

        case .text:
            sourceIcon
        }
    }

    @ViewBuilder
    private var titleContent: some View {
        if let hexColor = item.hexColor {
            HStack(spacing: 6) {
                RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                    .fill(
                        Color(
                            red: hexColor.red,
                            green: hexColor.green,
                            blue: hexColor.blue,
                            opacity: hexColor.alpha
                        )
                    )
                    .frame(width: 13, height: 13)
                    .overlay {
                        RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                            .strokeBorder(.white.opacity(0.25), lineWidth: 1)
                    }
                    .accessibilityHidden(true)

                Text(item.preview)
                    .font(.mono(11, weight: .medium))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
        } else {
            Text(item.preview)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.white)
                .lineLimit(1)
                .truncationMode(.tail)
        }
    }

    @ViewBuilder
    private var sourceIcon: some View {
        if let appURL = sourceAppURL {
            Image(nsImage: AppIconCache.icon(for: appURL))
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .frame(width: 20, height: 20)
                .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                .accessibilityHidden(true)
        } else {
            Image(systemName: "doc.on.clipboard")
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.white.opacity(0.7))
                .frame(width: 20, height: 20)
                .background(
                    .white.opacity(0.1),
                    in: RoundedRectangle(cornerRadius: 5, style: .continuous)
                )
                .accessibilityHidden(true)
        }
    }
}
