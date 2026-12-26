import SwiftUI

/// Shared island design tokens: one place for type, spacing, radii and opacity.
/// Callers compose from these instead of hardcoding values.
enum Design {
    static let notchContentTopClearance: CGFloat = 40
    static let islandShoulderInset: CGFloat = 20
    /// Dynamic-notch expanded surface treatment.
    static let notchBaseExtension: CGFloat = 16
    static let expandedWidthExtension: CGFloat = 180
    static let expandedHeightExtension: CGFloat = 160
    static let expandedTopRadius: CGFloat = 23
    static let expandedBottomRadius: CGFloat = 37
    /// The reference expanded media surface uses 55pt side padding.
    static let expandedHorizontalPadding: CGFloat = 55
    static var expandedSurfaceHeight: CGFloat {
        IslandState.collapsedDefaultHeight + expandedHeightExtension
    }
    /// Content-fit fallback before SwiftUI reports the measured usage height.
    /// Matches DynamicNotch's smaller expanded activities (`base + 60pt`).
    static var expandedUsageFallbackHeight: CGFloat {
        IslandState.collapsedDefaultHeight + 60
    }
    static let expandedUsageBottomPadding: CGFloat = 16
    static let panelMargin: CGFloat = 40
    static let minimumPanelWidth: CGFloat = 440

    /// Balanced inner padding for expanded island content below the 40pt notch clearance
    /// (8pt over clearance = 16pt below the 32pt notch; 16pt bottom; 20pt horizontal clears
    /// the 20pt bottom corner curves).
    static let expandedContentPadding = EdgeInsets(top: 8, leading: 20, bottom: 16, trailing: 20)

    /// Fixed body geometry for mirrored push notifications so consecutive banners stay calm.
    static let notificationBodyWidth: CGFloat = 340
    static let notificationContentHeight: CGFloat = 46
    static var notificationExpandedHeight: CGFloat {
        notchContentTopClearance
            + expandedContentPadding.top
            + notificationContentHeight
            + expandedContentPadding.bottom
    }

    /// Expanded surfaces may grow to three times the physical notch width
    /// (fallback 185pt notch → 555pt surface), for both panel and hit area.
    static func maximumSurfaceWidth(notchWidth: CGFloat) -> CGFloat {
        let notch = notchWidth.isFinite && notchWidth > 0
            ? notchWidth : IslandState.fallbackNotchWidth
        return max(1, 3 * notch)
    }

    /// One expanded-width rule: the visible body must stay at least the
    /// native-notch width, so the outer frame is content + 2×bridge shoulder
    /// with a notch+2×bridge shoulder floor, capped to three times the notch
    /// width.
    static func expandedSurfaceWidth(
        contentWidth: CGFloat?,
        minimumSurfaceWidth: CGFloat,
        maximumSurfaceWidth: CGFloat
    ) -> CGFloat {
        let maximum = maximumSurfaceWidth.isFinite && maximumSurfaceWidth > 0
            ? maximumSurfaceWidth : islandShoulderInset * 2
        let floor = (minimumSurfaceWidth.isFinite && minimumSurfaceWidth > 0
            ? minimumSurfaceWidth : 0) + islandShoulderInset * 2
        let content = (contentWidth?.isFinite ?? false) && contentWidth ?? 0 > 0 ? contentWidth! : 0
        return min(maximum, max(min(maximum, floor), content + islandShoulderInset * 2))
    }

    /// Panels host the surface plus one margin band on each side.
    static func expandedPanelWidth(surfaceWidth: CGFloat, maximumSurfaceWidth: CGFloat) -> CGFloat {
        min(max(minimumPanelWidth, surfaceWidth + panelMargin), maximumSurfaceWidth + panelMargin)
    }
    static let spacingS: CGFloat = 8
    static let spacingM: CGFloat = 12
    static let spacingL: CGFloat = 16
    static let spacingXL: CGFloat = 20
    /// Panels that float (hover panel, windows).
    static let cornerPanel: CGFloat = 22
    /// Cards inset inside a larger surface.
    static let cornerCard: CGFloat = 12
    static let hairline: Double = 0.16
    static let strokeBright: Double = 0.25
    static let textSecondary: Double = 0.62
}

/// The JetBrains Mono face used across the island UI.
extension Font {
    static func mono(_ size: CGFloat, weight: Font.Weight = .regular) -> Font {
        .custom("JetBrainsMono-Regular", size: size).weight(weight)
    }
}

/// Tactile micro-press button style for notch wing arrows, icon triggers, and
/// chips: gentle scale on press without elastic bounce, respecting Reduce Motion.
struct IslandMicroPressButtonStyle: ButtonStyle {
    var pressedScale: CGFloat = 0.93
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? pressedScale : 1)
            .opacity(configuration.isPressed ? 0.82 : 1)
            .animation(Motion.micro, value: configuration.isPressed)
    }
}

/// The island's three-look material; the caller owns the shape and tint strength.
struct GlassSurface<S: Shape>: View {
    let look: IslandLook
    let shape: S
    var glassTint: Color?
    var blackFill: Double?
    var topRadius: CGFloat = 20
    var bottomRadius: CGFloat = 34

    var body: some View {
        switch look {
        case .solid:
            shape.fill(.black)
        case .glassy:
            Group {
                if let glassTint {
                    Color.clear.glassEffect(.regular.tint(glassTint), in: shape)
                } else {
                    Color.clear.glassEffect(.regular.interactive(), in: shape)
                }
                if let blackFill { shape.fill(.black.opacity(blackFill)) }
            }
        case .systemExperimental:
            PrivateGlassBackdrop(topRadius: topRadius, bottomRadius: bottomRadius)
        }
    }
}
