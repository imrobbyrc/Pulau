import AppKit
import SwiftUI

// Motion tokens modeled on NotchIsland: springy open, quicker close, ease
// instead of spring when Reduce Motion is on.
enum Motion {
    static var reduce: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    // Lively open with a controlled settle.
    static var spring: Animation { reduce ? .easeInOut(duration: 0.15) : .spring(response: 0.42, dampingFraction: 0.83) }
    // A finite curve lets the panel hide as soon as the collapse finishes.
    static var dismissDuration: Double { reduce ? 0.1 : 0.2 }
    static func quick(duration: Double) -> Animation { .easeOut(duration: duration) }
}

/// Island look presets selectable from the menu; persisted per launch.
enum IslandLook: String, CaseIterable {
    case glassy
    case solid
    case systemExperimental
}

enum ExpandPreference: String, CaseIterable {
    case `default`, minimal
}

enum IslandState {
    case collapsed, minimal, full

    static let collapsedDefaultWidth: CGFloat = 185
    static let expandedDefaultRadius: CGFloat = 20
    static let collapsedDefaultHeight: CGFloat = 32 // Match the physical notch/menu-bar height.
    static let collapsedDefaultRadius: CGFloat = 18
}

struct QuotaAlert: Equatable {
    let provider: QuotaThresholdTracker.Provider
    let remaining: Int
}

@MainActor
final class BannerPresenter: ObservableObject {
    @Published private(set) var note: PulauNotification?
    @Published private(set) var quotaAlert: QuotaAlert?
    @Published private(set) var agentRequest: PiAgentRequest?
    @Published private(set) var state: IslandState = .collapsed
    @Published var expandPreference: ExpandPreference = .default {
        didSet {
            if note == nil && hovered { showHoverState() }
        }
    }
    @Published private(set) var generation = UUID()
    @Published private(set) var measuredRequestHeight: CGFloat?
    @Published private(set) var measuredExpandedHeight: CGFloat?
    @Published private(set) var measuredExpandedContentWidth: CGFloat?
    private(set) var hovered = false
    /// Click-to-open: invoked when the user taps mirrored banner content. The
    /// watcher resolves the source app by bundle ID and dismisses the banner
    /// only after the app opens successfully.
    var onOpenSourceApp: ((PulauNotification) -> Void)?
    @Published var look: IslandLook = UserDefaults.standard.string(forKey: "islandLook").flatMap(IslandLook.init(rawValue:)) ?? .glassy
    @Published var bottomCornerRadius: CGFloat = IslandState.expandedDefaultRadius
    @Published var collapsedHeight: CGFloat = IslandState.collapsedDefaultHeight
    @Published var collapsedBottomCornerRadius: CGFloat = IslandState.collapsedDefaultRadius

    func present(_ notification: PulauNotification, quotaAlert: QuotaAlert? = nil) {
        if quotaAlert != nil { state = .collapsed }
        measuredExpandedContentWidth = nil
        self.quotaAlert = quotaAlert
        note = notification
        generation = UUID()
    }

    func presentationWidth(minimum: CGFloat, maximum: CGFloat) -> CGFloat {
        let maximum = maximum.isFinite && maximum > 0 ? maximum : IslandState.collapsedDefaultWidth
        guard quotaAlert == nil, state == .full else {
            return min(IslandState.collapsedDefaultWidth, maximum)
        }
        let notchWidth = minimum.isFinite && minimum > 0 ? minimum : IslandState.collapsedDefaultWidth
        let measuredWidth = (note != nil && agentRequest == nil)
            ? Design.notificationBodyWidth
            : measuredExpandedContentWidth
        return Design.expandedSurfaceWidth(
            contentWidth: measuredWidth,
            minimumSurfaceWidth: notchWidth,
            maximumSurfaceWidth: maximum
        )
    }

    var presentationHeight: CGFloat {
        if quotaAlert != nil { return collapsedHeight }
        if let agentRequest {
            let fallback = agentRequest.kind == .approval ? 261 : 203 + min(agentRequest.questions.count, 4) * 58
            return measuredRequestHeight ?? CGFloat(fallback)
        }
        guard state == .full else { return collapsedHeight }
        if note != nil { return Design.notificationExpandedHeight }
        return measuredExpandedHeight ?? Design.notchContentTopClearance
    }

    func updateMeasuredRequestHeight(_ height: CGFloat) {
        measuredRequestHeight = measuredHeight(height, previous: measuredRequestHeight)
    }

    func updateMeasuredExpandedHeight(_ height: CGFloat) {
        measuredExpandedHeight = measuredHeight(height, previous: measuredExpandedHeight)
    }

    func updateMeasuredExpandedContentWidth(_ width: CGFloat) {
        measuredExpandedContentWidth = measuredWidth(width, previous: measuredExpandedContentWidth)
    }

    private func measuredHeight(_ value: CGFloat, previous: CGFloat?) -> CGFloat? {
        guard value.isFinite, value > 0 else { return previous }
        let next = value.rounded(.up)
        return abs((previous ?? 0) - next) >= 1 ? next : previous
    }

    private func measuredWidth(_ value: CGFloat, previous: CGFloat?) -> CGFloat? {
        guard value.isFinite, value > 0 else { return previous }
        let next = value.rounded(.up)
        return abs((previous ?? 0) - next) >= 1 ? next : previous
    }

    func presentAgentRequest(_ request: PiAgentRequest) {
        measuredRequestHeight = nil
        measuredExpandedContentWidth = nil
        agentRequest = request
        if quotaAlert == nil { withAnimation(Motion.spring) { state = .full } }
    }

    func clearAgentRequest() {
        measuredRequestHeight = nil
        measuredExpandedContentWidth = nil
        agentRequest = nil
        if note == nil && quotaAlert == nil {
            if hovered { showHoverState() }
            else { withAnimation(Motion.quick(duration: Motion.dismissDuration)) { state = .collapsed } }
        }
    }

    func expandFromView() {
        withAnimation(Motion.spring) { state = .full }
    }

    /// Click-to-open policy for banner taps: a mirrored notification forwards
    /// the tap to `onOpenSourceApp`. Quota alerts are Pulau's own status (no
    /// source app to open) and ignore taps, as does an empty banner.
    func handleNotificationTap() {
        guard let note, quotaAlert == nil else { return }
        onOpenSourceApp?(note)
    }

    private func showHoverState() {
        withAnimation(Motion.spring) { state = expandPreference == .minimal ? .minimal : .full }
    }

    func setHovered(_ value: Bool) {
        hovered = value
        guard note == nil, agentRequest == nil else { return }
        if value { showHoverState() } else { dismiss() }
    }

    func dismiss(duration: Double = Motion.dismissDuration) {
        guard agentRequest == nil else { return }
        let target: IslandState = note != nil && quotaAlert == nil && hovered
            ? (expandPreference == .minimal ? .minimal : .full)
            : .collapsed
        withAnimation(Motion.quick(duration: duration)) { state = target }
    }

    func clear() {
        measuredExpandedContentWidth = nil
        quotaAlert = nil
        note = nil
        if agentRequest != nil {
            withAnimation(Motion.spring) { state = .full }
        } else if hovered { showHoverState() }
        else if state != .collapsed { withAnimation(Motion.quick(duration: Motion.dismissDuration)) { state = .collapsed } }
    }
}

