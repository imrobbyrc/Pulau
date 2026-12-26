import AppKit
import SwiftUI

// Height/width preference keys shared by the expanded island cards. Preferences
// propagate to the banner surface, which observes them and feeds the presenter.

struct IslandRequestContentHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

struct IslandCompressContentHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

struct IslandExpandedContentHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

struct IslandExpandedContentWidthKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

/// The five-way expanded surface choice (agent request, notification, compress
/// card, battery alert, usage) lives in its own type so the island surface's
/// view builder stays cheap to type-check.
struct IslandExpandedSurfaceContent: View {
    @ObservedObject var presenter: BannerPresenter
    @ObservedObject var glm: GLMUsageStore
    @ObservedObject var codex: CodexUsageStore
    @ObservedObject var devices: DeviceBatteryStore
    @ObservedObject var compress: VideoCompressStore
    @ObservedObject var sessionCenter: PiSessionCenterStore
    @ObservedObject var vault: BitwardenVaultStore
    let surfaceWidth: CGFloat
    let notchWidth: CGFloat
    let contentWidth: CGFloat
    let surfaceHeight: CGFloat?
    let contentTopClearance: CGFloat
    let contentTransition: AnyTransition
    let expandedContentTransition: AnyTransition
    let activeAllowsPressScale: Bool
    let pageContentTranslation: CGFloat
    let isPageSwiping: Bool
    let availableIdlePages: [IslandIdlePage]
    let onStretch: (SwipeInteraction, CGFloat) -> Void
    let onStretchReset: () -> Void
    let onPresentationSizeChange: () -> Void
    let onNotificationSwipeDown: (() -> Void)?
    let onCompressFinished: (() -> Void)?
    var onOpenUsageSettings: (() -> Void)? = nil

    var body: some View {
        if let request = presenter.agentRequest {
            IslandRequestCard(
                presenter: presenter,
                sessionCenter: sessionCenter,
                request: request,
                width: contentWidth,
                transition: contentTransition,
                allowsPressScale: activeAllowsPressScale,
                onStretch: onStretch,
                onStretchReset: onStretchReset,
                onPresentationSizeChange: onPresentationSizeChange
            )
        } else if let note = presenter.note {
            IslandNotificationCard(
                presenter: presenter,
                note: note,
                surfaceWidth: surfaceWidth,
                surfaceHeight: surfaceHeight,
                contentTopClearance: contentTopClearance,
                transition: contentTransition,
                allowsPressScale: activeAllowsPressScale,
                onStretch: onStretch,
                onStretchReset: onStretchReset,
                onNotificationSwipeDown: onNotificationSwipeDown
            )
        } else if let compressJob = presenter.compressJob {
            IslandCompressCard(
                presenter: presenter,
                store: compress,
                job: compressJob,
                width: contentWidth,
                transition: contentTransition,
                allowsPressScale: activeAllowsPressScale,
                contentTopClearance: contentTopClearance,
                onPresentationSizeChange: onPresentationSizeChange,
                onFinished: { onCompressFinished?() }
            )
        } else if let batteryAlert = presenter.batteryAlert {
            IslandBatteryCard(
                presenter: presenter,
                alert: batteryAlert,
                width: contentWidth,
                transition: contentTransition,
                allowsPressScale: activeAllowsPressScale
            )
        } else {
            IslandUsageCard(
                presenter: presenter,
                glm: glm,
                codex: codex,
                devices: devices,
                vault: vault,
                width: surfaceWidth,
                notchWidth: notchWidth,
                transition: expandedContentTransition,
                pageContentTranslation: pageContentTranslation,
                isPageSwiping: isPageSwiping,
                availablePages: availableIdlePages,
                onStretch: onStretch,
                onStretchReset: onStretchReset,
                onOpenUsageSettings: onOpenUsageSettings
            )
        }
    }
}

// MARK: - Agent request card

private struct IslandRequestCard: View {
    @ObservedObject var presenter: BannerPresenter
    @ObservedObject var sessionCenter: PiSessionCenterStore
    let request: PiAgentRequest
    let width: CGFloat
    let transition: AnyTransition
    let allowsPressScale: Bool
    let onStretch: (SwipeInteraction, CGFloat) -> Void
    let onStretchReset: () -> Void
    let onPresentationSizeChange: () -> Void

    var body: some View {
        PiRequestContentView(
            store: sessionCenter,
            request: request,
            onOpenSessions: { SessionCenterWindowController.show(store: sessionCenter) },
            contentPadding: Design.expandedContentPadding,
            islandContent: true,
            contentWidth: width,
            onNaturalWidthChange: { measuredWidth in
                presenter.updateMeasuredExpandedContentWidth(measuredWidth)
                onPresentationSizeChange()
            }
        )
        .frame(width: width)
        .fixedSize(horizontal: false, vertical: true)
        .background {
            GeometryReader { geometry in
                Color.clear.preference(key: IslandRequestContentHeightKey.self, value: geometry.size.height)
            }
        }
        .transition(transition)
        .islandPressScale(isEnabled: allowsPressScale)
        .islandDragSwipe(
            isEnabled: true,
            allowsDismiss: true,
            onStretch: onStretch,
            onStretchReset: onStretchReset,
            onDismiss: {
                // Hiding keeps the Pi request pending; state stays untouched.
                IslandHaptics.trigger(.generic)
                presenter.hideAgentRequest()
            }
        )
        .contextMenu {
            Button("Hide from Island") {
                presenter.hideAgentRequest()
            }
            Button("Open Session Center") {
                SessionCenterWindowController.show(store: sessionCenter)
            }
        }
    }
}

// MARK: - Notification card

private struct IslandNotificationCard: View {
    @ObservedObject var presenter: BannerPresenter
    let note: PulauNotification
    let surfaceWidth: CGFloat
    let surfaceHeight: CGFloat?
    let contentTopClearance: CGFloat
    let transition: AnyTransition
    let allowsPressScale: Bool
    let onStretch: (SwipeInteraction, CGFloat) -> Void
    let onStretchReset: () -> Void
    let onNotificationSwipeDown: (() -> Void)?
    @State private var isHovering = false

    var body: some View {
        let notificationBodyWidth = max(1, surfaceWidth - 2 * Design.islandShoulderInset)
        let notificationBodyHeight = max(1, (surfaceHeight ?? Design.notificationExpandedHeight) - contentTopClearance)
        bannerContent(note, lineLimit: 2, titleLineLimit: 1, iconSize: 28)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .padding(Design.expandedContentPadding)
            .frame(width: notificationBodyWidth, height: notificationBodyHeight, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture { presenter.handleNotificationTap() }
            .accessibilityAddTraits(.isButton)
            .accessibilityHint("Opens the notification's source app")
            .overlay(alignment: .topTrailing) {
                Button {
                    IslandHaptics.trigger(.generic)
                    onNotificationSwipeDown?()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 14))
                        .foregroundStyle(.white.opacity(0.55))
                        .frame(width: 20, height: 20)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.top, 6)
                .padding(.trailing, 14)
                .opacity(isHovering ? 1 : 0)
                .allowsHitTesting(isHovering)
                .animation(.easeInOut(duration: 0.14), value: isHovering)
                .accessibilityLabel("Dismiss notification")
                .help("Dismiss notification")
            }
            .onHover { isHovering = $0 }
            .id(presenter.generation)
            .transition(transition)
            .islandPressScale(isEnabled: allowsPressScale)
            .islandDragSwipe(
                isEnabled: true,
                allowsDismiss: true,
                onStretch: onStretch,
                onStretchReset: onStretchReset,
                onDismiss: {
                    IslandHaptics.trigger(.generic)
                    onNotificationSwipeDown?()
                }
            )
            .contextMenu {
                Button("Copy Notification") {
                    copyToPasteboard(note.clipboardText)
                }
                Button("Mute App") {
                    presenter.muteCurrentNotificationApp()
                }
                Divider()
                Button("Dismiss") { onNotificationSwipeDown?() }
            }
    }

    private func bannerContent(
        _ notification: PulauNotification,
        lineLimit: Int = 1,
        titleLineLimit: Int? = nil,
        iconSize: CGFloat? = nil
    ) -> some View {
        HStack(spacing: Design.spacingM) {
            appIcon(for: notification, iconSize: iconSize)
                .frame(width: iconSize ?? 26, height: iconSize ?? 26)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                .shadow(color: .black.opacity(0.9), radius: 2, y: 1)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    Text(notification.title)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(titleLineLimit ?? lineLimit)
                    if notification.groupCount > 1 {
                        Text("×\(notification.groupCount)")
                            .font(.system(size: 9, weight: .bold, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.9))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(.white.opacity(0.16), in: Capsule())
                            .accessibilityLabel("\(notification.groupCount) notifications")
                    }
                }
                Text(subtitle(notification))
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.8))
                    .lineLimit(lineLimit)
            }
        }
        .shadow(color: .black.opacity(0.7), radius: 3, y: 1)
        .preferredColorScheme(.dark)
    }

    /// Subtitle line: the body, falling back to the app's display name when there is none.
    private func subtitle(_ notification: PulauNotification) -> String {
        notification.body.isEmpty
            ? AppDisplayNameCache.displayName(for: notification.app)
            : notification.body
    }

    private func appIcon(for notification: PulauNotification, iconSize: CGFloat? = nil) -> some View {
        Group {
            switch NotificationIconSource.resolve(bundleIdentifier: notification.app) {
            case .application(let appURL):
                Image(nsImage: AppIconCache.icon(for: appURL))
                    .resizable()
                    .scaledToFit()
            case .systemSymbol(let symbol):
                Image(systemName: symbol)
                    .font(.system(size: iconSize ?? 15, weight: .medium))
                    .foregroundStyle(.white.opacity(0.85))
            }
        }
    }
}

// MARK: - Battery alert card

private struct IslandBatteryCard: View {
    @ObservedObject var presenter: BannerPresenter
    let alert: BatteryAlert
    let width: CGFloat
    let transition: AnyTransition
    let allowsPressScale: Bool

    var body: some View {
        batteryContent
            .id(alert.id)
            .transition(transition)
            .islandPressScale(isEnabled: allowsPressScale)
            .contextMenu {
                Button("Dismiss") { presenter.clearBatteryAlert() }
            }
    }

    private var batteryContent: some View {
        HStack(spacing: Design.spacingM) {
            Image(systemName: alert.symbolName)
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(alert.kind == .low ? Color.orange : Color.green)
                .frame(width: 28, height: 28)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(alert.title)
                        .font(.system(size: 12, weight: .semibold))
                    Spacer(minLength: 4)
                    Text("\(alert.percentage)%")
                        .font(.mono(11, weight: .semibold))
                        .contentTransition(.numericText())
                }
                Text(alert.subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.78))
                    .lineLimit(1)
                GeometryReader { geometry in
                    ZStack(alignment: .leading) {
                        Capsule().fill(.white.opacity(0.16))
                        Capsule()
                            .fill(alert.kind == .low ? Color.orange : Color.white.opacity(0.9))
                            .frame(width: geometry.size.width * CGFloat(min(100, max(0, alert.percentage))) / 100)
                    }
                }
                .frame(height: 3)
                .accessibilityHidden(true)
            }
        }
        .foregroundStyle(.white)
        .padding(Design.expandedContentPadding)
        .frame(width: width, height: Design.notificationExpandedHeight - Design.notchContentTopClearance, alignment: .leading)
        .preferredColorScheme(.dark)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(alert.accessibilityLabel)
    }
}

// MARK: - Compress card

/// Boxed drop-to-compress card; height flows back to the presenter through the
/// preference key observed here.
struct IslandCompressCard: View {
    @ObservedObject var presenter: BannerPresenter
    @ObservedObject var store: VideoCompressStore
    let job: VideoCompressJob
    let width: CGFloat
    let transition: AnyTransition
    let allowsPressScale: Bool
    let contentTopClearance: CGFloat
    let onPresentationSizeChange: () -> Void
    let onFinished: () -> Void

    var body: some View {
        VideoCompressContentView(store: store, job: job, onFinished: onFinished)
            .frame(width: width)
            .fixedSize(horizontal: false, vertical: true)
            .background {
                GeometryReader { geometry in
                    Color.clear.preference(key: IslandCompressContentHeightKey.self, value: geometry.size.height)
                }
            }
            .transition(transition)
            .islandPressScale(isEnabled: allowsPressScale)
            .onPreferenceChange(IslandCompressContentHeightKey.self) { height in
                presenter.updateMeasuredCompressHeight(height + contentTopClearance)
                onPresentationSizeChange()
            }
    }
}

// MARK: - Idle multi-page card (Usage ↔ Vault ↔ Battery)

/// The idle expanded surface: Usage, Bitwarden Vault, and Battery share one
/// canvas, switched by horizontal swipe (trackpad or mouse drag) or the
/// notch-aligned wing arrows at the top.
private struct IslandUsageCard: View {
    @ObservedObject var presenter: BannerPresenter
    @ObservedObject var glm: GLMUsageStore
    @ObservedObject var codex: CodexUsageStore
    @ObservedObject var devices: DeviceBatteryStore
    @ObservedObject var vault: BitwardenVaultStore
    let width: CGFloat
    let notchWidth: CGFloat
    let transition: AnyTransition
    let pageContentTranslation: CGFloat
    let isPageSwiping: Bool
    let availablePages: [IslandIdlePage]
    let onStretch: (SwipeInteraction, CGFloat) -> Void
    let onStretchReset: () -> Void
    var onOpenUsageSettings: (() -> Void)? = nil

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showTransientIndicator = false
    @State private var indicatorGeneration = 0

    private var activePage: IslandIdlePage {
        availablePages.contains(presenter.activeIdlePage) ? presenter.activeIdlePage : .usage
    }

    private var currentIndex: Int {
        availablePages.firstIndex(of: activePage) ?? 0
    }

    private var previousPage: IslandIdlePage? {
        currentIndex > 0 ? availablePages[currentIndex - 1] : nil
    }

    private var nextPage: IslandIdlePage? {
        currentIndex + 1 < availablePages.count ? availablePages[currentIndex + 1] : nil
    }

    private var pageTransition: AnyTransition {
        guard !reduceMotion else { return .opacity }
        let shift = max(48, width * 0.34)
        let dir = CGFloat(presenter.pageSlideDirection >= 0 ? 1 : -1)
        return .asymmetric(
            insertion: .offset(x: dir * shift).combined(with: .opacity),
            removal: .offset(x: -dir * shift).combined(with: .opacity)
        )
    }

    private var shouldShowPageDots: Bool {
        availablePages.count > 1 && (isPageSwiping || showTransientIndicator)
    }

    var body: some View {
        ZStack(alignment: .top) {
            ZStack(alignment: .top) {
                switch activePage {
                case .usage:
                    usageContent
                        .id(IslandIdlePage.usage)
                        .transition(pageTransition)
                        .contextMenu { IslandHistoryMenu(presenter: presenter) }
                        .islandPageSwipe(
                            isEnabled: availablePages.count > 1,
                            canSwipeLeft: nextPage != nil,
                            canSwipeRight: false,
                            onSwipeLeft: { stepForward() },
                            onStretch: onStretch,
                            onStretchReset: onStretchReset
                        )
                case .vault:
                    vaultPage
                        .id(IslandIdlePage.vault)
                        .transition(pageTransition)
                case .battery:
                    batteryPage
                        .id(IslandIdlePage.battery)
                        .transition(pageTransition)
                }
            }
            // Page swipes shift only the active page horizontally; the notch
            // silhouette and notch-aligned wing arrows stay anchored.
            .offset(x: pageContentTranslation)

            if availablePages.count > 1 {
                notchWingNavigationBar
            }
        }
        .overlay(alignment: .bottom) {
            if availablePages.count > 1 {
                transientPageIndicator
                    .padding(.bottom, 5)
                    .opacity(shouldShowPageDots ? 1 : 0)
                    .animation(.easeInOut(duration: 0.2), value: shouldShowPageDots)
                    .allowsHitTesting(false)
            }
        }
        .transition(transition)
        .onChange(of: presenter.activeIdlePage) { _, _ in
            showTransientIndicator = true
            indicatorGeneration += 1
        }
        .task(id: indicatorGeneration) {
            guard showTransientIndicator else { return }
            do { try await Task.sleep(for: .seconds(1.1)) } catch { return }
            showTransientIndicator = false
        }
    }

    private func stepForward() {
        guard let nextPage else { return }
        presenter.setIdlePage(nextPage)
    }

    private func stepBackward() {
        guard let previousPage else { return }
        presenter.setIdlePage(previousPage)
    }

    /// Top-row wing arrows flanking the physical notch (`height: 32pt`) so
    /// switching pages feels anchored right beside the notch without taking
    /// vertical space from the cards below.
    private var notchWingNavigationBar: some View {
        let wingWidth = max(0, (width - notchWidth) / 2)
        return HStack(spacing: 0) {
            HStack(spacing: 0) {
                if let previousPage {
                    Button {
                        IslandHaptics.trigger(.alignment)
                        presenter.setIdlePage(previousPage)
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: "chevron.left")
                                .font(.system(size: 8.5, weight: .semibold))
                            Text(previousPage.title)
                                .font(.system(size: 10, weight: .medium))
                                .lineLimit(1)
                        }
                        .foregroundStyle(.white.opacity(0.68))
                        .padding(.vertical, 6)
                        .padding(.horizontal, 4)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Go to \(previousPage.title) (swipe right)")
                    .accessibilityLabel("Go to \(previousPage.title)")
                    .transition(.opacity)
                }
            }
            .padding(.leading, 20)
            .padding(.trailing, 6)
            .frame(width: wingWidth, height: IslandState.collapsedDefaultHeight, alignment: .trailing)

            Color.clear
                .frame(width: notchWidth, height: IslandState.collapsedDefaultHeight)
                .allowsHitTesting(false)

            HStack(spacing: 0) {
                if let nextPage {
                    Button {
                        IslandHaptics.trigger(.alignment)
                        presenter.setIdlePage(nextPage)
                    } label: {
                        HStack(spacing: 3) {
                            Text(nextPage.title)
                                .font(.system(size: 10, weight: .medium))
                                .lineLimit(1)
                            Image(systemName: "chevron.right")
                                .font(.system(size: 8.5, weight: .semibold))
                        }
                        .foregroundStyle(.white.opacity(0.68))
                        .padding(.vertical, 6)
                        .padding(.horizontal, 4)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Go to \(nextPage.title) (swipe left)")
                    .accessibilityLabel("Go to \(nextPage.title)")
                    .transition(.opacity)
                }
            }
            .padding(.leading, 6)
            .padding(.trailing, 20)
            .frame(width: wingWidth, height: IslandState.collapsedDefaultHeight, alignment: .leading)
        }
        .frame(width: width, height: IslandState.collapsedDefaultHeight)
        .animation(Motion.content, value: activePage)
    }

    private var transientPageIndicator: some View {
        HStack(spacing: 5) {
            ForEach(availablePages, id: \.self) { page in
                Circle()
                    .fill(.white.opacity(page == activePage ? 0.78 : 0.24))
                    .frame(width: 4, height: 4)
            }
        }
        .accessibilityHidden(true)
    }

    private var vaultPage: some View {
        BitwardenVaultView(
            store: vault,
            onBack: { stepBackward() },
            showHeaderBackButton: false,
            canSwipeLeft: nextPage != nil,
            onSwipeLeft: { stepForward() },
            onStretch: onStretch,
            onStretchReset: onStretchReset
        )
        .onAppear { vault.beginUse() }
        .background {
            GeometryReader { geometry in
                Color.clear.preference(key: IslandExpandedContentHeightKey.self, value: geometry.size.height)
            }
        }
        .contextMenu {
            Button("Back to Usage") { presenter.setIdlePage(.usage) }
            if let nextPage {
                Button("Show \(nextPage.title)") { presenter.setIdlePage(nextPage) }
            }
            if vault.phase == .ready {
                Button("Lock Vault") { vault.lock() }
            }
        }
    }

    private var usageContent: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            HStack(alignment: .center, spacing: Design.spacingM) {
                compactProviderColumn(
                    name: "Codex", icon: "codex",
                    value: codex.error == nil ? codex.primaryRemaining : nil,
                    reset: codex.error == nil ? codex.primaryResetAt : nil,
                    weekly: codex.error == nil ? codex.secondaryRemaining : nil,
                    weeklyReset: codex.error == nil ? codex.secondaryResetAt : nil,
                    status: codex.error ?? (codex.signInState == .signingIn
                        ? "Signing in…"
                        : (codex.isConfigured ? "Loading…" : "Connect in Settings")),
                    isConfigured: codex.isConfigured,
                    hasError: codex.error != nil,
                    showWeekly: true, now: context.date,
                    onRetry: { codex.refreshNow() }
                )
                Rectangle().fill(.white.opacity(Design.hairline)).frame(width: 1, height: 54)
                compactProviderColumn(
                    name: "GLM", icon: "zai",
                    value: glm.error == nil ? glm.primaryRemaining : nil,
                    reset: glm.error == nil ? glm.primaryResetAt : nil,
                    weekly: nil, weeklyReset: nil,
                    status: glm.error ?? (glm.isConfigured ? "Loading…" : "Connect in Settings"),
                    isConfigured: glm.isConfigured,
                    hasError: glm.error != nil,
                    showWeekly: false, now: context.date,
                    onRetry: { glm.refreshNow() }
                )
            }
            .padding(.horizontal, Design.expandedHorizontalPadding)
            .padding(.top, availablePages.count > 1 ? 36 : 25)
            .padding(.bottom, Design.expandedUsageBottomPadding)
            .frame(width: width, alignment: .top)
            .background {
                GeometryReader { geometry in
                    Color.clear.preference(key: IslandExpandedContentHeightKey.self, value: geometry.size.height)
                }
            }
            .foregroundStyle(.white)
            .monospacedDigit()
            .preferredColorScheme(.dark)
        }
    }

    /// Dedicated Battery page (3rd notch page): Mac battery first, followed by
    /// connected Bluetooth / USB / Wi-Fi devices so the Usage card stays clean.
    private var batteryPage: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "battery.100percent")
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.8))
                    .accessibilityHidden(true)
                Text("BATTERY")
                    .font(.mono(8, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.7))
                Spacer(minLength: 8)
                Button {
                    devices.refresh()
                } label: {
                    Image(systemName: "arrow.triangle.2.circlepath")
                        .font(.system(size: 10, weight: .semibold))
                }
                .buttonStyle(.plain)
                .foregroundStyle(.white.opacity(0.65))
                .help("Refresh battery levels")
                .accessibilityLabel("Refresh battery levels")
            }

            VStack(alignment: .leading, spacing: 8) {
                if let mac = devices.macBattery {
                    batteryRow(mac)
                }
                ForEach(devices.devices.prefix(6)) { device in
                    batteryRow(device)
                }
                if devices.devices.count > 6 {
                    Text("+\(devices.devices.count - 6) more")
                        .font(.mono(8))
                        .foregroundStyle(.white.opacity(0.45))
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                if devices.macBattery == nil && devices.devices.isEmpty {
                    Text("No battery devices connected")
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.6))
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
        .onExitCommand { presenter.setIdlePage(.usage) }
        .islandPageSwipe(
            isEnabled: previousPage != nil,
            canSwipeLeft: false,
            canSwipeRight: previousPage != nil,
            onSwipeRight: { stepBackward() },
            onStretch: onStretch,
            onStretchReset: onStretchReset
        )
        .contextMenu {
            Button("Refresh Batteries") { devices.refresh() }
            Button("Back to Usage") { presenter.setIdlePage(.usage) }
        }
    }

    private func batteryRow(_ device: DeviceBattery) -> some View {
        HStack(spacing: 8) {
            Image(systemName: device.kind.symbolName)
                .font(.system(size: 13))
                .foregroundStyle(.white.opacity(0.85))
                .frame(width: 20)
                .accessibilityHidden(true)

            Text(device.name)
                .font(.system(size: 11, weight: .medium))
                .lineLimit(1)
                .truncationMode(.tail)

            Spacer(minLength: 10)

            if let percent = device.percent {
                BatteryGlyphView(
                    level: percent,
                    isCharging: device.isCharging == true,
                    isPluggedIn: device.isPluggedIn == true,
                    width: 24
                )
                Text("\(percent)%")
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundStyle(batteryPercentColor(for: device, percent: percent))
                    .monospacedDigit()
            } else {
                Text("—")
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.5))
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(deviceBatteryLabel(device))
    }

    private func batteryPercentColor(for device: DeviceBattery, percent: Int) -> Color {
        let isCharging = device.isCharging == true
        let isPluggedIn = device.isPluggedIn == true
        if percent <= 20 && !isCharging && !isPluggedIn {
            return .red
        }
        if isCharging || isPluggedIn || percent == 100 {
            return .green
        }
        return .white
    }

    private func deviceBatteryLabel(_ device: DeviceBattery) -> String {
        guard let percent = device.percent else { return "\(device.name), no battery level" }
        let charging = device.isCharging == true
            ? ", charging"
            : device.isPluggedIn == true ? ", plugged in" : ""
        return "\(device.name), \(percent) percent\(charging)"
    }

    private func quotaColor(for value: Double?) -> Color {
        guard let value else { return .white.opacity(0.9) }
        if value <= 10 { return .red }
        if value <= 30 { return .orange }
        return .white.opacity(0.9)
    }

    @ViewBuilder
    private func compactProviderColumn(
        name: String,
        icon: String,
        value: Double?,
        reset: Date?,
        weekly: Double?,
        weeklyReset: Date?,
        status: String,
        isConfigured: Bool,
        hasError: Bool,
        showWeekly: Bool,
        now: Date,
        onRetry: @escaping () -> Void
    ) -> some View {
        let canConnect = value == nil && !isConfigured
        let canRetry = value == nil && isConfigured && hasError
        let ringColor = quotaColor(for: value)
        let isLowQuota = (value ?? 100) <= 30
        let helpText = canRetry
            ? "\(status) — Click to retry"
            : canConnect
                ? "Open Usage Settings to connect \(name)"
                : (value == nil ? status : "\(name): remaining usage")

        let columnContent = HStack(alignment: .center, spacing: Design.spacingS) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 5) {
                    ProviderIcon(name: icon, size: 14)
                    Text(name.uppercased())
                        .font(.mono(8, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.7))
                }
                HStack(spacing: 3) {
                    if value == nil {
                        Text(status)
                            .lineLimit(1)
                            .minimumScaleFactor(0.65)
                    } else {
                        Text("5h")
                        if let reset, let countdown = ResetCountdown.text(until: reset, now: now) {
                            Text("· ↻ \(countdown)")
                        }
                    }
                }
                .font(.mono(8))
                .foregroundStyle(.white.opacity(0.7))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                if canRetry {
                    HStack(spacing: 3) {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 7.5, weight: .semibold))
                        Text("Retry")
                            .font(.mono(8, weight: .medium))
                    }
                    .foregroundStyle(.white.opacity(0.85))
                } else if showWeekly {
                    HStack(spacing: 3) {
                        Text("1w")
                        Text(percentage(weekly))
                            .contentTransition(.numericText())
                            .animation(Motion.value, value: weekly)
                        if let weeklyReset, let countdown = ResetCountdown.text(until: weeklyReset, now: now), weekly != nil {
                            Text("· \(countdown)")
                                .foregroundStyle(.white.opacity(0.6))
                        }
                    }
                    .font(.mono(8))
                    .foregroundStyle(.white.opacity(0.7))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                }
            }
            ZStack {
                Circle().stroke(.white.opacity(0.17), lineWidth: 3)
                if let value {
                    Circle().trim(from: 0, to: min(1, max(0, value / 100)))
                        .stroke(ringColor, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .animation(Motion.value, value: value)
                }
                Text(percentage(value))
                    .font(.mono(8, weight: .semibold))
                    .foregroundStyle(isLowQuota ? ringColor : .white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .contentTransition(.numericText())
                    .animation(Motion.value, value: value)
            }
            .frame(width: 36, height: 36)
            .accessibilityHidden(true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())

        if canConnect {
            Button {
                onOpenUsageSettings?()
            } label: {
                columnContent
            }
            .buttonStyle(.plain)
            .help(helpText)
            .accessibilityElement(children: .combine)
            .accessibilityLabel("\(name), not connected")
            .accessibilityHint("Opens Usage Settings")
        } else if canRetry {
            Button {
                onRetry()
            } label: {
                columnContent
            }
            .buttonStyle(.plain)
            .help(helpText)
            .accessibilityElement(children: .combine)
            .accessibilityLabel("\(name), \(status)")
            .accessibilityHint("Retries fetching \(name) usage")
        } else {
            columnContent
                .help(helpText)
                .accessibilityElement(children: .combine)
                .accessibilityLabel("\(name), 5 hour remaining \(percentage(value))\(showWeekly ? ", 1 week remaining \(percentage(weekly))" : "")")
        }
    }

    private func percentage(_ value: Double?) -> String {
        value.map { "\(Int($0.rounded()))%" } ?? "—"
    }
}

// MARK: - Shared history menu

/// Compact-strip and usage context menu showing the most recent mirrored
/// notifications.
struct IslandHistoryMenu: View {
    @ObservedObject var presenter: BannerPresenter

    var body: some View {
        if let latest = presenter.latestHistoryNotification {
            Button("Show Last Notification") {
                presenter.replayLatestHistoryNotification()
            }
            Button("Copy Last Notification") {
                copyToPasteboard(latest.clipboardText)
            }
            if presenter.notificationHistory.count > 1 {
                Divider()
                Menu("Recent Notifications") {
                    ForEach(
                        Array(presenter.notificationHistory.prefix(BannerPresenter.historyLimit).enumerated()),
                        id: \.offset
                    ) { _, item in
                        Button(menuLabel(for: item)) {
                            presenter.replayHistoryNotification(item)
                        }
                    }
                }
            }
        } else {
            Button("No Recent Notifications") {}
                .disabled(true)
        }
    }

    private func menuLabel(for notification: PulauNotification) -> String {
        let normalizedTitle = normalizedSingleLine(notification.title)
        let primary = normalizedTitle.isEmpty ? normalizedSingleLine(notification.app) : normalizedTitle
        let secondary = normalizedSingleLine(notification.body)
        let raw: String
        if primary.isEmpty {
            raw = secondary
        } else if secondary.isEmpty {
            raw = primary
        } else {
            raw = "\(primary) — \(secondary)"
        }
        let maxLength = 48
        guard raw.count > maxLength else { return raw }
        return String(raw.prefix(maxLength - 1)).trimmingCharacters(in: .whitespaces) + "…"
    }

    private func normalizedSingleLine(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}

func copyToPasteboard(_ text: String) {
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(text, forType: .string)
}
