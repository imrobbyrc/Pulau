// Gesture model, metrics, and scroll-wheel monitor adapted from DynamicNotch
// (https://github.com/jackson-storm/DynamicNotch), GPL-3.0.
// See THIRD_PARTY_NOTICES.md.

import AppKit
import SwiftUI

enum VerticalSwipeDirection: Equatable {
    case up
    case down
}

enum HorizontalSwipeDirection: Equatable {
    case inward
    case outward
}

enum SwipeInteraction: Equatable {
    case dismiss
    case restore
    case horizontalDismiss
    case horizontalExpand
    /// Page switching inside expanded content: the surface stays anchored to
    /// the notch while the content follows the finger horizontally.
    case pageSwipe(left: Bool)
    case simultaneousDismiss(verticalProgress: CGFloat, horizontalProgress: CGFloat)
    case combined(
        verticalDirection: VerticalSwipeDirection,
        verticalProgress: CGFloat,
        horizontalDirection: HorizontalSwipeDirection,
        horizontalProgress: CGFloat
    )
}

enum SwipeFeedbackMetrics {
    static let verticalThreshold: CGFloat = 60
    static let horizontalThreshold: CGFloat = 60
    static let pageHorizontalThreshold: CGFloat = 44
    static let directionDominanceMultiplier: CGFloat = 1.25

    static let restoreHeightExpansion: CGFloat = 8
    static let verticalExpandHeightFactor: CGFloat = 0.08
    static let verticalExpandMinimumHeight: CGFloat = 6
    static let verticalExpandMaximumHeight: CGFloat = 14

    static let expandedDismissHeightFactor: CGFloat = 0.16
    static let expandedDismissMinimumHeight: CGFloat = 12
    static let expandedDismissMaximumHeight: CGFloat = 28

    static let dismissBlurRadius: CGFloat = 10
    static let restoreBlurRadius: CGFloat = 10
    static let dismissOpacityReduction: Double = 0.2
    static let restoreOpacityReduction: Double = 0.2
    static let swipeCornerRadiusExpansion: CGFloat = 6
    /// How far the content follows a page-swipe finger before committing.
    static let pageSwipeTranslation: CGFloat = 34
}

struct IslandSwipeEffect: Equatable {
    var interaction: SwipeInteraction?
    var progress: CGFloat = 0

    var isPageSwipe: Bool {
        if case .pageSwipe = interaction { return true }
        return false
    }

    var easedProgress: CGFloat {
        let clamped = min(max(progress, 0), 1.5)
        let eased = (1.5 * clamped) / (0.5 + clamped)
        return min(eased, 1)
    }

    var blurRadius: CGFloat {
        guard interaction != nil, !isPageSwipe else { return 0 }
        let base: CGFloat = interaction == .restore
            ? SwipeFeedbackMetrics.restoreBlurRadius
            : SwipeFeedbackMetrics.dismissBlurRadius
        return base * easedProgress
    }

    var opacity: Double {
        guard interaction != nil, !isPageSwipe else { return 1 }
        let reduction = interaction == .restore
            ? SwipeFeedbackMetrics.restoreOpacityReduction
            : SwipeFeedbackMetrics.dismissOpacityReduction
        return max(0, 1 - reduction * Double(easedProgress))
    }

    var cornerRadiusExpansion: CGFloat {
        guard interaction != nil, !isPageSwipe else { return 0 }
        return SwipeFeedbackMetrics.swipeCornerRadiusExpansion * easedProgress
    }

    /// Horizontal content shift while page-swiping: the content follows the
    /// finger inside the notch surface, which itself stays anchored.
    var pageContentTranslation: CGFloat {
        guard case let .pageSwipe(left) = interaction else { return 0 }
        let direction: CGFloat = left ? -1 : 1
        return direction * SwipeFeedbackMetrics.pageSwipeTranslation * easedProgress
    }

    var scaleX: CGFloat {
        guard let interaction else { return 1 }
        switch interaction {
        case .horizontalDismiss, .horizontalExpand, .simultaneousDismiss:
            return 1 - 0.06 * easedProgress
        case .dismiss:
            return 1 - 0.03 * easedProgress
        case .restore:
            return 1 + 0.03 * easedProgress
        case .combined:
            return 1 - 0.04 * easedProgress
        case .pageSwipe:
            return 1
        }
    }

    var scaleY: CGFloat {
        guard let interaction else { return 1 }
        switch interaction {
        case .dismiss, .simultaneousDismiss, .combined:
            return 1 - 0.08 * easedProgress
        case .restore:
            return 1 + 0.04 * easedProgress
        case .horizontalDismiss, .horizontalExpand, .pageSwipe:
            return 1
        }
    }
}

struct IslandSwipeMonitorConfig {
    /// Visual feedback for horizontal stretch: dismiss-style blur/shrink for
    /// dismissible content, or a directional content shift for page switching.
    enum HorizontalFeedback {
        case dismiss
        case page
    }

    var canSwipeUp = false
    var canSwipeDown = false
    var canSwipeHorizontal = false
    /// When `horizontalFeedback == .page`, gates which directions have a
    /// destination page (blocked directions show subtle edge resistance).
    var canPageSwipeLeft = true
    var canPageSwipeRight = true
    var horizontalFeedback: HorizontalFeedback = .dismiss
    var isHoveringScrollableContent = false
    var onSwipeUp: (() -> Void)?
    var onSwipeDown: (() -> Void)?
    var onSwipeHorizontal: (() -> Void)?
    /// Directional horizontal swipe: `true` when the finger moved left.
    /// Preferred over `onSwipeHorizontal` when set; lets content pages switch
    /// on horizontal swipes instead of dismissing.
    var onSwipeHorizontalDirectional: ((_ swipedLeft: Bool) -> Void)?
    var onStretchChanged: ((SwipeInteraction, CGFloat) -> Void)?
    var onStretchReset: (() -> Void)?
}

/// Observes trackpad scroll-wheel gestures over the island without stealing
/// them from the active app. Mouse drags are handled separately by SwiftUI.
struct IslandSwipeMonitor: NSViewRepresentable {
    let config: IslandSwipeMonitorConfig

    func makeNSView(context: Context) -> IslandSwipeMonitorView {
        let view = IslandSwipeMonitorView()
        apply(config, to: view)
        return view
    }

    func updateNSView(_ nsView: IslandSwipeMonitorView, context: Context) {
        apply(config, to: nsView)
    }

    static func dismantleNSView(_ nsView: IslandSwipeMonitorView, coordinator: ()) {
        nsView.stopMonitoring()
    }

    private func apply(_ config: IslandSwipeMonitorConfig, to view: IslandSwipeMonitorView) {
        view.canSwipeUp = config.canSwipeUp
        view.canSwipeDown = config.canSwipeDown
        view.canSwipeHorizontal = config.canSwipeHorizontal
        view.canPageSwipeLeft = config.canPageSwipeLeft
        view.canPageSwipeRight = config.canPageSwipeRight
        view.horizontalFeedback = config.horizontalFeedback
        view.isHoveringScrollableContent = config.isHoveringScrollableContent
        view.onSwipeUp = config.onSwipeUp
        view.onSwipeDown = config.onSwipeDown
        view.onSwipeHorizontal = config.onSwipeHorizontal
        view.onSwipeHorizontalDirectional = config.onSwipeHorizontalDirectional
        view.onStretchChanged = config.onStretchChanged
        view.onStretchReset = config.onStretchReset
        if config.isHoveringScrollableContent || (!config.canSwipeUp && !config.canSwipeDown && !config.canSwipeHorizontal) {
            view.resetSwipeTracking(deferStretchReset: true)
        }
        view.syncMonitoring(deferStretchReset: true)
    }
}

final class IslandSwipeMonitorView: NSView {
    private var localScrollMonitor: Any?
    private var globalScrollMonitor: Any?

    var canSwipeUp = false
    var canSwipeDown = false
    var canSwipeHorizontal = false
    var canPageSwipeLeft = true
    var canPageSwipeRight = true
    var horizontalFeedback: IslandSwipeMonitorConfig.HorizontalFeedback = .dismiss
    var isHoveringScrollableContent = false
    var onSwipeUp: (() -> Void)?
    var onSwipeDown: (() -> Void)?
    var onSwipeHorizontal: (() -> Void)?
    var onSwipeHorizontalDirectional: ((_ swipedLeft: Bool) -> Void)?
    var onStretchChanged: ((SwipeInteraction, CGFloat) -> Void)?
    var onStretchReset: (() -> Void)?

    private var isTrackingSwipe = false
    private var didBeginOutside = false
    private var isActionLocked = false
    private var didTriggerSwipe = false
    private var accumulatedUpward: CGFloat = 0
    private var accumulatedDownward: CGFloat = 0
    private var accumulatedLeft: CGFloat = 0
    private var accumulatedRight: CGFloat = 0

    private var hasActiveSwipeDirections: Bool {
        canSwipeUp || canSwipeDown || canSwipeHorizontal
    }

    private var hasActiveSwipeState: Bool {
        isTrackingSwipe || accumulatedUpward != 0 || accumulatedDownward != 0
            || accumulatedLeft != 0 || accumulatedRight != 0
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    isolated deinit {
        stopMonitoring()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            stopMonitoring()
        } else {
            syncMonitoring()
        }
    }

    func syncMonitoring(deferStretchReset: Bool = false) {
        if window != nil && hasActiveSwipeDirections {
            installMonitorsIfNeeded()
        } else {
            stopMonitoring(deferStretchReset: deferStretchReset)
        }
    }

    func stopMonitoring(deferStretchReset: Bool = false) {
        if let localScrollMonitor {
            NSEvent.removeMonitor(localScrollMonitor)
        }
        if let globalScrollMonitor {
            NSEvent.removeMonitor(globalScrollMonitor)
        }
        localScrollMonitor = nil
        globalScrollMonitor = nil
        resetSwipeTracking(deferStretchReset: deferStretchReset)
    }

    func resetSwipeTracking(deferStretchReset: Bool = false) {
        let shouldResetStretch = hasActiveSwipeState
        isTrackingSwipe = false
        didBeginOutside = false
        didTriggerSwipe = false
        accumulatedUpward = 0
        accumulatedDownward = 0
        accumulatedLeft = 0
        accumulatedRight = 0
        guard shouldResetStretch, let onStretchReset else { return }
        if deferStretchReset {
            DispatchQueue.main.async { onStretchReset() }
        } else {
            onStretchReset()
        }
    }

    private func installMonitorsIfNeeded() {
        if localScrollMonitor == nil {
            localScrollMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                self?.processScrollEvent(event, screenLocation: NSEvent.mouseLocation)
                return event
            }
        }
        if globalScrollMonitor == nil {
            globalScrollMonitor = NSEvent.addGlobalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                DispatchQueue.main.async { [weak self] in
                    self?.processScrollEvent(event, screenLocation: NSEvent.mouseLocation)
                }
            }
        }
    }

    private func processScrollEvent(_ event: NSEvent, screenLocation: NSPoint) {
        guard !isHoveringScrollableContent else {
            resetSwipeTracking()
            return
        }
        guard canSwipeUp || canSwipeDown || canSwipeHorizontal else { return }
        guard window != nil else { return }
        guard event.hasPreciseScrollingDeltas else { return }
        guard !event.phase.isEmpty, event.momentumPhase.isEmpty else { return }

        let isInside = currentScreenRect()?.contains(screenLocation) == true

        if event.phase.contains(.mayBegin) || event.phase.contains(.began) {
            resetSwipeTracking()
            isActionLocked = false
            didBeginOutside = !isInside
            isTrackingSwipe = isInside
        } else if event.phase.contains(.ended) || event.phase.contains(.cancelled) {
            resetSwipeTracking()
            return
        } else if isActionLocked {
            return
        } else if !isTrackingSwipe && !didBeginOutside && isInside {
            isTrackingSwipe = true
        }

        guard isTrackingSwipe else { return }

        let verticalDelta = physicalVerticalDelta(from: event)
        if verticalDelta > 0 {
            accumulatedUpward += verticalDelta
            accumulatedDownward = max(0, accumulatedDownward - verticalDelta)
        } else {
            accumulatedDownward += abs(verticalDelta)
            accumulatedUpward = max(0, accumulatedUpward + verticalDelta)
        }

        let horizontalDelta = physicalHorizontalDelta(from: event)
        if horizontalDelta > 0 {
            accumulatedRight += horizontalDelta
            accumulatedLeft = max(0, accumulatedLeft - horizontalDelta)
        } else {
            accumulatedLeft += abs(horizontalDelta)
            accumulatedRight = max(0, accumulatedRight + horizontalDelta)
        }

        let lockThreshold: CGFloat = 2
        let upward = max(0, accumulatedUpward - lockThreshold)
        let downward = max(0, accumulatedDownward - lockThreshold)
        let left = max(0, accumulatedLeft - lockThreshold)
        let right = max(0, accumulatedRight - lockThreshold)

        guard !didTriggerSwipe else { return }

        if downward >= SwipeFeedbackMetrics.verticalThreshold, canSwipeDown, let onSwipeDown {
            didTriggerSwipe = true
            isActionLocked = true
            onSwipeDown()
            resetSwipeTracking()
            return
        }
        if upward >= SwipeFeedbackMetrics.verticalThreshold, canSwipeUp, let onSwipeUp {
            didTriggerSwipe = true
            isActionLocked = true
            onSwipeUp()
            resetSwipeTracking()
            return
        }
        let horizontalThreshold = horizontalFeedback == .page
            ? SwipeFeedbackMetrics.pageHorizontalThreshold
            : SwipeFeedbackMetrics.horizontalThreshold
        // `physicalHorizontalDelta` accumulates leftward finger motion into
        // `left` (next page on the right) and rightward finger motion into
        // `right` (previous page on the left).
        let swipedLeft = left > right
        let horizontalDirectionAllowed = horizontalFeedback != .page
            || (swipedLeft ? canPageSwipeLeft : canPageSwipeRight)

        if max(left, right) >= horizontalThreshold,
           canSwipeHorizontal,
           horizontalDirectionAllowed {
            didTriggerSwipe = true
            isActionLocked = true
            if let onSwipeHorizontalDirectional {
                onSwipeHorizontalDirectional(swipedLeft)
            } else if let onSwipeHorizontal {
                onSwipeHorizontal()
            }
            resetSwipeTracking()
            return
        }

        let verticalProgress = min(max(upward, downward) / SwipeFeedbackMetrics.verticalThreshold, 1.5)
        let horizontalProgress = min(max(left, right) / horizontalThreshold, 1.5)

        if max(verticalProgress, horizontalProgress) <= 0 {
            onStretchReset?()
            return
        }

        // Dominant axis wins feedback; the monitor ignores diagonal noise.
        if verticalProgress >= horizontalProgress * SwipeFeedbackMetrics.directionDominanceMultiplier,
           downward > upward {
            // Vertical feedback only appears when the matching action exists;
            // scrolling a page's list must not read as dismissing the island.
            if canSwipeDown { onStretchChanged?(.dismiss, verticalProgress) } else { onStretchReset?() }
        } else if verticalProgress >= horizontalProgress * SwipeFeedbackMetrics.directionDominanceMultiplier,
                  upward > downward {
            if canSwipeUp { onStretchChanged?(.restore, verticalProgress) } else { onStretchReset?() }
        } else if horizontalProgress > 0 {
            switch horizontalFeedback {
            case .dismiss:
                onStretchChanged?(.horizontalDismiss, horizontalProgress)
            case .page:
                // Damp feedback gently at the first/last page edge.
                let adjustedProgress = horizontalDirectionAllowed ? horizontalProgress : horizontalProgress * 0.22
                onStretchChanged?(.pageSwipe(left: swipedLeft), adjustedProgress)
            }
        } else {
            onStretchReset?()
        }
    }

    private func currentScreenRect() -> CGRect? {
        guard let window else { return nil }
        let rectInWindow = convert(bounds, to: nil)
        let screenRect = window.convertToScreen(rectInWindow)
        return CGRect(
            x: screenRect.minX,
            y: screenRect.minY,
            width: screenRect.width,
            height: screenRect.height + 4
        )
    }

    private func physicalVerticalDelta(from event: NSEvent) -> CGFloat {
        let deltaY = CGFloat(event.scrollingDeltaY)
        return event.isDirectionInvertedFromDevice ? -deltaY : deltaY
    }

    private func physicalHorizontalDelta(from event: NSEvent) -> CGFloat {
        let deltaX = CGFloat(event.scrollingDeltaX)
        return event.isDirectionInvertedFromDevice ? deltaX : -deltaX
    }
}

/// Mouse drag swipe with axis lock, threshold, and live stretch feedback.
struct IslandDragSwipeModifier: ViewModifier {
    let isEnabled: Bool
    let allowsDismiss: Bool
    let allowsRestore: Bool
    let onStretch: (SwipeInteraction, CGFloat) -> Void
    let onStretchReset: () -> Void
    let onDismiss: () -> Void
    let onRestore: () -> Void

    @State private var isTracking = false
    @State private var isHorizontal = false

    func body(content: Content) -> some View {
        content.simultaneousGesture(
            DragGesture(minimumDistance: 14)
                .onChanged { value in
                    guard isEnabled else { return }
                    let translation = value.translation
                    let absX = abs(translation.width)
                    let absY = abs(translation.height)
                    guard max(absX, absY) >= 12 else { return }

                    if !isTracking {
                        if absY >= absX * SwipeFeedbackMetrics.directionDominanceMultiplier, translation.height > 0, allowsDismiss {
                            isTracking = true
                            isHorizontal = false
                        } else if absY >= absX * SwipeFeedbackMetrics.directionDominanceMultiplier, translation.height < 0, allowsRestore {
                            isTracking = true
                            isHorizontal = false
                        } else if absX >= absY * SwipeFeedbackMetrics.directionDominanceMultiplier, absX > 18, allowsDismiss {
                            isTracking = true
                            isHorizontal = true
                        } else {
                            return
                        }
                    }

                    if isHorizontal {
                        let progress = min(absX / SwipeFeedbackMetrics.horizontalThreshold, 1.5)
                        onStretch(.horizontalDismiss, progress)
                    } else if translation.height < 0 && allowsRestore {
                        let progress = min(absY / SwipeFeedbackMetrics.verticalThreshold, 1.5)
                        onStretch(.restore, progress)
                    } else {
                        let progress = min(absY / SwipeFeedbackMetrics.verticalThreshold, 1.5)
                        onStretch(.dismiss, progress)
                    }
                }
                .onEnded { value in
                    defer {
                        isTracking = false
                        isHorizontal = false
                    }
                    guard isEnabled, isTracking else {
                        onStretchReset()
                        return
                    }
                    let translation = value.translation
                    let absX = abs(translation.width)
                    let absY = abs(translation.height)
                    if isHorizontal {
                        if absX >= SwipeFeedbackMetrics.horizontalThreshold, absY < absX {
                            onStretchReset()
                            onDismiss()
                        } else {
                            onStretchReset()
                        }
                    } else if translation.height < 0, allowsRestore {
                        if absY >= SwipeFeedbackMetrics.verticalThreshold, absX < absY {
                            onStretchReset()
                            onRestore()
                        } else {
                            onStretchReset()
                        }
                    } else if translation.height >= SwipeFeedbackMetrics.verticalThreshold, absX < absY {
                        onStretchReset()
                        onDismiss()
                    } else {
                        onStretchReset()
                    }
                }
        )
    }
}

extension View {
    func islandDragSwipe(
        isEnabled: Bool,
        allowsDismiss: Bool,
        allowsRestore: Bool = false,
        onStretch: @escaping (SwipeInteraction, CGFloat) -> Void,
        onStretchReset: @escaping () -> Void,
        onDismiss: @escaping () -> Void,
        onRestore: @escaping () -> Void = {}
    ) -> some View {
        modifier(IslandDragSwipeModifier(
            isEnabled: isEnabled,
            allowsDismiss: allowsDismiss,
            allowsRestore: allowsRestore,
            onStretch: onStretch,
            onStretchReset: onStretchReset,
            onDismiss: onDismiss,
            onRestore: onRestore
        ))
    }
}

/// Horizontal-only drag for switching pages inside expanded content (usage ↔
/// vault). Drag left = next page, drag right = previous, with the same
/// horizontal stretch feedback the dismiss swipe uses. Axis-locked so vertical
/// scrolls and text selection never trigger a page change.
struct IslandPageSwipeModifier: ViewModifier {
    let isEnabled: Bool
    let canSwipeLeft: Bool
    let canSwipeRight: Bool
    let onSwipeLeft: () -> Void
    let onSwipeRight: () -> Void
    let onStretch: (SwipeInteraction, CGFloat) -> Void
    let onStretchReset: () -> Void
    @State private var isTracking = false

    func body(content: Content) -> some View {
        content.simultaneousGesture(
            DragGesture(minimumDistance: 12)
                .onChanged { value in
                    guard isEnabled else { return }
                    let absX = abs(value.translation.width)
                    let absY = abs(value.translation.height)
                    guard max(absX, absY) >= 12 else { return }
                    let isHorizontalGesture = absX >= absY * SwipeFeedbackMetrics.directionDominanceMultiplier
                    guard isHorizontalGesture, absX > 18 else {
                        if isTracking {
                            isTracking = false
                            onStretchReset()
                        }
                        return
                    }
                    isTracking = true
                    let swipedLeft = value.translation.width < 0
                    let allowed = swipedLeft ? canSwipeLeft : canSwipeRight
                    let rawProgress = min(absX / SwipeFeedbackMetrics.pageHorizontalThreshold, 1.5)
                    let progress = allowed ? rawProgress : rawProgress * 0.22
                    onStretch(.pageSwipe(left: swipedLeft), progress)
                }
                .onEnded { value in
                    defer { isTracking = false }
                    guard isEnabled, isTracking else {
                        onStretchReset()
                        return
                    }
                    onStretchReset()
                    let absX = abs(value.translation.width)
                    let absY = abs(value.translation.height)
                    guard absX >= SwipeFeedbackMetrics.pageHorizontalThreshold, absY < absX else { return }
                    if value.translation.width < 0 {
                        guard canSwipeLeft else { return }
                        IslandHaptics.trigger(.alignment)
                        onSwipeLeft()
                    } else {
                        guard canSwipeRight else { return }
                        IslandHaptics.trigger(.alignment)
                        onSwipeRight()
                    }
                }
        )
    }
}

extension View {
    func islandPageSwipe(
        isEnabled: Bool,
        canSwipeLeft: Bool = true,
        canSwipeRight: Bool = true,
        onSwipeLeft: @escaping () -> Void = {},
        onSwipeRight: @escaping () -> Void = {},
        onStretch: @escaping (SwipeInteraction, CGFloat) -> Void,
        onStretchReset: @escaping () -> Void
    ) -> some View {
        modifier(IslandPageSwipeModifier(
            isEnabled: isEnabled,
            canSwipeLeft: canSwipeLeft,
            canSwipeRight: canSwipeRight,
            onSwipeLeft: onSwipeLeft,
            onSwipeRight: onSwipeRight,
            onStretch: onStretch,
            onStretchReset: onStretchReset
        ))
    }
}
