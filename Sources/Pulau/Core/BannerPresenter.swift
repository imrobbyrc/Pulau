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

    static let expandedDefaultHeight: CGFloat = 130
    static let expandedDefaultRadius: CGFloat = 34
    static let collapsedDefaultHeight: CGFloat = 33
    static let collapsedDefaultRadius: CGFloat = 18
    static let expandedDefaultHorizontalPadding: CGFloat = 20
    static let expandedDefaultVerticalPadding: CGFloat = 16
    var width: CGFloat { self == .collapsed ? 185 : 360 }

    /// Notification banners stay compact; both island states are adjustable.
    func height(
        notification: Bool,
        expandedHeight: CGFloat = expandedDefaultHeight,
        collapsedHeight: CGFloat = collapsedDefaultHeight
    ) -> CGFloat {
        self == .full ? (notification ? 84 : expandedHeight) : collapsedHeight
    }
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
    private(set) var hovered = false
    /// Click-to-open: invoked when the user taps mirrored banner content. The
    /// watcher resolves the source app by bundle ID and dismisses the banner
    /// only after the app opens successfully.
    var onOpenSourceApp: ((PulauNotification) -> Void)?
    @Published var look: IslandLook = UserDefaults.standard.string(forKey: "islandLook").flatMap(IslandLook.init(rawValue:)) ?? .glassy
    @Published var expandedHeight: CGFloat = IslandState.expandedDefaultHeight
    @Published var bottomCornerRadius: CGFloat = IslandState.expandedDefaultRadius
    @Published var collapsedHeight: CGFloat = IslandState.collapsedDefaultHeight
    @Published var collapsedBottomCornerRadius: CGFloat = IslandState.collapsedDefaultRadius
    @Published var expandedHorizontalPadding: CGFloat = IslandState.expandedDefaultHorizontalPadding
    @Published var expandedVerticalPadding: CGFloat = IslandState.expandedDefaultVerticalPadding

    func present(_ notification: PulauNotification, quotaAlert: QuotaAlert? = nil) {
        if quotaAlert != nil { state = .collapsed }
        self.quotaAlert = quotaAlert
        note = notification
        generation = UUID()
    }

    var presentationHeight: CGFloat {
        if quotaAlert != nil { return IslandState.collapsed.height(notification: false) }
        if let agentRequest {
            let contentHeight = agentRequest.kind == .approval ? 220 : 170 + min(agentRequest.questions.count, 4) * 58
            return min(430, max(expandedHeight, CGFloat(contentHeight)))
        }
        return state.height(notification: note != nil, expandedHeight: expandedHeight, collapsedHeight: collapsedHeight)
    }

    func presentAgentRequest(_ request: PiAgentRequest) {
        agentRequest = request
        if quotaAlert == nil { withAnimation(Motion.spring) { state = .full } }
    }

    func clearAgentRequest() {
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
        quotaAlert = nil
        note = nil
        if agentRequest != nil {
            withAnimation(Motion.spring) { state = .full }
        } else if hovered { showHoverState() }
        else if state != .collapsed { withAnimation(Motion.quick(duration: Motion.dismissDuration)) { state = .collapsed } }
    }
}

