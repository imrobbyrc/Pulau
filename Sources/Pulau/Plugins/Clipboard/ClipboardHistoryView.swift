import AppKit
import SwiftUI

/// The Clipboard History page rendered inside the expanded island. Displays up
/// to 5 recent text clips with source app icons and one-click re-copy.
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

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header

            if store.items.isEmpty {
                Text("Copy text anywhere to save up to \(ClipboardHistoryStore.maxItems) recent clips")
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
                                onCopy: { store.copy(item) },
                                onRemove: { store.remove(item) },
                                onClearAll: { store.clearAll() },
                                onBackToUsage: onBackToUsage
                            )
                        }
                    }
                    .animation(Motion.content, value: store.items.map(\.id))
                }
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
        .onDisappear {
            isClearHovered = false
        }
        .onExitCommand { onBackToUsage() }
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
                    IslandHaptics.trigger(.alignment)
                    store.clearAll()
                }
                Divider()
            }
            Button("Back to Usage") { onBackToUsage() }
        }
    }

    // MARK: - Header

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
                    IslandHaptics.trigger(.alignment)
                    store.clearAll()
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
            triggerCopy()
        } label: {
            HStack(spacing: 8) {
                sourceIcon

                VStack(alignment: .leading, spacing: 1) {
                    Text(item.preview)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .truncationMode(.tail)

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
                .white.opacity(isHovered ? 0.11 : 0.06),
                in: RoundedRectangle(cornerRadius: 9, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(.white.opacity(isHovered ? 0.10 : 0), lineWidth: 1)
            }
            .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .buttonStyle(IslandMicroPressButtonStyle(pressedScale: 0.98))
        .overlay(alignment: .trailing) {
            if isHovered && !showCopied {
                Button {
                    IslandHaptics.trigger(.alignment)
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
        .animation(Motion.micro, value: isHovered)
        .animation(Motion.micro, value: showCopied)
        .accessibilityLabel("\(item.preview), from \(sourceAppDisplayName), \(relativeTimeText)")
        .accessibilityHint("Copies this text to the clipboard")
        .contextMenu {
            Button("Copy") { triggerCopy() }
            Button("Remove") {
                IslandHaptics.trigger(.alignment)
                onRemove()
            }
            Divider()
            Button("Clear All") {
                IslandHaptics.trigger(.alignment)
                onClearAll()
            }
            Button("Back to Usage") { onBackToUsage() }
        }
        .task(id: feedbackGeneration) {
            guard showCopied else { return }
            do { try await Task.sleep(for: .seconds(1.4)) } catch { return }
            showCopied = false
        }
    }

    @ViewBuilder
    private var sourceIcon: some View {
        if let bundleID = item.sourceBundleID,
           !bundleID.isEmpty,
           case let .application(appURL) = NotificationIconSource.resolve(bundleIdentifier: bundleID) {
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

    private func triggerCopy() {
        IslandHaptics.trigger(.alignment)
        onCopy()
        showCopied = true
        feedbackGeneration += 1
    }
}
