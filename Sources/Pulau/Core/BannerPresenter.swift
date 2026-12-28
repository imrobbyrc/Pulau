import AppKit
import SwiftUI

// Motion tokens copied from Atoll's notch open/close springs: critically
// damped, so the island morphs to its target size without overshooting the
// panel bounds the way an elastic spring does. Reduce Motion falls back to
// short eases.
enum Motion {
    static var reduce: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    /// Atoll's open spring: `response 0.42, dampingFraction 1.0, blendDuration 0`.
    static var spring: Animation {
        reduce ? .easeInOut(duration: 0.18) : .spring(response: 0.42, dampingFraction: 1.0, blendDuration: 0)
    }
    /// Atoll's close spring: `response 0.45, dampingFraction 1.0, blendDuration 0`.
    static var close: Animation {
        reduce ? .easeInOut(duration: 0.14) : .spring(response: 0.45, dampingFraction: 1.0, blendDuration: 0)
    }
    /// Content swaps mirror Atoll's non-overshooting `.smooth` /
    /// `.interactiveSpring(dampingFraction: 1.2)` transitions.
    static var content: Animation {
        reduce ? .easeInOut(duration: 0.14) : .smooth(duration: 0.28)
    }
    /// Value/number updates use the same calm curve so counters don't bounce.
    static var value: Animation {
        reduce ? .easeInOut(duration: 0.12) : .smooth(duration: 0.25)
    }
    /// Macro horizontal page slides inside the expanded island: critically
    /// damped, slightly snappier than full open/close.
    static var page: Animation {
        reduce ? .easeInOut(duration: 0.16) : .spring(response: 0.36, dampingFraction: 0.94, blendDuration: 0.08)
    }
    /// Micro-interactions (hover halos, chevron nudges, copy checkmarks, pill
    /// morphs, press feedback): crisp and calm with zero elastic bounce.
    static var micro: Animation {
        reduce ? .easeInOut(duration: 0.1) : .snappy(duration: 0.18, extraBounce: 0)
    }
    static var dismissDuration: Double { reduce ? 0.14 : 0.30 }
    static func quick(duration: Double) -> Animation {
        guard duration > Motion.dismissDuration else { return close }
        return .easeInOut(duration: reduce ? min(duration, 0.14) : duration)
    }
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

    static let collapsedDefaultWidth: CGFloat = 190
    static let fallbackNotchWidth: CGFloat = 185
    static let collapsedDefaultHeight: CGFloat = 32
    static let compactTopRadius: CGFloat = 6.5
    static let compactBottomRadius: CGFloat = 10.5
    static let compactLeadingInset: CGFloat = 14
    static let compactTrailingInset: CGFloat = 16
    static let minimalBaseExtension: CGFloat = 125
    static let minimalHorizontalInset: CGFloat = 30
}

enum IslandIdlePage: Int, CaseIterable, Equatable, Sendable {
    case usage = 0
    case vault = 1
    case clipboard = 2
    case commands = 3
    case shelf = 4
    case battery = 5

    var title: String {
        switch self {
        case .usage: "Usage"
        case .vault: "Vault"
        case .clipboard: "Clipboard"
        case .commands: "Commands"
        case .shelf: "Shelf"
        case .battery: "Battery"
        }
    }
}

struct QuotaAlert: Equatable {
    let provider: QuotaThresholdTracker.Provider
    let remaining: Int
}

struct DeviceConnectionAlert: Equatable, Identifiable, Sendable {
    let device: DeviceBattery

    var id: String { "device.connect.\(device.id)" }

    var descriptor: IslandContentDescriptor {
        IslandContentRegistry.deviceConnected
    }

    var accessibilityLabel: String {
        if let percent = device.percent {
            return "\(device.name) connected, \(percent) percent battery"
        }
        return "\(device.name) connected"
    }
}

@MainActor
final class BannerPresenter: ObservableObject {
    @Published private(set) var note: PulauNotification?
    @Published private(set) var quotaAlert: QuotaAlert?
    /// Quota bubble parked aside while a higher-priority Pi agent request owns
    /// the island; restored by `clearAgentRequest()`.
    @Published private(set) var suspendedQuotaAlert: QuotaAlert?
    @Published private(set) var batteryAlert: BatteryAlert?
    @Published private(set) var deviceConnectionAlert: DeviceConnectionAlert?
    @Published private(set) var agentRequest: PiAgentRequest?
    @Published private(set) var compressJob: VideoCompressJob?
    @Published private(set) var imageCompressJob: ImageCompressJob?
    @Published private(set) var pendingAgentRequests: [PiAgentRequest] = []
    /// Whether a file drag is currently hovering over the island drop zone.
    @Published private(set) var isFileDropTargeted = false
    /// Click-outside hides the notch representation, but Pi keeps the request
    /// pending. Session Center remains the source of truth.
    @Published private(set) var isAgentRequestHidden = false
    /// Idle surface paging (`Usage` ↔ `Vault` ↔ `Clipboard` ↔ `Commands` ↔ `Shelf` ↔ `Battery`). Reset whenever
    /// other content takes the island or the surface collapses.
    @Published private(set) var activeIdlePage: IslandIdlePage = .usage
    /// Direction of the latest horizontal page transition: `+1` forward (left
    /// swipe to next page), `-1` backward (right swipe to previous page).
    @Published private(set) var pageSlideDirection: Int = 1

    var isVaultPageVisible: Bool {
        activeIdlePage == .vault
    }
    @Published private(set) var state: IslandState = .collapsed
    @Published var expandPreference: ExpandPreference = .default {
        didSet {
            if note == nil && deviceConnectionAlert == nil && hovered { showHoverState() }
        }
    }
    @Published private(set) var generation = UUID()
    @Published private(set) var measuredRequestHeight: CGFloat?
    @Published private(set) var measuredCompressHeight: CGFloat?
    @Published private(set) var measuredImageCompressHeight: CGFloat?
    @Published private(set) var measuredExpandedHeight: CGFloat?
    @Published private(set) var measuredExpandedContentWidth: CGFloat?
    /// Short newest-first history of mirrored app notifications so the last
    /// missed one can be reopened from the compact strip.
    @Published private(set) var notificationHistory: [PulauNotification] = []
    private(set) var hovered = false
    /// Click-to-open: invoked when the user taps mirrored banner content. The
    /// watcher resolves the source app by bundle ID and dismisses the banner
    /// only after the app opens successfully.
    var onOpenSourceApp: ((PulauNotification) -> Void)?
    var onMuteApp: ((PulauNotification) -> Void)?
    var onReplayHistory: ((PulauNotification) -> Void)?
    var onNotificationSwipeDown: (() -> Void)?
    /// Fired when an incoming agent request suspends the active quota bubble;
    /// the watcher cancels the armed quota dwell.
    var onQuotaSuspended: (() -> Void)?
    /// Fired when `clearAgentRequest()` restores a suspended quota bubble; the
    /// watcher re-arms the quota dwell.
    var onQuotaRestored: (() -> Void)?
    static let historyLimit = 10
    @Published var look: IslandLook = UserDefaults.standard.string(forKey: "islandLook").flatMap(IslandLook.init(rawValue:)) ?? .glassy
    private var noteContentKind: IslandContentKind = .reminderNotification

    /// Descriptor for whatever currently owns the island surface. Views and
    /// schedulers read capabilities from the registry instead of switching on
    /// concrete activity types.
    var activeContentDescriptor: IslandContentDescriptor? {
        if agentRequest != nil { return IslandContentRegistry.agentRequest }
        if quotaAlert != nil { return IslandContentRegistry.quotaAlert }
        if compressJob != nil || imageCompressJob != nil { return IslandContentRegistry.compressProgress }
        if let batteryAlert { return batteryAlert.descriptor }
        if let deviceConnectionAlert { return deviceConnectionAlert.descriptor }
        if note != nil { return IslandContentRegistry.descriptor(for: noteContentKind) }
        if state != .collapsed { return IslandContentRegistry.usage }
        return nil
    }

    var activeContentPriority: IslandContentPriority {
        activeContentDescriptor?.priority ?? .usage
    }

    /// Content that deserves the island even while hiding in fullscreen.
    var hasImportantContent: Bool {
        note != nil || agentRequest != nil || quotaAlert != nil || batteryAlert != nil || deviceConnectionAlert != nil || compressJob != nil || imageCompressJob != nil
    }

    /// Whether expanded surface content needs physical-notch clearance.
    var hasExpandedTransientContent: Bool {
        agentRequest != nil || note != nil || batteryAlert != nil || deviceConnectionAlert != nil || compressJob != nil || imageCompressJob != nil
    }

    /// Idle surface paging (`Usage` ↔ `Vault` ↔ `Clipboard` ↔ `Commands` ↔ `Shelf` ↔ `Battery`); only reachable
    /// while the idle card owns the island.
    func setIdlePage(_ page: IslandIdlePage) {
        guard activeIdlePage != page else { return }
        pageSlideDirection = page.rawValue >= activeIdlePage.rawValue ? 1 : -1
        withAnimation(Motion.page) {
            activeIdlePage = page
        }
    }

    /// Steps forward (`+1`) or backward (`-1`) across the currently enabled
    /// idle pages. Returns `true` when the page changed.
    @discardableResult
    func stepIdlePage(delta: Int, availablePages: [IslandIdlePage]) -> Bool {
        guard delta != 0,
              let currentIndex = availablePages.firstIndex(of: activeIdlePage) else { return false }
        let targetIndex = currentIndex + delta
        guard availablePages.indices.contains(targetIndex) else { return false }
        setIdlePage(availablePages[targetIndex])
        return true
    }

    func setVaultPageVisible(_ visible: Bool) {
        setIdlePage(visible ? .vault : .usage)
    }

    func toggleVaultPage() {
        setVaultPageVisible(!isVaultPageVisible)
    }

    private func resetVaultPage() {
        guard activeIdlePage != .usage else { return }
        pageSlideDirection = -1
        activeIdlePage = .usage
    }

    func present(
        _ notification: PulauNotification,
        quotaAlert: QuotaAlert? = nil,
        priority: IslandContentPriority = .reminderNotification
    ) {
        resetVaultPage()
        if quotaAlert != nil {
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) { state = .collapsed }
        }
        withAnimation(Motion.content) {
            measuredExpandedContentWidth = nil
            batteryAlert = nil
            deviceConnectionAlert = nil
            self.quotaAlert = quotaAlert
            noteContentKind = quotaAlert != nil
                ? .quotaAlert
                : (priority == .alertNotification ? .alertNotification : .reminderNotification)
            note = notification
            generation = UUID()
        }
    }

    func presentBatteryAlert(_ alert: BatteryAlert) {
        guard quotaAlert == nil, agentRequest == nil, note == nil, compressJob == nil, imageCompressJob == nil else { return }
        resetVaultPage()
        withAnimation(Motion.spring) {
            measuredExpandedContentWidth = nil
            deviceConnectionAlert = nil
            batteryAlert = alert
            state = alert.isMinimalOnly ? .minimal : .full
        }
    }

    func dismissBatteryAlert(duration: Double = Motion.dismissDuration) {
        guard batteryAlert != nil, agentRequest == nil, note == nil, compressJob == nil, imageCompressJob == nil else { return }
        withAnimation(Motion.quick(duration: duration)) { state = .collapsed }
    }

    func presentDeviceConnectionAlert(_ alert: DeviceConnectionAlert) {
        guard quotaAlert == nil, agentRequest == nil, note == nil, compressJob == nil, imageCompressJob == nil, batteryAlert == nil else { return }
        resetVaultPage()
        withAnimation(Motion.spring) {
            measuredExpandedContentWidth = nil
            deviceConnectionAlert = alert
            state = .full
        }
    }

    func dismissDeviceConnectionAlert(duration: Double = Motion.dismissDuration) {
        guard deviceConnectionAlert != nil, agentRequest == nil, note == nil, compressJob == nil, imageCompressJob == nil, batteryAlert == nil else { return }
        withAnimation(Motion.quick(duration: duration)) { state = .collapsed }
    }

    var latestHistoryNotification: PulauNotification? {
        notificationHistory.first
    }

    func recordHistory(_ notification: PulauNotification) {
        if let first = notificationHistory.first,
           let id = notification.id, first.id == id {
            notificationHistory[0] = notification
            return
        }
        if let id = notification.id {
            notificationHistory.removeAll { $0.id == id }
        }
        notificationHistory.insert(notification, at: 0)
        if notificationHistory.count > Self.historyLimit {
            notificationHistory.removeLast(notificationHistory.count - Self.historyLimit)
        }
    }

    func updateLatestHistory(_ notification: PulauNotification) {
        guard let first = notificationHistory.first, first.app == notification.app else {
            recordHistory(notification)
            return
        }
        notificationHistory[0] = notification
    }

    func removeHistory(for bundleID: String) {
        let previous = notificationHistory
        notificationHistory.removeAll { $0.app == bundleID }
        if notificationHistory.isEmpty, !previous.isEmpty, hovered {
            showHoverState()
        }
    }

    func updateNote(_ notification: PulauNotification) {
        guard note != nil, quotaAlert == nil else { return }
        withAnimation(Motion.value) { note = notification }
    }

    func muteCurrentNotificationApp() {
        guard quotaAlert == nil, let note else { return }
        onMuteApp?(note)
    }

    func replayLatestHistoryNotification() {
        guard let latest = notificationHistory.first else { return }
        replayHistoryNotification(latest)
    }

    func replayHistoryNotification(_ notification: PulauNotification) {
        onReplayHistory?(notification)
    }

    func clearBatteryAlert() {
        guard batteryAlert != nil else { return }
        if agentRequest != nil || note != nil || compressJob != nil || imageCompressJob != nil || deviceConnectionAlert != nil {
            withAnimation(Motion.spring) {
                batteryAlert = nil
                measuredExpandedContentWidth = nil
                state = .full
            }
        } else if hovered && batteryAlert?.isMinimalOnly != true {
            withAnimation(Motion.spring) {
                batteryAlert = nil
                measuredExpandedContentWidth = nil
                state = expandPreference == .minimal ? .minimal : .full
            }
        } else if state != .collapsed {
            withAnimation(Motion.quick(duration: Motion.dismissDuration)) {
                batteryAlert = nil
                measuredExpandedContentWidth = nil
                state = .collapsed
            }
        } else {
            withAnimation(Motion.content) {
                batteryAlert = nil
                measuredExpandedContentWidth = nil
            }
        }
    }

    func clearDeviceConnectionAlert() {
        guard deviceConnectionAlert != nil else { return }
        if agentRequest != nil || note != nil || compressJob != nil || imageCompressJob != nil || batteryAlert != nil {
            withAnimation(Motion.spring) {
                deviceConnectionAlert = nil
                measuredExpandedContentWidth = nil
                state = batteryAlert?.isMinimalOnly == true ? .minimal : .full
            }
        } else if hovered {
            withAnimation(Motion.spring) {
                deviceConnectionAlert = nil
                measuredExpandedContentWidth = nil
                state = expandPreference == .minimal ? .minimal : .full
            }
        } else if state != .collapsed {
            withAnimation(Motion.quick(duration: Motion.dismissDuration)) {
                deviceConnectionAlert = nil
                measuredExpandedContentWidth = nil
                state = .collapsed
            }
        } else {
            withAnimation(Motion.content) {
                deviceConnectionAlert = nil
                measuredExpandedContentWidth = nil
            }
        }
    }

    func presentationWidth(minimum: CGFloat, maximum: CGFloat) -> CGFloat {
        let maximum = maximum.isFinite && maximum > 0 ? maximum : IslandState.collapsedDefaultWidth
        let notchWidth = minimum.isFinite && minimum > 0 ? minimum : IslandState.collapsedDefaultWidth
        let baseWidth = notchWidth + 16
        guard quotaAlert == nil else {
            return min(baseWidth, maximum)
        }
        switch state {
        case .collapsed:
            return min(baseWidth, maximum)
        case .minimal:
            return min(baseWidth + IslandState.minimalBaseExtension, maximum)
        case .full:
            return min(maximum, baseWidth + Design.expandedWidthExtension)
        }
    }

    var presentationHeight: CGFloat {
        if quotaAlert != nil { return IslandState.collapsedDefaultHeight }
        if let agentRequest {
            let fallback: CGFloat
            switch agentRequest.kind {
            case .approval: fallback = 261
            case .credential: fallback = 280
            case .question: fallback = 203 + CGFloat(min(agentRequest.questions.count, 4)) * 58
            }
            return measuredRequestHeight ?? fallback
        }
        if compressJob != nil { return measuredCompressHeight ?? 190 }
        if imageCompressJob != nil { return measuredImageCompressHeight ?? 170 }
        guard state == .full else { return IslandState.collapsedDefaultHeight }
        if isFileDropTargeted {
            return max(136, measuredExpandedHeight ?? Design.expandedUsageFallbackHeight)
        }
        if note != nil || batteryAlert != nil || deviceConnectionAlert != nil { return Design.notificationExpandedHeight }
        return measuredExpandedHeight ?? Design.expandedUsageFallbackHeight
    }

    func setFileDropTargeted(_ targeted: Bool) {
        guard isFileDropTargeted != targeted else { return }
        withAnimation(Motion.spring) {
            isFileDropTargeted = targeted
            if targeted, agentRequest == nil, quotaAlert == nil {
                state = .full
            }
        }
    }

    func updateMeasuredRequestHeight(_ height: CGFloat) {
        guard let next = measuredDimension(height, previous: measuredRequestHeight) else { return }
        withAnimation(Motion.spring) { measuredRequestHeight = next }
    }

    func updateMeasuredCompressHeight(_ height: CGFloat) {
        guard let next = measuredDimension(height, previous: measuredCompressHeight) else { return }
        withAnimation(Motion.spring) { measuredCompressHeight = next }
    }

    func updateMeasuredImageCompressHeight(_ height: CGFloat) {
        guard let next = measuredDimension(height, previous: measuredImageCompressHeight) else { return }
        withAnimation(Motion.spring) { measuredImageCompressHeight = next }
    }

    func updateMeasuredExpandedHeight(_ height: CGFloat) {
        guard let next = measuredDimension(height, previous: measuredExpandedHeight) else { return }
        withAnimation(Motion.spring) { measuredExpandedHeight = next }
    }

    func updateMeasuredExpandedContentWidth(_ width: CGFloat) {
        guard let next = measuredDimension(width, previous: measuredExpandedContentWidth) else { return }
        withAnimation(Motion.spring) { measuredExpandedContentWidth = next }
    }

    private func measuredDimension(_ value: CGFloat, previous: CGFloat?) -> CGFloat? {
        guard value.isFinite, value > 0 else { return nil }
        let next = value.rounded(.up)
        return abs((previous ?? 0) - next) >= 1 ? next : nil
    }

    func presentAgentRequest(_ request: PiAgentRequest) {
        guard !(isAgentRequestHidden && agentRequest?.id == request.id) else { return }
        resetVaultPage()
        // Answer changes republish the active request with the same ID. Keep
        // the measured layout so the existing content height preference (which
        // does not re-fire for an unchanged view) is not lost and the action
        // row stays visible.
        if agentRequest?.id == request.id {
            agentRequest = request
            return
        }
        if quotaAlert == nil {
            withAnimation(Motion.spring) {
                measuredRequestHeight = nil
                measuredCompressHeight = nil
                measuredImageCompressHeight = nil
                measuredExpandedContentWidth = nil
                batteryAlert = nil
                deviceConnectionAlert = nil
                isAgentRequestHidden = false
                agentRequest = request
                state = .full
            }
        } else {
            // A quota bubble is on screen. Park it aside — agent requests
            // outrank quota alerts — and present the request with the same
            // layout resets as the idle path. `clearAgentRequest()` restores
            // the bubble and re-arms the quota dwell via `onQuotaRestored`.
            withAnimation(Motion.spring) {
                suspendedQuotaAlert = quotaAlert
                quotaAlert = nil
                measuredRequestHeight = nil
                measuredCompressHeight = nil
                measuredImageCompressHeight = nil
                measuredExpandedContentWidth = nil
                batteryAlert = nil
                deviceConnectionAlert = nil
                isAgentRequestHidden = false
                agentRequest = request
                state = .full
            }
            onQuotaSuspended?()
        }
    }

    /// Click-outside/swipe-down keeps a Pi request pending, but removes the
    /// intrusive notch surface. Session Center remains the source of truth.
    func hideAgentRequest() {
        withAnimation(Motion.quick(duration: Motion.dismissDuration)) {
            isAgentRequestHidden = true
            measuredRequestHeight = nil
            measuredExpandedContentWidth = nil
            agentRequest = nil
            state = (compressJob != nil || imageCompressJob != nil) ? .full : .collapsed
        }
    }

    func revealAgentRequest() {
        guard isAgentRequestHidden, let request = pendingAgentRequests.first else { return }
        presentAgentRequest(request)
    }

    /// Drop-to-compress progress occupies the surface like a user-initiated
    /// activity: agent requests and quota alerts still preempt it, and it is
    /// never hidden by click-outside — cancelling is an explicit action.
    func presentCompress(_ job: VideoCompressJob) {
        if compressJob?.id == job.id {
            compressJob = job
            return
        }
        resetVaultPage()
        withAnimation(Motion.spring) {
            measuredCompressHeight = nil
            measuredExpandedContentWidth = nil
            note = nil
            batteryAlert = nil
            deviceConnectionAlert = nil
            compressJob = job
            state = .full
        }
    }

    /// Keeps the surface up after a quota alert or notification temporarily
    /// displaced a running compress job.
    func restoreCompressIfActive() {
        guard compressJob != nil, quotaAlert == nil, agentRequest == nil else { return }
        withAnimation(Motion.spring) {
            measuredExpandedContentWidth = nil
            state = .full
        }
    }

    func clearCompress() {
        guard compressJob != nil else { return }
        let shouldCollapse = note == nil && quotaAlert == nil && batteryAlert == nil && deviceConnectionAlert == nil && imageCompressJob == nil && !hovered
        if shouldCollapse {
            withAnimation(Motion.quick(duration: Motion.dismissDuration)) {
                measuredCompressHeight = nil
                measuredExpandedContentWidth = nil
                compressJob = nil
                state = .collapsed
            }
        } else {
            let target: IslandState? = note == nil && quotaAlert == nil && batteryAlert == nil && deviceConnectionAlert == nil && imageCompressJob == nil && hovered
                ? (expandPreference == .minimal ? .minimal : .full)
                : (imageCompressJob != nil && quotaAlert == nil ? .full : nil)
            withAnimation(Motion.spring) {
                measuredCompressHeight = nil
                measuredExpandedContentWidth = nil
                compressJob = nil
                if let target { state = target }
            }
        }
    }

    func presentImageCompress(_ job: ImageCompressJob) {
        if imageCompressJob?.id == job.id {
            imageCompressJob = job
            return
        }
        resetVaultPage()
        withAnimation(Motion.spring) {
            measuredImageCompressHeight = nil
            measuredExpandedContentWidth = nil
            note = nil
            batteryAlert = nil
            deviceConnectionAlert = nil
            imageCompressJob = job
            state = .full
        }
    }

    func restoreImageCompressIfActive() {
        guard imageCompressJob != nil, quotaAlert == nil, agentRequest == nil else { return }
        withAnimation(Motion.spring) {
            measuredExpandedContentWidth = nil
            state = .full
        }
    }

    func clearImageCompress() {
        guard imageCompressJob != nil else { return }
        let shouldCollapse = note == nil && quotaAlert == nil && batteryAlert == nil && deviceConnectionAlert == nil && compressJob == nil && !hovered
        if shouldCollapse {
            withAnimation(Motion.quick(duration: Motion.dismissDuration)) {
                measuredImageCompressHeight = nil
                measuredExpandedContentWidth = nil
                imageCompressJob = nil
                state = .collapsed
            }
        } else {
            let target: IslandState? = note == nil && quotaAlert == nil && batteryAlert == nil && deviceConnectionAlert == nil && compressJob == nil && hovered
                ? (expandPreference == .minimal ? .minimal : .full)
                : (compressJob != nil && quotaAlert == nil ? .full : nil)
            withAnimation(Motion.spring) {
                measuredImageCompressHeight = nil
                measuredExpandedContentWidth = nil
                imageCompressJob = nil
                if let target { state = target }
            }
        }
    }

    /// Click outside collapses transient content. Pi requests are hidden but
    /// remain pending; notifications run through their normal dismissal path.
    /// Compress progress keeps the surface until it finishes or is cancelled.
    func clickOutside() {
        hovered = false
        if agentRequest != nil {
            hideAgentRequest()
        } else if compressJob != nil || imageCompressJob != nil {
            return
        } else if note != nil || quotaAlert != nil || batteryAlert != nil || deviceConnectionAlert != nil {
            clear()
        } else if state != .collapsed {
            withAnimation(Motion.quick(duration: Motion.dismissDuration)) { state = .collapsed }
        }
    }

    func setAgentQueue(_ requests: [PiAgentRequest]) {
        guard pendingAgentRequests != requests else { return }
        pendingAgentRequests = requests
    }

    func clearAgentRequest() {
        isAgentRequestHidden = false
        let hasCompress = compressJob != nil || imageCompressJob != nil
        let shouldCollapse = note == nil && quotaAlert == nil && batteryAlert == nil && deviceConnectionAlert == nil && !hasCompress && !hovered
        if shouldCollapse {
            withAnimation(Motion.quick(duration: Motion.dismissDuration)) {
                measuredRequestHeight = nil
                measuredExpandedContentWidth = nil
                agentRequest = nil
                state = .collapsed
            }
        } else {
            let target: IslandState? = note == nil && quotaAlert == nil && batteryAlert == nil && deviceConnectionAlert == nil && !hasCompress && hovered
                ? (expandPreference == .minimal ? .minimal : .full) : nil
            withAnimation(Motion.spring) {
                measuredRequestHeight = nil
                measuredExpandedContentWidth = nil
                agentRequest = nil
                if let target { state = target } else if hasCompress { state = .full }
            }
        }
        if let suspended = suspendedQuotaAlert {
            suspendedQuotaAlert = nil
            withAnimation(Motion.content) { quotaAlert = suspended }
            onQuotaRestored?()
        }
    }

    func expandFromView() {
        if isAgentRequestHidden, pendingAgentRequests.first != nil {
            revealAgentRequest()
            return
        }
        guard batteryAlert?.isMinimalOnly != true else { return }
        withAnimation(Motion.spring) { state = .full }
    }

    /// Global shortcut toggle for the idle usage panel. Transient content
    /// keeps its own interaction rules.
    func toggleExpanded() {
        guard agentRequest == nil, note == nil, quotaAlert == nil, batteryAlert == nil, deviceConnectionAlert == nil, compressJob == nil, imageCompressJob == nil else { return }
        if state == .full {
            withAnimation(Motion.quick(duration: Motion.dismissDuration)) { state = .collapsed }
        } else {
            withAnimation(Motion.spring) { state = .full }
        }
    }

    /// Click-to-open policy for banner taps: a mirrored notification forwards
    /// the tap to `onOpenSourceApp`. Quota alerts are Pulau's own status (no
    /// source app to open) and ignore taps, as does an empty banner.
    func handleNotificationTap() {
        guard let note, quotaAlert == nil, batteryAlert == nil, deviceConnectionAlert == nil else { return }
        onOpenSourceApp?(note)
    }

    private func showHoverState() {
        if batteryAlert?.isMinimalOnly == true {
            if state != .minimal {
                withAnimation(Motion.spring) { state = .minimal }
            }
            return
        }
        withAnimation(Motion.spring) { state = expandPreference == .minimal ? .minimal : .full }
    }

    func setHovered(_ value: Bool) {
        hovered = value
        guard !isFileDropTargeted else { return }
        guard note == nil, agentRequest == nil, compressJob == nil, imageCompressJob == nil, deviceConnectionAlert == nil else { return }
        // The compact charging indicator is not interactive; hover neither
        // expands it nor collapses it while it is still on screen.
        guard batteryAlert?.isMinimalOnly != true else { return }
        if value { showHoverState() } else { dismiss() }
    }

    func dismiss(duration: Double = Motion.dismissDuration) {
        guard !isFileDropTargeted else { return }
        guard agentRequest == nil, compressJob == nil, imageCompressJob == nil else { return }
        let target: IslandState = (note != nil || batteryAlert != nil || deviceConnectionAlert != nil) && quotaAlert == nil && hovered
            ? (expandPreference == .minimal ? .minimal : .full)
            : .collapsed
        withAnimation(Motion.quick(duration: duration)) { state = target }
    }

    func clear() {
        if agentRequest != nil || compressJob != nil || imageCompressJob != nil {
            withAnimation(Motion.spring) {
                clearNotification()
                state = .full
            }
        } else if hovered {
            withAnimation(Motion.spring) {
                clearNotification()
                state = expandPreference == .minimal ? .minimal : .full
            }
        } else if state != .collapsed {
            withAnimation(Motion.quick(duration: Motion.dismissDuration)) {
                clearNotification()
                state = .collapsed
            }
        } else {
            withAnimation(Motion.content) { clearNotification() }
        }
    }

    private func clearNotification() {
        measuredExpandedContentWidth = nil
        quotaAlert = nil
        batteryAlert = nil
        deviceConnectionAlert = nil
        note = nil
    }
}

