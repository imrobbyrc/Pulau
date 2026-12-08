import AppKit
import Observation

enum IslandGeometryPreviewMode: String, CaseIterable, Identifiable {
    case expandedRequest
    case minimal
    case hidden

    var id: Self { self }

    var label: String {
        switch self {
        case .expandedRequest: "Expanded"
        case .minimal: "Minimal"
        case .hidden: "Hidden"
        }
    }
}

enum IslandExpandedPreviewLook: String, CaseIterable, Identifiable {
    case agentSession
    case pushNotification

    var id: Self { self }

    var label: String {
        switch self {
        case .agentSession: "Agent session"
        case .pushNotification: "Push notification"
        }
    }
}

@MainActor
@Observable
final class IslandGeometryPreviewStore {
    var isActive = false
    var mode: IslandGeometryPreviewMode = .expandedRequest
    var status = "Open the preview to show a sample in Pulau’s notch."
    var expandedLook: IslandExpandedPreviewLook = .agentSession {
        didSet {
            guard oldValue != expandedLook else { return }
            naturalContentWidth = 0
            hasMeasuredContentWidth = false
            naturalContentHeight = 189
        }
    }
    var maximumHeight = 320.0
    private(set) var minimumSurfaceWidth = 185.0
    private(set) var naturalContentWidth = 0.0
    private(set) var hasMeasuredContentWidth = false
    private(set) var naturalContentHeight = 189.0
    private(set) var maximumSurfaceWidth = 1_120.0
    var topCornerRadius = Double(IslandState.expandedDefaultRadius)
    var bottomCornerRadius = Double(IslandState.expandedDefaultRadius)
    var topPadding = 16.0
    var bottomPadding = 16.0
    var horizontalPadding = 24.0
    var iconSize = 24.0
    var minimalWidth = 332.0
    var minimalHeight = 33.0
    var minimalCornerRadius = 10.0
    var minimalHorizontalPadding = 30.0
    var hiddenWidth = Double(IslandState.collapsedDefaultWidth)
    var hiddenHeight = Double(IslandState.collapsedDefaultHeight)
    var hiddenCornerRadius = Double(IslandState.collapsedDefaultRadius)

    var previewHeight: CGFloat? {
        switch mode {
        case .expandedRequest:
            min(
                Design.notchContentTopClearance + CGFloat(naturalContentHeight + topPadding + bottomPadding),
                CGFloat(maximumHeight)
            )
        case .minimal: CGFloat(minimalHeight)
        case .hidden: CGFloat(hiddenHeight)
        }
    }

    var previewWidth: Double {
        switch mode {
        case .expandedRequest:
            Double(Design.expandedSurfaceWidth(
                contentWidth: CGFloat(naturalContentWidth) + 2 * horizontalPadding,
                minimumSurfaceWidth: minimumSurfaceWidth,
                maximumSurfaceWidth: maximumSurfaceWidth
            ))
        case .minimal: min(minimalWidth, maximumSurfaceWidth)
        case .hidden: min(hiddenWidth, maximumSurfaceWidth)
        }
    }

    var maximumDetailsHeight: CGFloat {
        max(
            40,
            CGFloat(maximumHeight) - Design.notchContentTopClearance - CGFloat(topPadding + bottomPadding) - 96
        )
    }

    var previewTopCornerRadius: Double {
        switch mode {
        case .expandedRequest: topCornerRadius
        case .minimal: minimalCornerRadius
        case .hidden: hiddenCornerRadius
        }
    }

    var previewBottomCornerRadius: Double {
        switch mode {
        case .expandedRequest: bottomCornerRadius
        case .minimal: minimalCornerRadius
        case .hidden: hiddenCornerRadius
        }
    }

    var previewHorizontalPadding: Double {
        switch mode {
        case .expandedRequest: horizontalPadding
        case .minimal: minimalHorizontalPadding
        case .hidden: 0
        }
    }

    var previewTopPadding: Double {
        mode == .expandedRequest ? topPadding : 0
    }

    var previewBottomPadding: Double {
        mode == .expandedRequest ? bottomPadding : 0
    }

    let sampleNotification = PulauNotification(
        app: "com.apple.mail",
        title: "New message",
        body: "Sample notification text wraps naturally in the island."
    )

    let sampleRequest = PiAgentRequest(payload: PiRequestPayload(
        id: "island-geometry-preview",
        sessionId: "island-geometry-preview",
        kind: .question,
        title: "Choose a direction",
        context: nil,
        questions: [
            PiQuestion(
                id: "layout-choice",
                prompt: "Which layout should I use?",
                kind: .choice,
                options: ["Keep current layout", "Try a wider layout"],
                required: true
            ),
            PiQuestion(
                id: "constraints",
                prompt: "Any constraints I should keep?",
                kind: .text,
                options: [],
                required: false
            )
        ],
        toolName: nil,
        toolInput: nil,
        createdAt: .now
    ))

    var panelWidth: CGFloat {
        Design.expandedPanelWidth(
            surfaceWidth: isActive ? CGFloat(previewWidth) : Design.minimumPanelWidth - Design.panelMargin,
            maximumSurfaceWidth: maximumSurfaceWidth
        )
    }

    @discardableResult
    func start(blockedReason: String?) -> Bool {
        guard let blockedReason else {
            isActive = true
            status = "Sample is shown in Pulau’s actual notch."
            return true
        }
        isActive = false
        status = blockedReason
        return false
    }

    func stop(status: String) {
        isActive = false
        self.status = status
    }

    func setMinimumSurfaceWidth(_ value: CGFloat) {
        guard value.isFinite, value > 0 else { return }
        minimumSurfaceWidth = Double(value.rounded(.up))
        maximumSurfaceWidth = max(maximumSurfaceWidth, minimumSurfaceWidth)
    }

    func setMaximumSurfaceWidth(_ value: CGFloat) {
        guard value.isFinite, value > 0 else { return }
        maximumSurfaceWidth = max(Double(value.rounded(.down)), minimumSurfaceWidth)
    }

    func updateContentSize(width: CGFloat, height: CGFloat) {
        updateContentWidth(width)
        updateContentHeight(height)
    }

    func updateContentWidth(_ value: CGFloat) {
        guard value.isFinite, value > 0 else { return }
        let measured = value.rounded(.up)
        guard measured > 1, abs(naturalContentWidth - measured) >= 1 else { return }
        naturalContentWidth = measured
        hasMeasuredContentWidth = true
    }

    func updateContentHeight(_ value: CGFloat) {
        guard value.isFinite, value > 0 else { return }
        let measured = value.rounded(.up)
        guard measured > 1, abs(naturalContentHeight - measured) >= 1 else { return }
        naturalContentHeight = measured
    }

    func reset() {
        mode = .expandedRequest
        expandedLook = .agentSession
        maximumHeight = 320
        naturalContentWidth = 0
        hasMeasuredContentWidth = false
        naturalContentHeight = 189
        topCornerRadius = Double(IslandState.expandedDefaultRadius)
        bottomCornerRadius = Double(IslandState.expandedDefaultRadius)
        topPadding = 16
        bottomPadding = 16
        horizontalPadding = 24
        iconSize = 24
        minimalWidth = 332
        minimalHeight = 33
        minimalCornerRadius = 10
        minimalHorizontalPadding = 30
        hiddenWidth = Double(IslandState.collapsedDefaultWidth)
        hiddenHeight = Double(IslandState.collapsedDefaultHeight)
        hiddenCornerRadius = Double(IslandState.collapsedDefaultRadius)
    }

    func copyGeometry() {
        let value: String
        switch mode {
        case .expandedRequest:
            let clearance = Int(Design.notchContentTopClearance.rounded())
            let contentWidth = hasMeasuredContentWidth ? "\(Int(naturalContentWidth.rounded()))" : "measuring"
            value = "Expanded \(expandedLook.label): content width \(contentWidth) pt; surface \(Int(previewWidth.rounded())) × \(Int((previewHeight ?? 0).rounded())) pt; max height \(Int(maximumHeight.rounded())) pt; top radius \(Int(topCornerRadius.rounded())) pt; bottom radius \(Int(bottomCornerRadius.rounded())) pt; padding top \(Int(topPadding.rounded())) pt, bottom \(Int(bottomPadding.rounded())) pt, horizontal \(Int(horizontalPadding.rounded())) pt; icon \(Int(iconSize.rounded())) pt; notch clearance \(clearance) pt"
        case .minimal:
            value = "Minimal: \(Int(minimalWidth.rounded())) × \(Int(minimalHeight.rounded())) pt; radius \(Int(minimalCornerRadius.rounded())) pt; horizontal inset \(Int(minimalHorizontalPadding.rounded())) pt"
        case .hidden:
            value = "Hidden: \(Int(hiddenWidth.rounded())) × \(Int(hiddenHeight.rounded())) pt; radius \(Int(hiddenCornerRadius.rounded())) pt"
        }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(value, forType: .string)
        status = "Geometry copied. Preview values remain temporary."
    }
}
