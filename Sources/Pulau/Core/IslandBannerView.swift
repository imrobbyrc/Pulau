import AppKit
import SwiftUI

/// The rounded island grows from the notch and shrinks before the panel hides.
struct IslandBannerView: View {
    @ObservedObject var presenter: BannerPresenter
    @ObservedObject var glm: GLMUsageStore
    @ObservedObject var codex: CodexUsageStore
    @ObservedObject var sessionCenter: PiSessionCenterStore
    let notchWidth: CGFloat
    private let islandWidth: CGFloat = 360
    private let contentHeight: CGFloat = 52

    var body: some View {
        ZStack(alignment: .top) {
            if let alert = presenter.quotaAlert {
                QuotaLiquidAlert(alert: alert, state: presenter.state, notchWidth: notchWidth)
            } else {
                surface
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    @ViewBuilder
    private var surface: some View {
        let expanded = presenter.state == .full
        let request = presenter.agentRequest
        let contentDriven = expanded && presenter.note == nil && request == nil
        VStack(spacing: 0) {
            // Keep the real notch line clear so the surface reads as growing out of it.
            Color.clear.frame(height: presenter.note != nil && request == nil ? 30 : 40)
            if let request {
                PiRequestContentView(store: sessionCenter, request: request) {
                    SessionCenterWindowController.show(store: sessionCenter)
                }
                .frame(width: islandWidth - 20, height: max(0, presenter.presentationHeight - 40))
                .transition(.opacity)
            } else if let note = presenter.note {
                bannerContent(note)
                    .frame(width: islandWidth - 32, height: contentHeight)
                    .opacity(expanded ? 1 : 0)
                    .allowsHitTesting(expanded)
                    .contentShape(Rectangle())
                    .onTapGesture { presenter.handleNotificationTap() }
                    .accessibilityAddTraits(.isButton)
                    .accessibilityHint("Opens the notification's source app")
                    .accessibilityHidden(!expanded)
            } else if expanded {
                usageContent.transition(.opacity)
            }
        }
        .frame(width: presenter.state.width,
               height: request != nil ? presenter.presentationHeight : (contentDriven ? nil : presenter.state.height(
                   notification: presenter.note != nil,
                   expandedHeight: presenter.expandedHeight,
                   collapsedHeight: presenter.collapsedHeight
               )),
               alignment: .top)
        .overlay(alignment: .top) {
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
            .frame(width: presenter.state.width, height: presenter.collapsedHeight)
            .clipped()
        }
        .background {
            let radius = expanded ? presenter.bottomCornerRadius : presenter.collapsedBottomCornerRadius
            let shape = IslandShape(radius: radius)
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
                GlassSurface(look: presenter.look, shape: shape)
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
                PrivateGlassBackdrop(radius: radius)
            }
            if presenter.look != .solid {
                shape.fill(.black)
                    .opacity(presenter.state == .minimal ? 1 : 0)
            }
        }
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

    private var usageContent: some View {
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
            .frame(
                width: islandWidth - presenter.expandedHorizontalPadding * 2,
                height: presenter.expandedHeight - 40 - presenter.expandedVerticalPadding * 2,
                alignment: .center
            )
            .padding(.horizontal, presenter.expandedHorizontalPadding)
            .padding(.vertical, presenter.expandedVerticalPadding)
            .frame(width: islandWidth, height: presenter.expandedHeight - 40, alignment: .center)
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
            .frame(maxWidth: .infinity, alignment: .leading)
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
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .help(value == nil ? status : "\(name): remaining usage")
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(name), 5 hour remaining \(percentage(value))\(showWeekly ? ", 1 week remaining \(percentage(weekly))" : "")")
    }

    private func percentage(_ value: Double?) -> String {
        value.map { "\(Int($0.rounded()))%" } ?? "—"
    }

    private func bannerContent(_ notification: PulauNotification) -> some View {
        HStack(spacing: Design.spacingM) {
            appIcon(for: notification)
                .frame(width: 26, height: 26)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                .shadow(color: .black.opacity(0.9), radius: 2, y: 1)
            VStack(alignment: .leading, spacing: 2) {
                Text(notification.title)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text(subtitle(notification))
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.8))
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .padding(.horizontal, Design.spacingXL)
        .shadow(color: .black.opacity(0.7), radius: 3, y: 1)
        .preferredColorScheme(.dark)
    }

    /// Subtitle line: the body, falling back to the app name when there is none.
    private func subtitle(_ notification: PulauNotification) -> String {
        notification.body.isEmpty ? notification.app : notification.body
    }

    private func appIcon(for notification: PulauNotification) -> some View {
        let image = NSWorkspace.shared.urlForApplication(withBundleIdentifier: notification.app)
            .map { NSWorkspace.shared.icon(forFile: $0.path) }
        return Group {
            if let image {
                Image(nsImage: image).resizable().scaledToFit()
            } else {
                Image(systemName: "bell.fill")
                    .font(.system(size: 15, weight: .medium))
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
        mask.addPath(IslandShape(radius: 7).path(in: CGRect(x: 220 - notchWidth / 2, y: 0, width: notchWidth, height: 32)))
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
    var radius: CGFloat
    var insetAmount: CGFloat = 0
    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(radius, insetAmount) }
        set { radius = newValue.first; insetAmount = newValue.second }
    }

    func inset(by amount: CGFloat) -> some InsettableShape {
        var shape = self
        shape.insetAmount += amount
        return shape
    }

    func path(in rect: CGRect) -> Path {
        let rect = rect.insetBy(dx: insetAmount, dy: insetAmount)
        let flare: CGFloat = 20
        let shoulder: CGFloat = 18
        let left = rect.minX + flare, right = rect.maxX - flare
        let r = min(radius, (rect.height - shoulder) / 2, (right - left) / 2)
        let k: CGFloat = 0.55228475
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        p.addCurve(to: CGPoint(x: right, y: rect.minY + shoulder),
                   control1: CGPoint(x: rect.maxX - flare * k, y: rect.minY),
                   control2: CGPoint(x: right, y: rect.minY + shoulder * (1 - k)))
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
                   control1: CGPoint(x: left, y: rect.minY + shoulder * (1 - k)),
                   control2: CGPoint(x: rect.minX + flare * k, y: rect.minY))
        p.closeSubpath()
        return p
    }
}
