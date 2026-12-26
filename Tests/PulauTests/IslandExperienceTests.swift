import CoreGraphics
import XCTest
@testable import Pulau

final class IslandContentModelTests: XCTestCase {
    func testRegistryDescriptorsAreUniqueAndKeepStackGroups() {
        let all = IslandContentRegistry.all
        XCTAssertEqual(Set(all.map(\.id)).count, all.count)
        XCTAssertEqual(Set(IslandContentKind.allCases).count, all.count)
        for kind in IslandContentKind.allCases {
            let descriptor = IslandContentRegistry.descriptor(for: kind)
            XCTAssertTrue(all.contains(descriptor))
        }
        XCTAssertTrue(IslandContentRegistry.batteryLow.replacesContent(with: IslandContentRegistry.batteryFull))
        XCTAssertTrue(IslandContentRegistry.alertNotification.replacesContent(with: IslandContentRegistry.reminderNotification))
        XCTAssertFalse(IslandContentRegistry.agentRequest.replacesContent(with: IslandContentRegistry.quotaAlert))
        XCTAssertEqual(IslandContentRegistry.agentRequest.priority, .agentRequest)
        XCTAssertEqual(IslandContentRegistry.batteryCharging.priority, .batteryAlert)
    }

    func testPriorityOrderingIncludesBatteryBetweenAlertAndReminder() {
        XCTAssertGreaterThan(IslandContentPriority.alertNotification.rawValue, IslandContentPriority.batteryAlert.rawValue)
        XCTAssertGreaterThan(IslandContentPriority.batteryAlert.rawValue, IslandContentPriority.reminderNotification.rawValue)
        XCTAssertTrue(IslandContentScheduler.canInterrupt(current: .reminderNotification, incoming: .batteryAlert))
        XCTAssertTrue(IslandContentScheduler.canInterrupt(current: .batteryAlert, incoming: .alertNotification))
        XCTAssertFalse(IslandContentScheduler.canInterrupt(current: .batteryAlert, incoming: .reminderNotification))
        XCTAssertTrue(IslandContentScheduler.shouldDelayNotification(agentRequestActive: true, incoming: .batteryAlert))
        XCTAssertFalse(IslandContentScheduler.shouldDelayNotification(agentRequestActive: false, incoming: .batteryAlert))
    }

    @MainActor
    func testPresenterExposesActiveDescriptorForCurrentSurface() {
        let presenter = BannerPresenter()
        XCTAssertNil(presenter.activeContentDescriptor)

        let note = PulauNotification(app: "com.example", title: "Alert", body: "Body")
        presenter.present(note, priority: .alertNotification)
        XCTAssertEqual(presenter.activeContentDescriptor, IslandContentRegistry.alertNotification)
        XCTAssertEqual(presenter.activeContentPriority, .alertNotification)

        presenter.clear()
        presenter.expandFromView()
        XCTAssertEqual(presenter.activeContentDescriptor, IslandContentRegistry.usage)
        XCTAssertEqual(presenter.activeContentPriority, .usage)
    }
}

final class BatteryAlertTests: XCTestCase {
    private func snapshot(_ percentage: Int, pluggedIn: Bool, charging: Bool = false) -> BatterySnapshot {
        BatterySnapshot(percentage: percentage, isCharging: charging, isPluggedIn: pluggedIn, isPresent: true)
    }

    func testBaselineDoesNotReplayOldState() {
        var tracker = BatteryAlertTracker(initial: snapshot(18, pluggedIn: false))
        XCTAssertNil(tracker.update(snapshot(18, pluggedIn: false)))
        XCTAssertNil(tracker.update(snapshot(17, pluggedIn: false)))

        var plugged = BatteryAlertTracker(initial: snapshot(100, pluggedIn: true, charging: false))
        XCTAssertNil(plugged.update(snapshot(100, pluggedIn: true, charging: false)))
    }

    func testChargingLowAndFullTransitions() {
        var tracker = BatteryAlertTracker(initial: snapshot(60, pluggedIn: false))
        XCTAssertEqual(tracker.update(snapshot(60, pluggedIn: true, charging: true)), BatteryAlert(kind: .charging, percentage: 60))
        XCTAssertNil(tracker.update(snapshot(80, pluggedIn: true, charging: true)))
        XCTAssertEqual(tracker.update(snapshot(100, pluggedIn: true, charging: false)), BatteryAlert(kind: .full, percentage: 100))
        XCTAssertNil(tracker.update(snapshot(100, pluggedIn: true, charging: false)))

        XCTAssertNil(tracker.update(snapshot(100, pluggedIn: false)))
        XCTAssertEqual(tracker.update(snapshot(20, pluggedIn: false)), BatteryAlert(kind: .low, percentage: 20))
        XCTAssertNil(tracker.update(snapshot(19, pluggedIn: false)))
    }

    func testLowBatteryHysteresisReactivatesAfterRecovery() {
        var tracker = BatteryAlertTracker(initial: snapshot(50, pluggedIn: false))
        XCTAssertEqual(tracker.update(snapshot(20, pluggedIn: false)), BatteryAlert(kind: .low, percentage: 20))
        XCTAssertNil(tracker.update(snapshot(26, pluggedIn: false)))
        XCTAssertEqual(tracker.update(snapshot(20, pluggedIn: false)), BatteryAlert(kind: .low, percentage: 20))
    }

    func testPluggingInAtFullReportsFullOnce() {
        var tracker = BatteryAlertTracker(initial: snapshot(50, pluggedIn: false))
        XCTAssertEqual(tracker.update(snapshot(100, pluggedIn: true)), BatteryAlert(kind: .full, percentage: 100))
        XCTAssertNil(tracker.update(snapshot(100, pluggedIn: true)))
    }

    func testMissingBatteryIsIgnored() {
        let missing = BatterySnapshot(percentage: 0, isCharging: false, isPluggedIn: false, isPresent: false)
        var tracker = BatteryAlertTracker(initial: snapshot(60, pluggedIn: false))
        XCTAssertNil(tracker.update(missing))
        XCTAssertEqual(tracker.update(snapshot(60, pluggedIn: true, charging: true)), BatteryAlert(kind: .charging, percentage: 60))
    }

    @MainActor
    func testPresenterShowsChargingAlertAsMinimalSurface() {
        let presenter = BannerPresenter()
        let alert = BatteryAlert(kind: .charging, percentage: 64)
        XCTAssertTrue(alert.isMinimalOnly)
        XCTAssertEqual(IslandContentRegistry.batteryCharging.supportsMinimalPresentation, true)

        presenter.presentBatteryAlert(alert)
        XCTAssertEqual(presenter.batteryAlert, alert)
        XCTAssertEqual(presenter.state, .minimal)
        XCTAssertEqual(presenter.presentationHeight, IslandState.collapsedDefaultHeight)
        XCTAssertEqual(
            presenter.presentationWidth(minimum: 185, maximum: Design.maximumSurfaceWidth(notchWidth: 185)),
            185 + Design.notchBaseExtension + IslandState.minimalBaseExtension
        )
        XCTAssertEqual(presenter.activeContentDescriptor, IslandContentRegistry.batteryCharging)

        // Hover and tap must not expand the charging alert into the full card.
        presenter.setHovered(true)
        XCTAssertEqual(presenter.state, .minimal)
        presenter.expandFromView()
        XCTAssertEqual(presenter.state, .minimal)
        presenter.setHovered(false)
        XCTAssertEqual(presenter.state, .minimal)

        presenter.clear()
        XCTAssertNil(presenter.batteryAlert)
        XCTAssertEqual(presenter.state, .collapsed)
    }

    @MainActor
    func testLowAndFullBatteryAlertsStillUseExpandedSurface() {
        for kind in [BatteryAlert.Kind.low, .full] {
            let presenter = BannerPresenter()
            let alert = BatteryAlert(kind: kind, percentage: kind == .low ? 18 : 100)
            XCTAssertFalse(alert.isMinimalOnly)
            presenter.presentBatteryAlert(alert)
            XCTAssertEqual(presenter.state, .full)
            XCTAssertEqual(presenter.presentationHeight, Design.notificationExpandedHeight)
            XCTAssertEqual(presenter.activeContentDescriptor?.priority, .batteryAlert)
        }
    }
}


final class IslandDisplayTests: XCTestCase {
    private let candidates = [
        IslandDisplayCandidate(displayID: 2, displayUUID: "EXT-UUID", isBuiltIn: false, isMain: true),
        IslandDisplayCandidate(displayID: 1, displayUUID: "BUILT-IN-UUID", isBuiltIn: true, isMain: false),
    ]

    func testDisplayResolverSupportsBuiltInMainAndSpecificSelection() {
        XCTAssertEqual(
            IslandDisplayResolver.resolveDisplayUUID(
                location: .builtIn,
                preferredDisplayUUID: nil,
                autoSwitch: false,
                candidates: candidates,
                mainDisplayID: 2
            ),
            "BUILT-IN-UUID"
        )
        XCTAssertEqual(
            IslandDisplayResolver.resolveDisplayUUID(
                location: .main,
                preferredDisplayUUID: nil,
                autoSwitch: false,
                candidates: candidates,
                mainDisplayID: 2
            ),
            "EXT-UUID"
        )
        XCTAssertEqual(
            IslandDisplayResolver.resolveDisplayUUID(
                location: .specific,
                preferredDisplayUUID: "built-in-uuid",
                autoSwitch: false,
                candidates: candidates,
                mainDisplayID: 2
            ),
            "BUILT-IN-UUID"
        )
        XCTAssertEqual(
            IslandDisplayResolver.resolveDisplayUUID(
                location: .specific,
                preferredDisplayUUID: "MISSING",
                autoSwitch: true,
                candidates: candidates,
                mainDisplayID: 2
            ),
            "EXT-UUID"
        )
        XCTAssertNil(
            IslandDisplayResolver.resolveDisplayUUID(
                location: .specific,
                preferredDisplayUUID: "MISSING",
                autoSwitch: false,
                candidates: candidates,
                mainDisplayID: 2
            )
        )
        XCTAssertNil(
            IslandDisplayResolver.resolveDisplayUUID(
                location: .builtIn,
                preferredDisplayUUID: nil,
                autoSwitch: true,
                candidates: [],
                mainDisplayID: 2
            )
        )
    }

    func testDisplayMetricsUseFloatingCapsuleWhenNoPhysicalNotch() {
        let metrics = IslandDisplayMetrics.resolve(for: nil)
        XCTAssertTrue(metrics.isFloating)
        XCTAssertEqual(metrics.notchWidth, 174)
        XCTAssertEqual(metrics.topInset, IslandDisplayMetrics.floatingTopInset)
        XCTAssertEqual(metrics.topInset, 8)
    }

    func testDisplayPreferencesPersist() throws {
        let suite = "PulauTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = IslandPreferences(defaults: defaults)
        XCTAssertEqual(preferences.displayLocation, .builtIn)
        XCTAssertNil(preferences.preferredDisplayUUID)
        XCTAssertTrue(preferences.autoSwitchDisplay)
        XCTAssertTrue(preferences.hideInFullscreen)
        XCTAssertTrue(preferences.batteryAlertsEnabled)

        preferences.displayLocation = .specific
        preferences.preferredDisplayUUID = "EXT-UUID"
        preferences.autoSwitchDisplay = false
        preferences.hideInFullscreen = false
        preferences.batteryAlertsEnabled = false

        let reloaded = IslandPreferences(defaults: defaults)
        XCTAssertEqual(reloaded.displayLocation, .specific)
        XCTAssertEqual(reloaded.preferredDisplayUUID, "EXT-UUID")
        XCTAssertFalse(reloaded.autoSwitchDisplay)
        XCTAssertFalse(reloaded.hideInFullscreen)
        XCTAssertFalse(reloaded.batteryAlertsEnabled)
    }
}

final class IslandVisibilityTests: XCTestCase {
    func testVisibilityPolicyHonorsDisplayLockSleepAndFullscreen() {
        XCTAssertFalse(IslandVisibilityPolicy.shouldShow(
            hasDisplay: false, isLocked: false, isSleeping: false, isFullscreen: false, hideInFullscreen: true
        ))
        XCTAssertFalse(IslandVisibilityPolicy.shouldShow(
            hasDisplay: true, isLocked: true, isSleeping: false, isFullscreen: false, hideInFullscreen: true
        ))
        XCTAssertFalse(IslandVisibilityPolicy.shouldShow(
            hasDisplay: true, isLocked: false, isSleeping: true, isFullscreen: false, hideInFullscreen: true
        ))
        XCTAssertFalse(IslandVisibilityPolicy.shouldShow(
            hasDisplay: true, isLocked: false, isSleeping: false, isFullscreen: true, hideInFullscreen: true
        ))
        XCTAssertTrue(IslandVisibilityPolicy.shouldShow(
            hasDisplay: true, isLocked: false, isSleeping: false, isFullscreen: true, hideInFullscreen: false
        ))
        XCTAssertTrue(IslandVisibilityPolicy.shouldShow(
            hasDisplay: true, isLocked: false, isSleeping: false, isFullscreen: false, hideInFullscreen: true
        ))
    }

    func testFullscreenDetectorIgnoresOwnWindowsOverlaysAndSmallWindows() {
        let screen = CGRect(x: 0, y: 0, width: 1512, height: 982)
        let fullscreen = IslandWindowInfo(layer: 0, ownerPID: 99, bounds: screen, alpha: 1)
        let small = IslandWindowInfo(layer: 0, ownerPID: 99, bounds: CGRect(x: 100, y: 100, width: 600, height: 400), alpha: 1)
        let overlay = IslandWindowInfo(layer: 3, ownerPID: 99, bounds: screen, alpha: 1)
        let own = IslandWindowInfo(layer: 0, ownerPID: 42, bounds: screen, alpha: 1)
        let hidden = IslandWindowInfo(layer: 0, ownerPID: 99, bounds: screen, alpha: 0)

        XCTAssertTrue(IslandFullscreenDetector.hasFullscreenWindow(windows: [small, fullscreen], screenFrame: screen, ownPID: 42))
        XCTAssertFalse(IslandFullscreenDetector.hasFullscreenWindow(windows: [small, overlay, own, hidden], screenFrame: screen, ownPID: 42))
    }

    func testFullscreenDetectorIgnoresFullscreenWindowOnAnotherDisplay() {
        let monitorA = CGRect(x: 0, y: 0, width: 1512, height: 982)
        let monitorB = CGRect(x: 1512, y: 0, width: 2560, height: 1440)
        let fullscreenOnB = IslandWindowInfo(layer: 0, ownerPID: 99, bounds: monitorB, alpha: 1)
        let fullscreenOnA = IslandWindowInfo(layer: 0, ownerPID: 99, bounds: monitorA, alpha: 1)
        let slightlyOverlappingA = IslandWindowInfo(
            layer: 0,
            ownerPID: 99,
            bounds: CGRect(x: 1462, y: 0, width: 2560, height: 1440),
            alpha: 1
        )

        XCTAssertFalse(IslandFullscreenDetector.hasFullscreenWindow(
            windows: [fullscreenOnB],
            screenFrame: monitorA,
            ownPID: 42
        ))
        XCTAssertFalse(IslandFullscreenDetector.hasFullscreenWindow(
            windows: [slightlyOverlappingA],
            screenFrame: monitorA,
            ownPID: 42
        ))
        XCTAssertTrue(IslandFullscreenDetector.hasFullscreenWindow(
            windows: [fullscreenOnB],
            screenFrame: monitorB,
            ownPID: 42
        ))
        XCTAssertTrue(IslandFullscreenDetector.hasFullscreenWindow(
            windows: [fullscreenOnA],
            screenFrame: monitorA,
            ownPID: 42
        ))
        XCTAssertFalse(IslandFullscreenDetector.hasFullscreenWindow(
            windows: [fullscreenOnA],
            screenFrame: monitorB,
            ownPID: 42
        ))
    }
}

final class IslandSwipeSupportTests: XCTestCase {
    func testSwipeEffectCurvesAndVisualMetrics() {
        var effect = IslandSwipeEffect()
        XCTAssertEqual(effect.opacity, 1)
        XCTAssertEqual(effect.blurRadius, 0)
        XCTAssertEqual(effect.scaleX, 1)
        XCTAssertEqual(effect.scaleY, 1)
        XCTAssertEqual(effect.cornerRadiusExpansion, 0)

        effect.interaction = .dismiss
        effect.progress = 0.5
        XCTAssertEqual(effect.easedProgress, 0.75, accuracy: 0.001)
        XCTAssertEqual(effect.blurRadius, 7.5, accuracy: 0.001)
        XCTAssertEqual(effect.opacity, 0.85, accuracy: 0.001)
        XCTAssertEqual(effect.cornerRadiusExpansion, 4.5, accuracy: 0.001)
        XCTAssertEqual(effect.scaleX, 0.9775, accuracy: 0.001)
        XCTAssertEqual(effect.scaleY, 0.94, accuracy: 0.001)

        effect.progress = 10
        XCTAssertEqual(effect.easedProgress, 1, accuracy: 0.001)
        XCTAssertEqual(effect.blurRadius, SwipeFeedbackMetrics.dismissBlurRadius, accuracy: 0.001)
        XCTAssertEqual(effect.opacity, 1 - SwipeFeedbackMetrics.dismissOpacityReduction, accuracy: 0.001)

        effect.interaction = .restore
        XCTAssertEqual(effect.blurRadius, SwipeFeedbackMetrics.restoreBlurRadius, accuracy: 0.001)
        XCTAssertEqual(effect.opacity, 1 - SwipeFeedbackMetrics.restoreOpacityReduction, accuracy: 0.001)
        XCTAssertGreaterThan(effect.scaleX, 1)
        XCTAssertGreaterThan(effect.scaleY, 1)
    }

    func testSwipeThresholdsAndDominance() {
        XCTAssertEqual(SwipeFeedbackMetrics.verticalThreshold, 60)
        XCTAssertEqual(SwipeFeedbackMetrics.horizontalThreshold, 60)
        XCTAssertEqual(SwipeFeedbackMetrics.directionDominanceMultiplier, 1.25)
        XCTAssertEqual(SwipeFeedbackMetrics.swipeCornerRadiusExpansion, 6)
    }
}

final class DeviceConnectionAlertTests: XCTestCase {
    private func sampleAirPods() -> DeviceBattery {
        DeviceBattery(
            id: "AA:BB:CC:DD:EE:FF",
            name: "Robby's AirPods Pro",
            percent: 88,
            kind: .headphones,
            leftPercent: 92,
            rightPercent: 88,
            casePercent: 64
        )
    }

    func testAlertMetadataAndAccessibilityLabel() {
        let airpods = sampleAirPods()
        let alert = DeviceConnectionAlert(device: airpods)
        XCTAssertEqual(alert.id, "device.connect.AA:BB:CC:DD:EE:FF")
        XCTAssertEqual(alert.descriptor, IslandContentRegistry.deviceConnected)
        XCTAssertEqual(alert.accessibilityLabel, "Robby's AirPods Pro connected, 88 percent battery")

        let noBatteryDevice = DeviceBattery(id: "bt-1", name: "Magic Trackpad", percent: nil, kind: .trackpad)
        let noBatteryAlert = DeviceConnectionAlert(device: noBatteryDevice)
        XCTAssertEqual(noBatteryAlert.accessibilityLabel, "Magic Trackpad connected")
    }

    @MainActor
    func testPresenterShowsDeviceConnectAlertOnExpandedSurfaceAndClearsCleanly() {
        let presenter = BannerPresenter()
        let alert = DeviceConnectionAlert(device: sampleAirPods())

        presenter.presentDeviceConnectionAlert(alert)
        XCTAssertEqual(presenter.deviceConnectionAlert, alert)
        XCTAssertEqual(presenter.state, .full)
        XCTAssertEqual(presenter.presentationHeight, Design.notificationExpandedHeight)
        XCTAssertEqual(presenter.activeContentDescriptor, IslandContentRegistry.deviceConnected)
        XCTAssertTrue(presenter.hasImportantContent)
        XCTAssertTrue(presenter.hasExpandedTransientContent)

        // Hover transitions do not collapse the active toast.
        presenter.setHovered(true)
        XCTAssertEqual(presenter.state, .full)
        presenter.setHovered(false)
        XCTAssertEqual(presenter.state, .full)

        presenter.dismissDeviceConnectionAlert()
        XCTAssertEqual(presenter.state, .collapsed)
        presenter.clearDeviceConnectionAlert()
        XCTAssertNil(presenter.deviceConnectionAlert)
        XCTAssertEqual(presenter.state, .collapsed)
        XCTAssertNil(presenter.activeContentDescriptor)
    }

    @MainActor
    func testDeviceConnectAlertYieldsToHigherPriorityContentAndClickOutside() {
        let presenter = BannerPresenter()
        let alert = DeviceConnectionAlert(device: sampleAirPods())

        presenter.presentDeviceConnectionAlert(alert)
        XCTAssertEqual(presenter.deviceConnectionAlert, alert)

        // Notification replaces device connection alert.
        let note = PulauNotification(app: "com.example", title: "Urgent", body: "Message")
        presenter.present(note, priority: .alertNotification)
        XCTAssertNil(presenter.deviceConnectionAlert)
        XCTAssertEqual(presenter.activeContentDescriptor, IslandContentRegistry.alertNotification)

        // Device connection alert does not preempt an active notification.
        presenter.presentDeviceConnectionAlert(alert)
        XCTAssertNil(presenter.deviceConnectionAlert)
        presenter.clear()

        // Agent request replaces device connection alert.
        presenter.presentDeviceConnectionAlert(alert)
        XCTAssertEqual(presenter.deviceConnectionAlert, alert)
        let request = PiAgentRequest(payload: PiRequestPayload(
            id: "req-1",
            sessionId: "sess-1",
            kind: .approval,
            title: "Approve tool",
            context: nil,
            questions: [],
            toolName: "bash",
            toolInput: nil,
            createdAt: .now
        ))
        presenter.presentAgentRequest(request)
        XCTAssertNil(presenter.deviceConnectionAlert)
        XCTAssertEqual(presenter.activeContentDescriptor, IslandContentRegistry.agentRequest)

        // Device connection alert does not preempt an active agent request.
        presenter.presentDeviceConnectionAlert(alert)
        XCTAssertNil(presenter.deviceConnectionAlert)
        presenter.clearAgentRequest()

        // Click outside clears the device connection alert and collapses.
        presenter.presentDeviceConnectionAlert(alert)
        XCTAssertEqual(presenter.deviceConnectionAlert, alert)
        presenter.clickOutside()
        XCTAssertNil(presenter.deviceConnectionAlert)
        XCTAssertEqual(presenter.state, .collapsed)
    }
}

final class GlobalShortcutTests: XCTestCase {
    func testAllShortcutsHaveUniqueKeysAndIncludeOpenCommands() {
        let all = GlobalShortcut.allCases
        XCTAssertEqual(all, [.toggleIsland, .openSessionCenter, .openClipboard, .openCommands])
        XCTAssertEqual(Set(all.map(\.keyCode)).count, all.count)
        XCTAssertEqual(Set(all.map(\.shortcutLabel)).count, all.count)
        XCTAssertEqual(GlobalShortcut.openCommands.rawValue, 4)
        XCTAssertEqual(GlobalShortcut.openCommands.displayName, "Open Commands")
        XCTAssertEqual(GlobalShortcut.openCommands.shortcutLabel, "⌃⌥K")
    }
}
