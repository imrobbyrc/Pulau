// Screen-state visibility and fullscreen detection adapted from DynamicNotch
// (https://github.com/jackson-storm/DynamicNotch), GPL-3.0.
// See THIRD_PARTY_NOTICES.md.
import CoreGraphics
import Foundation

enum IslandVisibilityPolicy {
    static func shouldShow(
        hasDisplay: Bool,
        isLocked: Bool,
        isSleeping: Bool,
        isFullscreen: Bool,
        hideInFullscreen: Bool,
        hasImportantContent: Bool = false
    ) -> Bool {
        guard hasDisplay else { return false }
        if isLocked || isSleeping { return false }
        // In fullscreen the idle island stays hidden, but alerts and Pi
        // requests still surface because they need attention.
        if hideInFullscreen && isFullscreen && !hasImportantContent { return false }
        return true
    }
}

struct IslandWindowInfo: Equatable {
    let layer: Int
    let ownerPID: pid_t
    let bounds: CGRect
    let alpha: CGFloat
}

enum IslandFullscreenDetector {
    private static let coverageTolerance: CGFloat = 2

    static func isFullscreenWindow(_ window: IslandWindowInfo, screenFrame: CGRect, ownPID: pid_t) -> Bool {
        guard window.layer == 0, window.ownerPID != ownPID, window.alpha > 0.01 else { return false }
        let intersection = window.bounds.intersection(screenFrame)
        guard !intersection.isNull else { return false }
        return intersection.width >= screenFrame.width - coverageTolerance
            && intersection.height >= screenFrame.height - coverageTolerance
    }

    static func hasFullscreenWindow(
        windows: [IslandWindowInfo],
        screenFrame: CGRect,
        ownPID: pid_t
    ) -> Bool {
        windows.contains { isFullscreenWindow($0, screenFrame: screenFrame, ownPID: ownPID) }
    }
}
