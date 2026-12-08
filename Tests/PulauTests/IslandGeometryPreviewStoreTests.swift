import XCTest
@testable import Pulau

@MainActor
final class IslandGeometryPreviewStoreTests: XCTestCase {
    func testGeometryDefaultsAndResetAreTransient() {
        let preview = IslandGeometryPreviewStore()
        XCTAssertEqual(preview.maximumHeight, 320)
        XCTAssertEqual(preview.minimumSurfaceWidth, 185)
        XCTAssertEqual(preview.naturalContentHeight, 189)
        XCTAssertEqual(preview.naturalContentWidth, 0)
        XCTAssertFalse(preview.hasMeasuredContentWidth)
        XCTAssertEqual(preview.previewWidth, 225)
        XCTAssertEqual(preview.previewHeight ?? 0, 261)
        XCTAssertEqual(preview.expandedLook, .agentSession)
        XCTAssertEqual(preview.topCornerRadius, 20)
        XCTAssertEqual(preview.bottomCornerRadius, 20)
        XCTAssertEqual(preview.topPadding, 16)
        XCTAssertEqual(preview.bottomPadding, 16)
        XCTAssertEqual(preview.horizontalPadding, 24)
        XCTAssertEqual(preview.iconSize, 24)

        preview.maximumHeight = 340
        preview.updateContentSize(width: 640, height: 300)
        preview.topCornerRadius = 12
        preview.bottomCornerRadius = 50
        preview.horizontalPadding = 28
        preview.topPadding = 12
        preview.bottomPadding = 8
        preview.iconSize = 32
        XCTAssertTrue(preview.start(blockedReason: nil))
        XCTAssertEqual(preview.previewWidth, 736)
        XCTAssertEqual(preview.panelWidth, 776)

        preview.stop(status: "Preview stopped.")
        XCTAssertFalse(preview.isActive)
        XCTAssertEqual(preview.panelWidth, 440)
        XCTAssertEqual(preview.previewWidth, 736)

        preview.reset()
        XCTAssertEqual(preview.maximumHeight, 320)
        XCTAssertEqual(preview.minimumSurfaceWidth, 185)
        XCTAssertEqual(preview.previewWidth, 225)
        XCTAssertEqual(preview.naturalContentWidth, 0)
        XCTAssertEqual(preview.naturalContentHeight, 189)
        XCTAssertEqual(preview.previewHeight ?? 0, 261)
        XCTAssertEqual(preview.topCornerRadius, 20)
        XCTAssertEqual(preview.bottomCornerRadius, 20)
        XCTAssertEqual(preview.topPadding, 16)
        XCTAssertEqual(preview.bottomPadding, 16)
        XCTAssertEqual(preview.horizontalPadding, 24)
        XCTAssertEqual(preview.iconSize, 24)
        XCTAssertFalse(IslandGeometryPreviewStore().isActive)
    }

    func testMinimalAndHiddenModesHaveIndependentTransientGeometry() {
        let preview = IslandGeometryPreviewStore()
        XCTAssertEqual(preview.minimalWidth, 332)
        XCTAssertEqual(preview.minimalHeight, 33)
        XCTAssertEqual(preview.minimalCornerRadius, 10)
        XCTAssertEqual(preview.minimalHorizontalPadding, 30)
        XCTAssertEqual(preview.hiddenWidth, 185)
        XCTAssertEqual(preview.hiddenHeight, 32)
        XCTAssertEqual(preview.hiddenCornerRadius, 18)

        XCTAssertTrue(preview.start(blockedReason: nil))
        preview.mode = .minimal
        XCTAssertEqual(preview.panelWidth, 440)
        preview.minimalWidth = 500
        XCTAssertEqual(preview.panelWidth, 540)
        preview.mode = .hidden
        XCTAssertEqual(preview.panelWidth, 440)
        preview.hiddenWidth = 220
        XCTAssertEqual(preview.previewWidth, 220)
        XCTAssertEqual(preview.panelWidth, 440)

        preview.reset()
        XCTAssertEqual(preview.mode, .expandedRequest)
        XCTAssertEqual(preview.minimalWidth, 332)
        XCTAssertEqual(preview.hiddenWidth, 185)
    }

    func testExpandedWidthFollowsMeasuredContentIndependentlyOfHeight() {
        let preview = IslandGeometryPreviewStore()
        preview.updateContentWidth(300)
        XCTAssertEqual(preview.previewWidth, 388)

        preview.maximumHeight = 220
        XCTAssertEqual(preview.previewHeight ?? 0, 220)
        XCTAssertEqual(preview.previewWidth, 388)
        XCTAssertEqual(preview.maximumDetailsHeight, 52)

        preview.updateContentHeight(220)
        XCTAssertEqual(preview.naturalContentHeight, 220)
        XCTAssertEqual(preview.previewWidth, 388)
        preview.expandedLook = .pushNotification
        XCTAssertEqual(preview.sampleNotification.app, "com.apple.mail")
    }

    func testMeasuredWidthRespectsNotchMinimumAndAvailableScreenBounds() {
        let preview = IslandGeometryPreviewStore()
        preview.setMinimumSurfaceWidth(220)
        preview.updateContentWidth(120)
        XCTAssertEqual(preview.previewWidth, 260)

        preview.start(blockedReason: nil)
        preview.setMaximumSurfaceWidth(500)
        preview.updateContentWidth(640)

        XCTAssertEqual(preview.previewWidth, 500)
        XCTAssertEqual(preview.panelWidth, 540)
    }

    func testContentHeightTracksNaturalSizeIndependentOfDisplayCap() {
        let preview = IslandGeometryPreviewStore()
        preview.updateContentHeight(0)
        preview.updateContentHeight(.nan)
        XCTAssertEqual(preview.naturalContentHeight, 189)

        preview.updateContentHeight(247.2)
        XCTAssertEqual(preview.naturalContentHeight, 248)
        XCTAssertEqual(preview.previewHeight ?? 0, 320)

        preview.maximumHeight = 200
        preview.updateContentHeight(320)
        XCTAssertEqual(preview.naturalContentHeight, 320)
        XCTAssertEqual(preview.previewHeight ?? 0, 200)
    }

    func testExpandedPreviewInsetsRadiiAndIconSizeAreTransient() {
        let preview = IslandGeometryPreviewStore()
        preview.topPadding = 10
        preview.bottomPadding = 6
        preview.horizontalPadding = 30
        preview.topCornerRadius = 8
        preview.bottomCornerRadius = 28
        preview.iconSize = 36
        preview.updateContentHeight(100)

        XCTAssertEqual(preview.previewHeight ?? 0, 156)
        XCTAssertEqual(preview.topPadding, 10)
        XCTAssertEqual(preview.bottomPadding, 6)
        XCTAssertEqual(preview.horizontalPadding, 30)
        XCTAssertEqual(preview.topCornerRadius, 8)
        XCTAssertEqual(preview.bottomCornerRadius, 28)
        XCTAssertEqual(preview.iconSize, 36)

        preview.reset()
        XCTAssertEqual(preview.previewHeight ?? 0, 261)
        XCTAssertEqual(preview.topPadding, 16)
        XCTAssertEqual(preview.bottomPadding, 16)
        XCTAssertEqual(preview.horizontalPadding, 24)
        XCTAssertEqual(preview.topCornerRadius, 20)
        XCTAssertEqual(preview.bottomCornerRadius, 20)
        XCTAssertEqual(preview.iconSize, 24)
        XCTAssertEqual(IslandGeometryPreviewStore().iconSize, 24)
    }

    func testPriorityReasonPreventsPreviewFromStarting() {
        let preview = IslandGeometryPreviewStore()
        XCTAssertFalse(preview.start(blockedReason: "A live request is active."))
        XCTAssertFalse(preview.isActive)
        XCTAssertEqual(preview.status, "A live request is active.")
    }
}
