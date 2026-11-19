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

enum IslandTab: Equatable {
    case usage, activity
}

enum IslandState {
    case collapsed, minimal, full

    static let expandedMaxHeight: CGFloat = 170
    var width: CGFloat { self == .collapsed ? 185 : 360 }

    /// Notification banners stay compact.
    func height(notification: Bool) -> CGFloat {
        self == .full ? (notification ? 84 : Self.expandedMaxHeight) : 32
    }
}

struct QuotaAlert: Equatable {
    let provider: QuotaThresholdTracker.Provider
    let remaining: Int
}

struct AgentActionRequest: Equatable {
    let agent: String
    let identity: String?
    let kind: RexAttentionKind?
    let taskTitle: String?
    let message: String?

    init?(report: RexAgentReport) {
        guard report.state == .blocked, !report.isSubagent || report.attentionKind != nil else { return nil }
        agent = report.agent.rawValue + (report.isSubagent ? " subagent" : "")
        identity = report.identity
        kind = report.attentionKind
        taskTitle = report.taskTitle
        message = report.statusMessage
    }

    var headline: String { kind?.label ?? "Agent needs attention" }
    var detail: String { [agent, taskTitle, message].compactMap { $0 }.joined(separator: " — ") }
    var deduplicationKey: String {
        [identity ?? agent, kind?.rawValue ?? "", taskTitle ?? ""].joined(separator: "|")
    }
}

@MainActor
final class BannerPresenter: ObservableObject {
    @Published private(set) var note: PulauNotification?
    @Published private(set) var quotaAlert: QuotaAlert?
    @Published private(set) var state: IslandState = .collapsed
    @Published var selectedTab: IslandTab = .usage
    @Published var expandPreference: ExpandPreference = .default {
        didSet {
            if note == nil && hovered { showHoverState() }
        }
    }
    @Published private(set) var generation = UUID()
    private(set) var hovered = false
    private(set) var activeActionKey: String?
    var onAgentActionPreempt: (() -> Void)?
    /// Click-to-open: invoked when the user taps mirrored banner content. The
    /// watcher resolves the source app by bundle ID and dismisses the banner
    /// only after the app opens successfully.
    var onOpenSourceApp: ((PulauNotification) -> Void)?
    private var blockedReports: [String: RexAgentReport] = [:]
    private var shownActionKeys: Set<String> = []
    @Published var look: IslandLook = UserDefaults.standard.string(forKey: "islandLook").flatMap(IslandLook.init(rawValue:)) ?? .glassy

    func present(_ notification: PulauNotification, quotaAlert: QuotaAlert? = nil) {
        activeActionKey = nil
        if quotaAlert != nil { state = .collapsed }
        self.quotaAlert = quotaAlert
        note = notification
        generation = UUID()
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
        guard note == nil else { return }
        if value { showHoverState() } else { dismiss() }
    }

    func dismiss(duration: Double = Motion.dismissDuration) {
        let target: IslandState = note != nil && quotaAlert == nil && hovered
            ? (expandPreference == .minimal ? .minimal : .full)
            : .collapsed
        withAnimation(Motion.quick(duration: duration)) { state = target }
    }

    func clear() {
        activeActionKey = nil
        quotaAlert = nil
        note = nil
        if hovered { showHoverState() }
        else if state != .collapsed { withAnimation(Motion.quick(duration: Motion.dismissDuration)) { state = .collapsed } }
        presentActionIfNeeded()
    }

    func updateAgentActivity(_ snapshot: RexSnapshot) {
        guard snapshot.connection == .connected || snapshot.connection == .partial else { return }
        for report in snapshot.reports {
            let key = report.identity ?? "\(report.agent.rawValue):\(report.isSubagent)"
            if report.state == .blocked { blockedReports[key] = report }
            else { blockedReports.removeValue(forKey: key) }
        }
        if snapshot.connection == .connected {
            blockedReports = Dictionary(uniqueKeysWithValues: snapshot.reports.compactMap { report in
                guard report.state == .blocked else { return nil }
                let key = report.identity ?? "\(report.agent.rawValue):\(report.isSubagent)"
                return (key, report)
            })
        }
        pruneShownActionKeys()
        presentActionIfNeeded()
    }

    func updateAgentActivity(event: RexAgentReport) {
        let key = event.identity ?? "\(event.agent.rawValue):\(event.isSubagent)"
        if event.state == .blocked { blockedReports[key] = event }
        else { blockedReports.removeValue(forKey: key) }
        pruneShownActionKeys()
        presentActionIfNeeded()
    }

    func selectActivity() {
        selectedTab = .activity
        expandFromView()
    }

    func handleHorizontalSwipe(_ translation: CGFloat) {
        guard abs(translation) >= 40 else { return }
        selectedTab = translation < 0 ? .activity : .usage
    }

    private func pruneShownActionKeys() {
        let activeKeys = Set(blockedReports.values.compactMap { AgentActionRequest(report: $0)?.deduplicationKey })
        shownActionKeys.formIntersection(activeKeys)
    }

    /// Agent action alerts outrank quota and ordinary notifications; free-form `msg` is not assumed to be a question.
    private func presentActionIfNeeded() {
        let pending = blockedReports.values.compactMap(AgentActionRequest.init(report:))
            .sorted { $0.deduplicationKey < $1.deduplicationKey }
            .first { !shownActionKeys.contains($0.deduplicationKey) }
        guard let action = pending else { return }
        if note != nil {
            guard activeActionKey == nil else { return }
            onAgentActionPreempt?()
        }
        shownActionKeys.insert(action.deduplicationKey)
        selectedTab = .activity
        let notification = PulauNotification(app: action.agent, title: action.headline, body: action.detail)
        present(notification)
        activeActionKey = action.deduplicationKey
        withAnimation(Motion.spring) { state = .full }
        let generation = self.generation
        Task { [weak self] in
            do { try await Task.sleep(for: .seconds(6)) } catch { return }
            guard let self, self.generation == generation, self.note == notification else { return }
            self.dismiss()
            try? await Task.sleep(for: .seconds(Motion.dismissDuration))
            guard self.generation == generation, self.note == notification else { return }
            self.clear()
        }
    }
}

