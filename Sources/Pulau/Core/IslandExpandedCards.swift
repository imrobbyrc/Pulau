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

struct IslandImageCompressContentHeightKey: PreferenceKey {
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
    @ObservedObject var claude: ClaudeUsageStore
    @ObservedObject var antigravity: AGYUsageStore
    @ObservedObject var devices: DeviceBatteryStore
    @ObservedObject var compress: VideoCompressStore
    @ObservedObject var imageCompress: ImageCompressStore
    @ObservedObject var shelf: FileShelfStore
    @ObservedObject var sessionCenter: PiSessionCenterStore
    @ObservedObject var vault: BitwardenVaultStore
    @ObservedObject var clipboard: ClipboardHistoryStore
    @ObservedObject var commands: CommandSnippetsStore
    @ObservedObject var keepAwake: KeepAwakeStore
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
    let onImageCompressFinished: (() -> Void)?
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
        } else if let imageCompressJob = presenter.imageCompressJob {
            IslandImageCompressCard(
                presenter: presenter,
                store: imageCompress,
                job: imageCompressJob,
                width: contentWidth,
                transition: contentTransition,
                allowsPressScale: activeAllowsPressScale,
                contentTopClearance: contentTopClearance,
                onPresentationSizeChange: onPresentationSizeChange,
                onFinished: { onImageCompressFinished?() }
            )
        } else if let batteryAlert = presenter.batteryAlert {
            IslandBatteryCard(
                presenter: presenter,
                alert: batteryAlert,
                width: contentWidth,
                transition: contentTransition,
                allowsPressScale: activeAllowsPressScale
            )
        } else if let deviceAlert = presenter.deviceConnectionAlert {
            IslandDeviceConnectCard(
                presenter: presenter,
                alert: deviceAlert,
                width: contentWidth,
                transition: contentTransition,
                allowsPressScale: activeAllowsPressScale,
                onStretch: onStretch,
                onStretchReset: onStretchReset
            )
        } else {
            IslandUsageCard(
                presenter: presenter,
                glm: glm,
                codex: codex,
                claude: claude,
                antigravity: antigravity,
                devices: devices,
                vault: vault,
                clipboard: clipboard,
                commands: commands,
                shelf: shelf,
                keepAwake: keepAwake,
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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovering = false
    @State private var isDismissHovered = false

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
                ZStack {
                    if isHovering {
                        Button {
                            IslandHaptics.trigger(.generic)
                            onNotificationSwipeDown?()
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 14))
                                .foregroundStyle(.white.opacity(isDismissHovered ? 0.95 : 0.55))
                                .scaleEffect(isDismissHovered && !reduceMotion ? 1.1 : 1)
                                .frame(width: 20, height: 20)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(IslandMicroPressButtonStyle(pressedScale: 0.88))
                        .onHover { isDismissHovered = $0 }
                        .animation(Motion.micro, value: isDismissHovered)
                        .padding(.top, 6)
                        .padding(.trailing, 14)
                        .transition(.scale(scale: reduceMotion ? 1 : 0.85).combined(with: .opacity))
                        .accessibilityLabel("Dismiss notification")
                        .help("Dismiss notification")
                    }
                }
                .animation(Motion.micro, value: isHovering)
            }
            .onHover { hovering in
                isHovering = hovering
                if !hovering {
                    isDismissHovered = false
                }
            }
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
                            .contentTransition(.numericText())
                            .animation(Motion.micro, value: notification.groupCount)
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

// MARK: - Device connect toast card

fileprivate func deviceSymbolName(for device: DeviceBattery) -> String {
    let lower = device.name.lowercased()
    if lower.contains("airpods") {
        if lower.contains("pro") { return "airpodspro" }
        if lower.contains("max") { return "airpodsmax" }
        return "airpods"
    }
    return device.kind.symbolName
}

private struct IslandDeviceConnectCard: View {
    @ObservedObject var presenter: BannerPresenter
    let alert: DeviceConnectionAlert
    let width: CGFloat
    let transition: AnyTransition
    let allowsPressScale: Bool
    let onStretch: (SwipeInteraction, CGFloat) -> Void
    let onStretchReset: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var badgeAppeared = false

    private var device: DeviceBattery { alert.device }

    private var hasMultiCell: Bool {
        device.leftPercent != nil || device.rightPercent != nil
    }

    var body: some View {
        cardContent
            .id(alert.id)
            .transition(transition)
            .islandPressScale(isEnabled: allowsPressScale)
            .contentShape(Rectangle())
            .onTapGesture {
                IslandHaptics.trigger(.generic)
                presenter.clearDeviceConnectionAlert()
            }
            .islandDragSwipe(
                isEnabled: true,
                allowsDismiss: true,
                onStretch: onStretch,
                onStretchReset: onStretchReset,
                onDismiss: {
                    IslandHaptics.trigger(.generic)
                    presenter.clearDeviceConnectionAlert()
                }
            )
            .contextMenu {
                Button("Dismiss") { presenter.clearDeviceConnectionAlert() }
            }
            .onAppear {
                if reduceMotion {
                    badgeAppeared = true
                } else {
                    badgeAppeared = false
                    withAnimation(Motion.micro) {
                        badgeAppeared = true
                    }
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(alert.accessibilityLabel)
            .accessibilityHint("Dismisses the connection notice")
            .accessibilityAddTraits(.isButton)
    }

    private var cardContent: some View {
        HStack(spacing: Design.spacingM) {
            deviceBadge

            VStack(alignment: .leading, spacing: 2) {
                Text(device.name)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .truncationMode(.tail)

                HStack(spacing: 4) {
                    Circle()
                        .fill(Color.green)
                        .frame(width: 5, height: 5)
                    Text("Connected")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(.white.opacity(0.7))
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            trailingBatteryIndicator
        }
        .padding(Design.expandedContentPadding)
        .frame(width: width, height: Design.notificationExpandedHeight - Design.notchContentTopClearance, alignment: .leading)
        .monospacedDigit()
        .preferredColorScheme(.dark)
    }

    private var deviceBadge: some View {
        ZStack {
            Circle()
                .fill(.white.opacity(0.09))
                .overlay(
                    Circle()
                        .strokeBorder(.white.opacity(0.14), lineWidth: 0.75)
                )
            Image(systemName: deviceSymbolName(for: device))
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(.white.opacity(0.95))
        }
        .frame(width: 36, height: 36)
        .overlay(alignment: .bottomTrailing) {
            Circle()
                .fill(Color.green)
                .frame(width: 7, height: 7)
                .overlay(
                    Circle()
                        .strokeBorder(.black.opacity(0.75), lineWidth: 1.25)
                )
                .scaleEffect(badgeAppeared || reduceMotion ? 1 : 0.85)
                .opacity(badgeAppeared || reduceMotion ? 1 : 0)
                .offset(x: 1, y: 1)
        }
        .scaleEffect(badgeAppeared || reduceMotion ? 1 : 0.85)
        .opacity(badgeAppeared || reduceMotion ? 1 : 0.4)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private var trailingBatteryIndicator: some View {
        if hasMultiCell {
            HStack(spacing: 6) {
                if let left = device.leftPercent {
                    cellPill(label: "L", percent: left)
                }
                if let right = device.rightPercent {
                    cellPill(label: "R", percent: right)
                }
                if let casePercent = device.casePercent {
                    cellPill(label: "Case", percent: casePercent)
                }
            }
        } else if let percent = device.percent {
            batteryRing(percent: percent)
        } else {
            HStack(spacing: 4) {
                Image(systemName: "checkmark")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.green)
                Text("Connected")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.white.opacity(0.86))
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(.white.opacity(0.09), in: Capsule())
            .overlay(
                Capsule()
                    .strokeBorder(.white.opacity(0.14), lineWidth: 0.75)
            )
        }
    }

    private func cellPill(label: String, percent: Int) -> some View {
        let clamped = min(100, max(0, percent))
        let valueColor: Color = clamped <= 20
            ? .red
            : (clamped >= 80 || device.isCharging == true ? .green : .white)
        return VStack(spacing: 1) {
            Text(label)
                .font(.mono(8))
                .foregroundStyle(.white.opacity(0.55))
            Text("\(clamped)%")
                .font(.mono(10, weight: .semibold))
                .foregroundStyle(valueColor)
                .contentTransition(.numericText())
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 4)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(.white.opacity(0.08))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(.white.opacity(0.12), lineWidth: 0.75)
        )
    }

    private func batteryRing(percent: Int) -> some View {
        let clamped = min(100, max(0, percent))
        let ringColor: Color = clamped <= 20 ? .red : .green
        let progress: CGFloat = (badgeAppeared || reduceMotion) ? CGFloat(clamped) / 100 : 0
        return ZStack {
            Circle()
                .stroke(.white.opacity(0.16), lineWidth: 3)
            Circle()
                .trim(from: 0, to: progress)
                .stroke(ringColor, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(reduceMotion ? nil : Motion.spring, value: badgeAppeared)
            Text("\(clamped)%")
                .font(.mono(9, weight: .semibold))
                .foregroundStyle(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .contentTransition(.numericText())
        }
        .frame(width: 34, height: 34)
        .accessibilityHidden(true)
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

/// Boxed drop-to-compress image card; height flows back to the presenter
/// through the preference key observed here.
struct IslandImageCompressCard: View {
    @ObservedObject var presenter: BannerPresenter
    @ObservedObject var store: ImageCompressStore
    let job: ImageCompressJob
    let width: CGFloat
    let transition: AnyTransition
    let allowsPressScale: Bool
    let contentTopClearance: CGFloat
    let onPresentationSizeChange: () -> Void
    let onFinished: () -> Void

    var body: some View {
        ImageCompressContentView(store: store, job: job, onFinished: onFinished)
            .frame(width: width)
            .fixedSize(horizontal: false, vertical: true)
            .background {
                GeometryReader { geometry in
                    Color.clear.preference(key: IslandImageCompressContentHeightKey.self, value: geometry.size.height)
                }
            }
            .transition(transition)
            .islandPressScale(isEnabled: allowsPressScale)
            .onPreferenceChange(IslandImageCompressContentHeightKey.self) { height in
                presenter.updateMeasuredImageCompressHeight(height + contentTopClearance)
                onPresentationSizeChange()
            }
    }
}

// MARK: - Idle multi-page card (Usage ↔ Vault ↔ Battery)

/// Depth-blur + directional slide modifier used when switching idle pages
/// inside the expanded island canvas.
private struct PageSlideTransitionModifier: ViewModifier {
    var offsetX: CGFloat
    var scale: CGFloat
    var blur: CGFloat
    var opacity: Double

    func body(content: Content) -> some View {
        content
            .scaleEffect(scale)
            .offset(x: offsetX)
            .blur(radius: blur)
            .opacity(opacity)
    }
}

/// Notch-aligned wing navigation arrow flanking the physical notch, with hover
/// halo, directional 2pt chevron nudge, and tactile micro-press feedback.
private struct NotchWingButton: View {
    enum Direction {
        case leading
        case trailing
    }

    let title: String
    let direction: Direction
    let helpText: String
    let accessibilityLabel: String
    let action: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    private var chevronOffset: CGFloat {
        guard isHovered, !reduceMotion else { return 0 }
        return direction == .leading ? -2 : 2
    }

    var body: some View {
        Button {
            IslandHaptics.trigger(.alignment)
            action()
        } label: {
            HStack(spacing: 3) {
                if direction == .leading {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 8.5, weight: .semibold))
                        .offset(x: chevronOffset)
                }
                Text(title)
                    .font(.system(size: 10, weight: .medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                if direction == .trailing {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 8.5, weight: .semibold))
                        .offset(x: chevronOffset)
                }
            }
            .foregroundStyle(.white.opacity(isHovered ? 0.96 : 0.64))
            .padding(.vertical, 4)
            .padding(.horizontal, 5)
            .background(Capsule().fill(.white.opacity(isHovered ? 0.11 : 0)))
            .contentShape(Capsule())
        }
        .buttonStyle(IslandMicroPressButtonStyle(pressedScale: 0.93))
        .onHover { isHovered = $0 }
        .animation(Motion.micro, value: isHovered)
        .help(helpText)
        .accessibilityLabel(accessibilityLabel)
    }
}

/// Hover-aware wrapper for actionable usage provider columns (Connect / Retry).
private struct ActionableProviderColumnButton<Content: View>: View {
    let action: () -> Void
    @ViewBuilder let content: () -> Content

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            content()
                .padding(.horizontal, 6)
                .padding(.vertical, 4)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(.white.opacity(isHovered ? 0.07 : 0))
                )
                .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(IslandMicroPressButtonStyle(pressedScale: 0.97))
        .onHover { isHovered = $0 }
        .animation(Motion.micro, value: isHovered)
        .padding(.horizontal, -6)
        .padding(.vertical, -4)
    }
}

/// The idle expanded surface: Usage, Bitwarden Vault, Clipboard, Commands, Shelf, and
/// Battery share one canvas, switched by horizontal swipe (trackpad or mouse
/// drag) or the notch-aligned wing arrows at the top.
private struct IslandUsageCard: View {
    @ObservedObject var presenter: BannerPresenter
    @ObservedObject var glm: GLMUsageStore
    @ObservedObject var codex: CodexUsageStore
    @ObservedObject var claude: ClaudeUsageStore
    @ObservedObject var antigravity: AGYUsageStore
    @ObservedObject var devices: DeviceBatteryStore
    @ObservedObject var vault: BitwardenVaultStore
    @ObservedObject var clipboard: ClipboardHistoryStore
    @ObservedObject var commands: CommandSnippetsStore
    @ObservedObject var shelf: FileShelfStore
    @ObservedObject var keepAwake: KeepAwakeStore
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
    @State private var batteryRefreshSpin: Double = 0
    @State private var isBatteryRefreshHovered = false
    @State private var hoveredBatteryDeviceID: String?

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
        let identity = PageSlideTransitionModifier(offsetX: 0, scale: 1, blur: 0, opacity: 1)
        return .asymmetric(
            insertion: .modifier(
                active: PageSlideTransitionModifier(offsetX: dir * shift, scale: 0.965, blur: 5, opacity: 0),
                identity: identity
            ),
            removal: .modifier(
                active: PageSlideTransitionModifier(offsetX: -dir * shift, scale: 0.965, blur: 5, opacity: 0),
                identity: identity
            )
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
                case .clipboard:
                    clipboardPage
                        .id(IslandIdlePage.clipboard)
                        .transition(pageTransition)
                case .commands:
                    commandsPage
                        .id(IslandIdlePage.commands)
                        .transition(pageTransition)
                case .shelf:
                    shelfPage
                        .id(IslandIdlePage.shelf)
                        .transition(pageTransition)
                case .battery:
                    batteryPage
                        .id(IslandIdlePage.battery)
                        .transition(pageTransition)
                }
            }
            .animation(Motion.page, value: activePage)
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
                    .offset(y: shouldShowPageDots || reduceMotion ? 0 : 4)
                    .opacity(shouldShowPageDots ? 1 : 0)
                    .animation(Motion.micro, value: shouldShowPageDots)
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
    /// switching pages feels anchored symmetrically inside the left and right
    /// island walls without taking vertical space from the cards below.
    private var notchWingNavigationBar: some View {
        let wingWidth = max(0, (width - notchWidth) / 2)
        // Clear the 23pt concave top corner curve symmetrically on both sides
        // so `<` and `>` always mirror each other at the exact same margin,
        // even when only one wing is populated (first/last page).
        let outerInset = Design.expandedTopRadius + 4
        let innerInset: CGFloat = 2
        return HStack(spacing: 0) {
            ZStack(alignment: .leading) {
                Color.clear
                    .allowsHitTesting(false)
                if let previousPage {
                    NotchWingButton(
                        title: previousPage.title,
                        direction: .leading,
                        helpText: "Go to \(previousPage.title) (swipe right)",
                        accessibilityLabel: "Go to \(previousPage.title)"
                    ) {
                        presenter.setIdlePage(previousPage)
                    }
                    .padding(.leading, outerInset)
                    .padding(.trailing, innerInset)
                    .transition(.opacity)
                }
            }
            .frame(width: wingWidth, height: IslandState.collapsedDefaultHeight)

            Color.clear
                .frame(width: notchWidth, height: IslandState.collapsedDefaultHeight)
                .allowsHitTesting(false)

            ZStack(alignment: .trailing) {
                Color.clear
                    .allowsHitTesting(false)
                if let nextPage {
                    NotchWingButton(
                        title: nextPage.title,
                        direction: .trailing,
                        helpText: "Go to \(nextPage.title) (swipe left)",
                        accessibilityLabel: "Go to \(nextPage.title)"
                    ) {
                        presenter.setIdlePage(nextPage)
                    }
                    .padding(.leading, innerInset)
                    .padding(.trailing, outerInset)
                    .transition(.opacity)
                }
            }
            .frame(width: wingWidth, height: IslandState.collapsedDefaultHeight)
        }
        .frame(width: width, height: IslandState.collapsedDefaultHeight)
        .animation(Motion.content, value: activePage)
    }

    private var transientPageIndicator: some View {
        HStack(spacing: 5) {
            ForEach(availablePages, id: \.self) { page in
                let isActive = page == activePage
                Capsule()
                    .fill(.white.opacity(isActive ? 0.82 : 0.24))
                    .frame(width: isActive ? 12 : 4, height: 4)
            }
        }
        .animation(Motion.micro, value: activePage)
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

    private var clipboardPage: some View {
        ClipboardHistoryView(
            store: clipboard,
            width: width,
            canSwipeLeft: nextPage != nil,
            canSwipeRight: previousPage != nil,
            onSwipeLeft: { stepForward() },
            onSwipeRight: { stepBackward() },
            onBackToUsage: { presenter.setIdlePage(.usage) },
            onStretch: onStretch,
            onStretchReset: onStretchReset
        )
        .background {
            GeometryReader { geometry in
                Color.clear.preference(key: IslandExpandedContentHeightKey.self, value: geometry.size.height)
            }
        }
    }

    private var commandsPage: some View {
        CommandSnippetsView(
            store: commands,
            width: width,
            canSwipeLeft: nextPage != nil,
            canSwipeRight: previousPage != nil,
            onSwipeLeft: { stepForward() },
            onSwipeRight: { stepBackward() },
            onBackToUsage: { presenter.setIdlePage(.usage) },
            onCopiedAndCollapse: { presenter.clickOutside() },
            onStretch: onStretch,
            onStretchReset: onStretchReset
        )
        .background {
            GeometryReader { geometry in
                Color.clear.preference(key: IslandExpandedContentHeightKey.self, value: geometry.size.height)
            }
        }
    }

    private var shelfPage: some View {
        FileShelfView(
            store: shelf,
            width: width,
            canSwipeLeft: nextPage != nil,
            canSwipeRight: previousPage != nil,
            onSwipeLeft: { stepForward() },
            onSwipeRight: { stepBackward() },
            onBackToUsage: { presenter.setIdlePage(.usage) },
            onStretch: onStretch,
            onStretchReset: onStretchReset
        )
        .background {
            GeometryReader { geometry in
                Color.clear.preference(key: IslandExpandedContentHeightKey.self, value: geometry.size.height)
            }
        }
    }

    private var usageContent: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            VStack(spacing: 10) {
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
                Rectangle().fill(.white.opacity(Design.hairline)).frame(height: 1)
                HStack(alignment: .center, spacing: Design.spacingM) {
                    compactProviderColumn(
                        name: "Claude", icon: "claude",
                        value: claude.error == nil ? claude.primaryRemaining : nil,
                        reset: claude.error == nil ? claude.primaryResetAt : nil,
                        weekly: claude.error == nil ? claude.secondaryRemaining : nil,
                        weeklyReset: claude.error == nil ? claude.secondaryResetAt : nil,
                        status: claude.error ?? (claude.isConfigured ? "Loading…" : "Run `claude` to sign in"),
                        isConfigured: claude.isConfigured,
                        hasError: claude.error != nil,
                        showWeekly: true, now: context.date,
                        onRetry: { claude.refreshNow() }
                    )
                    Rectangle().fill(.white.opacity(Design.hairline)).frame(width: 1, height: 54)
                    compactProviderColumn(
                        name: "Antigravity", icon: "antigravity",
                        value: antigravity.error == nil ? antigravity.primaryRemaining : nil,
                        reset: antigravity.error == nil ? antigravity.primaryResetAt : nil,
                        weekly: antigravity.error == nil ? antigravity.secondaryRemaining : nil,
                        weeklyReset: antigravity.error == nil ? antigravity.secondaryResetAt : nil,
                        status: antigravity.error ?? (antigravity.isConfigured ? "Loading…" : "Install `agy` CLI"),
                        isConfigured: antigravity.isConfigured,
                        hasError: antigravity.error != nil,
                        showWeekly: true, now: context.date,
                        onRetry: { antigravity.refreshNow() }
                    )
                }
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

    /// Dedicated Battery page (3rd notch page): Keep Awake strip and Mac
    /// battery first, followed by connected Bluetooth / USB / Wi-Fi devices so
    /// the Usage card stays clean.
    private var batteryPage: some View {
        let hasDevices = devices.isEnabled && (devices.macBattery != nil || !devices.devices.isEmpty)
        return VStack(alignment: .leading, spacing: 10) {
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
                    IslandHaptics.trigger(.alignment)
                    batteryRefreshSpin += 360
                    devices.refresh()
                    if keepAwake.isEnabled {
                        keepAwake.refreshNow()
                    }
                } label: {
                    Image(systemName: "arrow.triangle.2.circlepath")
                        .font(.system(size: 10, weight: .semibold))
                        .rotationEffect(.degrees(batteryRefreshSpin))
                        .animation(reduceMotion ? nil : .easeInOut(duration: 0.55), value: batteryRefreshSpin)
                        .foregroundStyle(.white.opacity(isBatteryRefreshHovered ? 0.96 : 0.65))
                        .frame(width: 20, height: 20)
                        .background(Circle().fill(.white.opacity(isBatteryRefreshHovered ? 0.1 : 0)))
                        .contentShape(Circle())
                }
                .buttonStyle(IslandMicroPressButtonStyle(pressedScale: 0.88))
                .onHover { isBatteryRefreshHovered = $0 }
                .animation(Motion.micro, value: isBatteryRefreshHovered)
                .padding(-3)
                .help("Refresh battery levels")
                .accessibilityLabel("Refresh battery levels")
            }

            if keepAwake.isEnabled {
                KeepAwakeStripView(store: keepAwake)
            }

            if hasDevices {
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
                }
            } else if !keepAwake.isEnabled && devices.macBattery == nil && devices.devices.isEmpty {
                Text("No battery devices connected")
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.6))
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
            hoveredBatteryDeviceID = nil
            isBatteryRefreshHovered = false
        }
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
        let isHovered = hoveredBatteryDeviceID == device.id
        let cellCaption = multiCellCaption(for: device)
        return HStack(spacing: 8) {
            Image(systemName: deviceSymbolName(for: device))
                .font(.system(size: 13))
                .foregroundStyle(.white.opacity(0.85))
                .frame(width: 20)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 1.5) {
                Text(device.name)
                    .font(.system(size: 11, weight: .medium))
                    .lineLimit(1)
                    .truncationMode(.tail)
                if let cellCaption {
                    Text(cellCaption)
                        .font(.mono(8.5))
                        .foregroundStyle(.white.opacity(0.5))
                        .lineLimit(1)
                }
            }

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
                    .contentTransition(.numericText())
                    .animation(Motion.value, value: percent)
            } else {
                Text("—")
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.5))
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(.white.opacity(isHovered ? 0.06 : 0))
        )
        .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        .onHover { hovering in
            if hovering {
                hoveredBatteryDeviceID = device.id
            } else if hoveredBatteryDeviceID == device.id {
                hoveredBatteryDeviceID = nil
            }
        }
        .animation(Motion.micro, value: isHovered)
        .padding(.horizontal, -6)
        .padding(.vertical, -3)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(deviceBatteryLabel(device))
    }

    private func multiCellCaption(for device: DeviceBattery) -> String? {
        guard device.leftPercent != nil || device.rightPercent != nil else { return nil }
        var parts: [String] = []
        if let left = device.leftPercent { parts.append("L \(left)%") }
        if let right = device.rightPercent { parts.append("R \(right)%") }
        if let casePercent = device.casePercent { parts.append("Case \(casePercent)%") }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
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
                        .animation(Motion.value, value: ringColor)
                }
                Text(percentage(value))
                    .font(.mono(8, weight: .semibold))
                    .foregroundStyle(isLowQuota ? ringColor : .white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .contentTransition(.numericText())
                    .animation(Motion.value, value: value)
                    .animation(Motion.value, value: ringColor)
            }
            .frame(width: 36, height: 36)
            .accessibilityHidden(true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())

        if canConnect {
            ActionableProviderColumnButton {
                onOpenUsageSettings?()
            } content: {
                columnContent
            }
            .help(helpText)
            .accessibilityElement(children: .combine)
            .accessibilityLabel("\(name), not connected")
            .accessibilityHint("Opens Usage Settings")
        } else if canRetry {
            ActionableProviderColumnButton {
                onRetry()
            } content: {
                columnContent
            }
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
