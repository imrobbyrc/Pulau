import AppKit
import SwiftUI

private struct IslandPreviewContentHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

private struct IslandPreviewContentWidthKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

private struct IslandRequestContentHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

private struct IslandExpandedContentHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

private struct IslandExpandedContentWidthKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

/// The rounded island grows from the notch and shrinks before the panel hides.
struct IslandBannerView: View {
    @ObservedObject var presenter: BannerPresenter
    @ObservedObject var glm: GLMUsageStore
    @ObservedObject var codex: CodexUsageStore
    @ObservedObject var sessionCenter: PiSessionCenterStore
    let geometryPreview: IslandGeometryPreviewStore
    let notchWidth: CGFloat
    let onPresentationSizeChange: () -> Void
    private var maximumSurfaceWidth: CGFloat {
        max(1, (NSScreen.main?.visibleFrame.width ?? 1200) - 80)
    }
    private var islandWidth: CGFloat {
        presenter.presentationWidth(minimum: notchWidth, maximum: maximumSurfaceWidth)
    }

    var body: some View {
        ZStack(alignment: .top) {
            if let alert = presenter.quotaAlert {
                QuotaLiquidAlert(alert: alert, state: presenter.state, notchWidth: notchWidth)
            } else {
                surface
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .onChange(of: geometryPreview.previewHeight) { _, _ in onPresentationSizeChange() }
        .onChange(of: geometryPreview.panelWidth) { _, _ in onPresentationSizeChange() }
        .onChange(of: presenter.presentationHeight) { _, _ in onPresentationSizeChange() }
        .onChange(of: presenter.measuredExpandedContentWidth) { _, _ in onPresentationSizeChange() }
        .onChange(of: presenter.state) { _, _ in onPresentationSizeChange() }
        .onChange(of: presenter.quotaAlert) { _, _ in onPresentationSizeChange() }
    }

    @ViewBuilder
    private var surface: some View {
        let previewActive = geometryPreview.isActive
        let expanded = previewActive ? geometryPreview.mode == .expandedRequest : presenter.state == .full
        let request = presenter.agentRequest
        let contentDriven = expanded && !previewActive
        let surfaceWidth = previewActive ? CGFloat(geometryPreview.previewWidth) : islandWidth
        let previewContentWidth = geometryPreview.hasMeasuredContentWidth
            ? max(1, CGFloat(geometryPreview.previewWidth) - 2 * Design.islandShoulderInset)
            : nil
        let contentWidth: CGFloat? = presenter.measuredExpandedContentWidth.flatMap {
            $0 + 2 * Design.islandShoulderInset >= maximumSurfaceWidth
                ? max(1, maximumSurfaceWidth - 2 * Design.islandShoulderInset)
                : nil
        }
        let surfaceHeight: CGFloat? = previewActive
            ? geometryPreview.previewHeight
            : (contentDriven ? nil : presenter.collapsedHeight)
        VStack(spacing: 0) {
            if previewActive {
                switch geometryPreview.mode {
                case .expandedRequest:
                    Color.clear.frame(height: Design.notchContentTopClearance)
                    if geometryPreview.expandedLook == .agentSession {
                        PiRequestContentView(
                            store: sessionCenter,
                            request: geometryPreview.sampleRequest,
                            onOpenSessions: {},
                            contentPadding: EdgeInsets(
                                top: CGFloat(geometryPreview.topPadding),
                                leading: CGFloat(geometryPreview.horizontalPadding),
                                bottom: CGFloat(geometryPreview.bottomPadding),
                                trailing: CGFloat(geometryPreview.horizontalPadding)
                            ),
                            isPreview: true,
                            islandContent: true,
                            previewIconSize: CGFloat(geometryPreview.iconSize),
                            previewMaxDetailsHeight: geometryPreview.maximumDetailsHeight,
                            contentWidth: previewContentWidth,
                            onNaturalHeightChange: { geometryPreview.updateContentHeight($0) },
                            onNaturalWidthChange: { geometryPreview.updateContentWidth($0) }
                        )
                        .frame(width: previewContentWidth)
                        .fixedSize(horizontal: previewContentWidth == nil, vertical: true)
                        .transition(.opacity)
                    } else {
                        bannerContent(geometryPreview.sampleNotification, lineLimit: 2, iconSize: CGFloat(geometryPreview.iconSize))
                            .padding(.horizontal, CGFloat(geometryPreview.horizontalPadding))
                            .padding(.top, CGFloat(geometryPreview.topPadding))
                            .padding(.bottom, CGFloat(geometryPreview.bottomPadding))
                            .frame(width: previewContentWidth)
                            .fixedSize(horizontal: previewContentWidth == nil, vertical: true)
                            .background {
                                GeometryReader { geometry in
                                    Color.clear.preference(key: IslandPreviewContentHeightKey.self, value: geometry.size.height)
                                    Color.clear.preference(key: IslandPreviewContentWidthKey.self, value: geometry.size.width)
                                }
                            }
                            .transition(.opacity)
                    }
                case .minimal:
                    minimalPreviewContent
                case .hidden:
                    EmptyView()
                }
            } else if expanded {
                // Keep the real notch line clear so the surface reads as growing from it.
                Color.clear.frame(height: Design.notchContentTopClearance)
                if let request {
                    PiRequestContentView(
                        store: sessionCenter,
                        request: request,
                        onOpenSessions: { SessionCenterWindowController.show(store: sessionCenter) },
                        contentPadding: Design.expandedContentPadding,
                        islandContent: true,
                        contentWidth: contentWidth,
                        onNaturalWidthChange: { presenter.updateMeasuredExpandedContentWidth($0); onPresentationSizeChange() }
                    )
                    .frame(width: contentWidth ?? max(1, surfaceWidth - 2 * Design.islandShoulderInset))
                    .fixedSize(horizontal: contentWidth == nil, vertical: true)
                    .background {
                        GeometryReader { geometry in
                            Color.clear.preference(key: IslandRequestContentHeightKey.self, value: geometry.size.height)
                        }
                    }
                    .transition(.opacity)
                } else if let note = presenter.note {
                    let notificationBodyWidth = max(1, surfaceWidth - 2 * Design.islandShoulderInset)
                    let notificationBodyHeight = max(1, Design.notificationExpandedHeight - Design.notchContentTopClearance)
                    bannerContent(note, lineLimit: 2, titleLineLimit: 1, iconSize: 28)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                        .padding(Design.expandedContentPadding)
                        .frame(width: notificationBodyWidth, height: notificationBodyHeight, alignment: .leading)
                        .opacity(expanded ? 1 : 0)
                        .allowsHitTesting(expanded)
                        .contentShape(Rectangle())
                        .onTapGesture { presenter.handleNotificationTap() }
                        .accessibilityAddTraits(.isButton)
                        .accessibilityHint("Opens the notification's source app")
                        .accessibilityHidden(!expanded)
                } else {
                    usageContent(width: contentWidth).transition(.opacity)
                }
            }
        }
        .frame(width: surfaceWidth, height: surfaceHeight, alignment: .top)
        .onPreferenceChange(IslandPreviewContentHeightKey.self) { contentHeight in
            guard geometryPreview.expandedLook == .pushNotification, contentHeight > 0 else { return }
            geometryPreview.updateContentHeight(contentHeight - CGFloat(geometryPreview.topPadding + geometryPreview.bottomPadding))
        }
        .onPreferenceChange(IslandPreviewContentWidthKey.self) { contentWidth in
            guard geometryPreview.expandedLook == .pushNotification, !geometryPreview.hasMeasuredContentWidth, contentWidth > 0 else { return }
            geometryPreview.updateContentWidth(contentWidth - CGFloat(geometryPreview.horizontalPadding * 2))
            onPresentationSizeChange()
        }
        .onPreferenceChange(IslandRequestContentHeightKey.self) {
            presenter.updateMeasuredRequestHeight($0 + Design.notchContentTopClearance)
            onPresentationSizeChange()
        }
        .onPreferenceChange(IslandExpandedContentHeightKey.self) {
            presenter.updateMeasuredExpandedHeight($0 + Design.notchContentTopClearance)
            onPresentationSizeChange()
        }
        .onPreferenceChange(IslandExpandedContentWidthKey.self) { width in
            guard width > 0,
                  (presenter.measuredExpandedContentWidth ?? 0) < maximumSurfaceWidth else { return }
            presenter.updateMeasuredExpandedContentWidth(width)
            onPresentationSizeChange()
        }
        .overlay(alignment: .top) {
            if !previewActive {
                Button(action: presenter.expandFromView) {
                    HStack(spacing: 0) {
                        minimalProvider(icon: "codex", name: "Codex", value: codex.error == nil ? codex.fiveHourRemaining : nil)
                        Spacer(minLength: 185)
                        minimalProvider(icon: "zai", name: "GLM", value: glm.error == nil ? glm.fiveHourRemainingPercent : nil)
                    }
                    .frame(width: islandWidth - 40, height: presenter.collapsedHeight)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Show agent usage details")
                .opacity(presenter.state == .minimal ? 1 : 0)
                .allowsHitTesting(presenter.state != .full && presenter.note == nil)
                .accessibilityHidden(presenter.state == .full || presenter.note != nil)
                .frame(width: islandWidth, height: presenter.collapsedHeight)
                .clipped()
            }
        }
        .background {
            let topRadius = previewActive
                ? CGFloat(geometryPreview.previewTopCornerRadius)
                : IslandState.expandedDefaultRadius
            let bottomRadius = previewActive
                ? CGFloat(geometryPreview.previewBottomCornerRadius)
                : (expanded ? presenter.bottomCornerRadius : presenter.collapsedBottomCornerRadius)
            let shape = IslandShape(topRadius: topRadius, bottomRadius: bottomRadius)
            if presenter.look != .systemExperimental {
                ZStack {
                    shape.fill(.black)
                        .shadow(color: .black.opacity(expanded ? 0.25 : 0), radius: 12, y: 12)
                    shape.fill(.black)
                        .shadow(color: .black.opacity(expanded ? 0.25 : 0), radius: 5, y: 4)
                    shape.blendMode(.destinationOut)
                }
                .compositingGroup()
            }
            switch presenter.look {
            case .glassy:
                GlassSurface(look: presenter.look, shape: shape, topRadius: topRadius, bottomRadius: bottomRadius)
                // Opaque through the notch band, then a seamless fade into the
                // native glass below — multi-stop S-curve so the transition
                // reads organic, not boxy.
                shape.fill(.black)
                    .mask(
                        LinearGradient(
                            stops: [
                                .init(color: .black, location: 0),
                                .init(color: .black, location: 0.31),
                                .init(color: .black.opacity(0.9), location: 0.4),
                                .init(color: .black.opacity(0.62), location: 0.5),
                                .init(color: .black.opacity(0.32), location: 0.6),
                                .init(color: .black.opacity(0.12), location: 0.7),
                                .init(color: .black.opacity(0), location: 0.8),
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
            case .solid:
                shape.fill(.black)
            case .systemExperimental:
                PrivateGlassBackdrop(topRadius: topRadius, bottomRadius: bottomRadius)
            }
            if presenter.look != .solid {
                shape.fill(.black)
                    .opacity(presenter.state == .minimal ? 1 : 0)
            }
        }
    }

    private var minimalPreviewContent: some View {
        let codexValue = codex.error == nil ? codex.fiveHourRemaining : nil
        let glmValue = glm.error == nil ? glm.fiveHourRemainingPercent : nil
        let codexText = previewPercentage(codexValue)
        let glmText = previewPercentage(glmValue)
        return HStack(spacing: 4) {
            ProviderIcon(name: "codex", size: CGFloat(geometryPreview.iconSize))
            Text(codexText)
            Spacer(minLength: 8)
            ProviderIcon(name: "zai", size: CGFloat(geometryPreview.iconSize))
            Text(glmText)
        }
        .font(.system(size: 10, weight: .semibold, design: .monospaced))
        .foregroundStyle(.white)
        .padding(.horizontal, CGFloat(geometryPreview.minimalHorizontalPadding))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Minimal preview: Codex \(codexText), GLM \(glmText)")
    }

    private func previewPercentage(_ value: Double?) -> String {
        value.map { "\(Int($0.rounded()))%" } ?? "n/a"
    }

    private func minimalProvider(icon: String, name: String, value: Double?) -> some View {
        HStack(spacing: 4) {
            ProviderIcon(name: icon, size: 14)
            Text(percentage(value))
                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                .lineLimit(1)
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(name), 5 hour remaining \(percentage(value))")
    }

    private func usageContent(width: CGFloat?) -> some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            HStack(alignment: .top, spacing: 14) {
                    providerColumn(name: "Codex", icon: "codex",
                                   value: codex.error == nil ? codex.fiveHourRemaining : nil,
                                   reset: codex.error == nil ? codex.primaryResetAt : nil,
                                   weekly: codex.error == nil ? codex.secondaryRemaining : nil,
                                   weeklyReset: codex.error == nil ? codex.secondaryResetAt : nil,
                                   status: codex.error ?? (codex.signInState == .signingIn ? "Signing in…" : "Sign in via menu"),
                                   showWeekly: true, now: context.date)
                    Rectangle().fill(.white.opacity(0.16)).frame(width: 1)
                    providerColumn(name: "GLM", icon: "zai",
                                   value: glm.error == nil ? glm.fiveHourRemainingPercent : nil,
                                   reset: glm.error == nil ? glm.fiveHourResetAt : nil,
                                   weekly: nil, weeklyReset: nil,
                                   status: glm.error ?? (glm.hasKey ? "Loading…" : "Set API key via menu"),
                                   showWeekly: false, now: context.date)
            }
            .padding(Design.expandedContentPadding)
            .frame(width: width, alignment: .center)
            .fixedSize(horizontal: width == nil, vertical: true)
            .background {
                GeometryReader { geometry in
                    Color.clear.preference(key: IslandExpandedContentHeightKey.self, value: geometry.size.height)
                    Color.clear.preference(key: IslandExpandedContentWidthKey.self, value: geometry.size.width)
                }
            }
            .foregroundStyle(.white)
            .monospacedDigit()
            .preferredColorScheme(.dark)
        }
    }

    private func providerColumn(name: String, icon: String, value: Double?, reset: Date?, weekly: Double?, weeklyReset: Date?, status: String, showWeekly: Bool, now: Date) -> some View {
        HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 5) {
                    ProviderIcon(name: icon)
                    Text(name.uppercased())
                        .font(.mono(9, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.7))
                }
                HStack(spacing: 3) {
                    if value == nil {
                        Text(status).lineLimit(1).truncationMode(.tail)
                    } else {
                        Text("5h")
                        if let reset, let countdown = ResetCountdown.text(until: reset, now: now) {
                            Text("· ↻ \(countdown)")
                        }
                    }
                }
                .font(.mono(9))
                .foregroundStyle(.white.opacity(0.7))
                if showWeekly {
                    Rectangle().fill(.white.opacity(0.16)).frame(height: 1)
                    HStack(spacing: 4) {
                        Text("1w")
                        Text(percentage(weekly))
                        if let weeklyReset, let countdown = ResetCountdown.text(until: weeklyReset, now: now), weekly != nil {
                            Text(countdown).foregroundStyle(.white.opacity(0.6))
                        }
                    }
                    .font(.mono(9))
                    .lineLimit(1)
                }
            }
            ZStack {
                Circle().stroke(.white.opacity(0.17), lineWidth: 3)
                if let value {
                    Circle().trim(from: 0, to: min(1, max(0, value / 100)))
                        .stroke(.white.opacity(0.9), style: StrokeStyle(lineWidth: 3, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                }
                Text(percentage(value))
                    .font(.mono(9, weight: .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .frame(width: 44, height: 44)
            .accessibilityHidden(true)
        }
        .help(value == nil ? status : "\(name): remaining usage")
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(name), 5 hour remaining \(percentage(value))\(showWeekly ? ", 1 week remaining \(percentage(weekly))" : "")")
    }

    private func percentage(_ value: Double?) -> String {
        value.map { "\(Int($0.rounded()))%" } ?? "—"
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
                Text(notification.title)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(titleLineLimit ?? lineLimit)
                Text(subtitle(notification))
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.8))
                    .lineLimit(lineLimit)
            }
        }
        .shadow(color: .black.opacity(0.7), radius: 3, y: 1)
        .preferredColorScheme(.dark)
    }

    /// Subtitle line: the body, falling back to the app name when there is none.
    private func subtitle(_ notification: PulauNotification) -> String {
        notification.body.isEmpty ? notification.app : notification.body
    }

    private func appIcon(for notification: PulauNotification, iconSize: CGFloat? = nil) -> some View {
        Group {
            switch NotificationIconSource.resolve(bundleIdentifier: notification.app) {
            case .application(let appURL):
                Image(nsImage: NSWorkspace.shared.icon(forFile: appURL.path))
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

struct QuotaLiquidAlert: View {
    private let alert: QuotaAlert
    let state: IslandState
    let notchWidth: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var phaseStart = Date.now
    @State private var from: CGFloat = 0
    @State private var target: CGFloat = 0
    @State private var animationPaused = false

    init(alert: QuotaAlert, state: IslandState, notchWidth: CGFloat) {
        self.alert = alert
        self.state = state
        self.notchWidth = notchWidth
    }

    static let duration = 2.0
    static let diameter: CGFloat = 23.04
    static let bubbleWidth: CGFloat = 28
    static let bubbleHeight: CGFloat = 20
    static let bubbleRadius: CGFloat = 7

    private static var bubbleRect: CGRect {
        CGRect(x: 0, y: (32 - bubbleHeight) / 2, width: bubbleWidth, height: bubbleHeight)
    }

    private static func bubblePath(centerX: CGFloat) -> Path {
        var rect = bubbleRect
        rect.origin.x = centerX - bubbleWidth / 2
        return Path(roundedRect: rect, cornerSize: CGSize(width: bubbleRadius, height: bubbleRadius), style: .continuous)
    }
    static func progress(elapsed: TimeInterval, closing: Bool) -> CGFloat {
        let t = min(1, max(0, elapsed / duration))
        return CGFloat(closing ? 1 - t : t)
    }

    static func spread(_ progress: CGFloat) -> CGFloat {
        let t = min(1, max(0, (progress - 0.12) / 0.88))
        return t * t * (3 - 2 * t)
    }

    static func restingX(notchWidth: CGFloat) -> CGFloat {
        let edge = 220 + notchWidth / 2
        return edge - 20 + diameter / 2 + (55.5 - diameter / 2) * 0.7
    }

    static func outsideNotch(notchWidth: CGFloat) -> Path {
        var mask = Path(CGRect(x: 0, y: 0, width: 440, height: 72))
        mask.addPath(IslandShape(topRadius: 20, bottomRadius: 7).path(in: CGRect(x: 220 - notchWidth / 2, y: 0, width: notchWidth, height: 32)))
        return mask
    }

    static func bridge(circleX: CGFloat, notchWidth: CGFloat) -> Path {
        let start = 220 + notchWidth / 2 - 20
        let end = circleX - bubbleWidth / 2 + 6
        let gap = end - start
        let finalGap = restingX(notchWidth: notchWidth) - bubbleWidth / 2 + 6 - start
        let breakGap = finalGap * 0.88
        let pinchStart = breakGap * 0.75
        guard gap > 0, gap < breakGap else { return Path() }
        let t = min(1, max(0, (gap - pinchStart) / (breakGap - pinchStart)))
        let pinch = 1 - t * t * (3 - 2 * t)
        let halfBase = 15 * pinch
        let halfNeck = min(diameter / 2 - 0.5, 300.0 / 31.0) * pinch
        var path = Path()
        path.move(to: CGPoint(x: start, y: 16 - halfBase))
        path.addCurve(to: CGPoint(x: end, y: 16 - halfNeck),
                      control1: CGPoint(x: start + gap * 0.4, y: 16 - halfBase),
                      control2: CGPoint(x: end - gap * 0.35, y: 16 - halfNeck))
        path.addLine(to: CGPoint(x: end, y: 16 + halfNeck))
        path.addCurve(to: CGPoint(x: start, y: 16 + halfBase),
                      control1: CGPoint(x: end - gap * 0.35, y: 16 + halfNeck),
                      control2: CGPoint(x: start + gap * 0.4, y: 16 + halfBase))
        path.closeSubpath()
        return path
    }

    var body: some View {
        TimelineView(.animation(paused: animationPaused)) { timeline in
            let amount = Self.progress(elapsed: timeline.date.timeIntervalSince(phaseStart), closing: false)
            let progress = reduceMotion ? 1.0 : from + (target - from) * amount
            let spread = Self.spread(progress)
            let origin = 220 + notchWidth / 2 - 20 - Self.diameter / 2
            let restingX = Self.restingX(notchWidth: notchWidth)
            let circleX = origin + (restingX - origin) * spread
            ZStack(alignment: .topLeading) {
                Canvas { context, _ in
                    context.clip(to: Self.outsideNotch(notchWidth: notchWidth), style: FillStyle(eoFill: true))
                    if reduceMotion {
                        context.fill(Self.bubblePath(centerX: restingX), with: .color(.black))
                    } else if progress > 0 {
                        context.fill(Self.bridge(circleX: circleX, notchWidth: notchWidth), with: .color(.black))
                        context.fill(Self.bubblePath(centerX: circleX), with: .color(.black))
                    }
                }
                .accessibilityHidden(true)
                bubbleContent
                .foregroundStyle(.white)
                .frame(width: Self.bubbleWidth, height: Self.bubbleHeight)
                .offset(x: (reduceMotion ? restingX : circleX) - Self.bubbleWidth / 2, y: (32 - Self.bubbleHeight) / 2)
                .opacity(min(1, max(0, (spread - 0.8) / 0.15)))
            }
            .frame(width: 440, height: 72)
        }
        .opacity(reduceMotion && state != .full ? 0 : 1)
        .onAppear {
            from = 0
            target = state == .full ? 1 : 0
            phaseStart = .now
        }
        .onChange(of: state) { old, new in
            guard old != new else { return }
            let amount = Self.progress(elapsed: Date.now.timeIntervalSince(phaseStart), closing: false)
            from += (target - from) * amount
            target = new == .full ? 1 : 0
            phaseStart = .now
        }
        .task(id: state == .full) {
            animationPaused = false
            do { try await Task.sleep(for: .seconds(Self.duration + 0.05)) } catch { return }
            animationPaused = true
        }
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
    }

    private var bubbleContent: some View {
        VStack(spacing: 0) {
            ProviderIcon(name: alert.provider == .glm ? "zai" : "codex", size: 8)
            Text("\(alert.remaining)%")
                .font(.system(size: 7, weight: .bold, design: .monospaced))
        }
    }

    private var accessibilityText: String {
        "\(alert.provider == .glm ? "GLM" : "Codex"), 5 hour remaining \(alert.remaining) percent"
    }
}

private struct ProviderIcon: View {
    let name: String
    var size: CGFloat = 24

    var body: some View {
        Group {
            if let url = Bundle.module.url(forResource: name, withExtension: "svg", subdirectory: "ProviderIcons"),
               let image = NSImage(contentsOf: url) {
                Image(nsImage: image).renderingMode(.template).resizable().scaledToFit()
            } else {
                Image(systemName: "circle.dashed").resizable().scaledToFit()
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// A top-edge bridge with concave shoulders and continuous-looking lower corners.
struct IslandShape: InsettableShape {
    var topRadius: CGFloat
    var bottomRadius: CGFloat
    var insetAmount: CGFloat = 0
    var animatableData: AnimatablePair<AnimatablePair<CGFloat, CGFloat>, CGFloat> {
        get { AnimatablePair(AnimatablePair(topRadius, bottomRadius), insetAmount) }
        set {
            topRadius = newValue.first.first
            bottomRadius = newValue.first.second
            insetAmount = newValue.second
        }
    }

    init(topRadius: CGFloat = 20, bottomRadius: CGFloat) {
        self.topRadius = topRadius
        self.bottomRadius = bottomRadius
    }

    func inset(by amount: CGFloat) -> some InsettableShape {
        var shape = self
        shape.insetAmount += amount
        return shape
    }

    func path(in rect: CGRect) -> Path {
        let rect = rect.insetBy(dx: insetAmount, dy: insetAmount)
        let flare = Design.islandShoulderInset
        let shoulder: CGFloat = 18
        let left = rect.minX + flare, right = rect.maxX - flare
        let r = min(bottomRadius, (rect.height - shoulder) / 2, (right - left) / 2)
        let topCurveX = min(max(topRadius, 0), flare)
        let topCurveY = min(max(topRadius, 0), shoulder)
        let k: CGFloat = 0.55228475
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        p.addCurve(to: CGPoint(x: right, y: rect.minY + shoulder),
                   control1: CGPoint(x: rect.maxX - topCurveX * k, y: rect.minY),
                   control2: CGPoint(x: right, y: rect.minY + shoulder - topCurveY * (1 - k)))
        p.addLine(to: CGPoint(x: right, y: rect.maxY - r))
        p.addCurve(to: CGPoint(x: right - r, y: rect.maxY),
                   control1: CGPoint(x: right, y: rect.maxY - r * (1 - k)),
                   control2: CGPoint(x: right - r * (1 - k), y: rect.maxY))
        p.addLine(to: CGPoint(x: left + r, y: rect.maxY))
        p.addCurve(to: CGPoint(x: left, y: rect.maxY - r),
                   control1: CGPoint(x: left + r * (1 - k), y: rect.maxY),
                   control2: CGPoint(x: left, y: rect.maxY - r * (1 - k)))
        p.addLine(to: CGPoint(x: left, y: rect.minY + shoulder))
        p.addCurve(to: CGPoint(x: rect.minX, y: rect.minY),
                   control1: CGPoint(x: left, y: rect.minY + shoulder - topCurveY * (1 - k)),
                   control2: CGPoint(x: rect.minX + topCurveX * k, y: rect.minY))
        p.closeSubpath()
        return p
    }
}
