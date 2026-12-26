import CoreFoundation
import Foundation
import Testing
@testable import Pulau

@Test func cleanNameStripsDirectionMarksAndWhitespace() {
    #expect(BannerSuppressionPolicy.cleanName("\u{200E}Mail\u{200E} ") == "Mail")
    #expect(BannerSuppressionPolicy.cleanName("  Slack  ") == "Slack")
    #expect(BannerSuppressionPolicy.cleanName("\u{200E}") == "")
}

@Test func axAttributedDescriptionAcceptsAttributedStringValues() {
    let value = CFAttributedStringCreate(nil, "Swiftcord, Hello" as CFString, nil)!
    #expect(BannerSuppressionPolicy.string(fromAXValue: value) == "Swiftcord, Hello")
}

@Test func appNameParsesFirstCommaSegmentOfDescription() {
    #expect(BannerSuppressionPolicy.appName(fromAttributedDescription: "Mail, Password reset") == "Mail")
    #expect(BannerSuppressionPolicy.appName(fromAttributedDescription: "\u{200E}Teams, Hi there, body, more") == "Teams")
    // No comma: the whole cleaned description is the app name.
    #expect(BannerSuppressionPolicy.appName(fromAttributedDescription: "Mail") == "Mail")
    #expect(BannerSuppressionPolicy.appName(fromAttributedDescription: "\u{200E} ") == nil)
    // A leading comma yields no name rather than an empty match.
    #expect(BannerSuppressionPolicy.appName(fromAttributedDescription: ", Body") == nil)
}

@Test func appNameUsesAXTitleToParsePersistentNotificationDescriptions() {
    #expect(BannerSuppressionPolicy.appName(fromAttributedDescription: "Microsoft Teams Teams, Hello", title: "Teams") == "Microsoft Teams")
    #expect(BannerSuppressionPolicy.appName(fromAttributedDescription: "Mail, Password reset", title: "Password reset") == "Mail")
    #expect(BannerSuppressionPolicy.appName(fromAttributedDescription: "Slack, Message", title: "Unrelated") == "Slack")
}

@Test func matchesIsCaseAndWhitespaceInsensitive() {
    let suppressed: Set<String> = ["Mail", "Microsoft Teams"]
    #expect(BannerSuppressionPolicy.matches("mail", suppressed: suppressed))
    #expect(BannerSuppressionPolicy.matches("\u{200E}MICROSOFT TEAMS\u{200E}", suppressed: suppressed))
    #expect(!BannerSuppressionPolicy.matches("Slack", suppressed: suppressed))
    #expect(!BannerSuppressionPolicy.matches("", suppressed: suppressed))
}

@Test func suppressedDisplayNamesFilterMutedApps() {
    let names = BannerSuppressionPolicy.suppressedDisplayNames(
        for: ["com.apple.mail", "com.tinyspeck.slack", "com.unknown.app"],
        isEnabled: { $0 != "com.tinyspeck.slack" }, // muted
        displayName: { $0 == "com.apple.mail" ? "Mail" : $0 } // unresolvable falls back to bundle ID
    )
    #expect(names == ["Mail", "com.unknown.app"])
    // An unresolvable name never matches a banner description, so that app fails visible.
    #expect(!BannerSuppressionPolicy.matches("Rekursive Gruppe", suppressed: names))
}

@Test func recoveryDeduplicatesPersistedCGWindowIDsKeepingFirstOriginalPosition() {
    #expect(BannerSuppressionPolicy.firstRecoveryRecordIndices(windowNumbers: [29, 29, nil, nil, 31]) == [0, 2, 3, 4])
}

@Test func recoveryPairsGroupsByCGWindowIDAndKeepsAmbiguousGroups() {
    #expect(BannerSuppressionPolicy.canRecoverParkedWindowGroup(
        candidateWindowNumbers: [20, 10], savedWindowNumbers: [10, 20]
    ))
    #expect(BannerSuppressionPolicy.canRecoverParkedWindowGroup(
        candidateWindowNumbers: [10], savedWindowNumbers: [nil]
    ))
    #expect(!BannerSuppressionPolicy.canRecoverParkedWindowGroup(
        candidateWindowNumbers: [10], savedWindowNumbers: [nil, nil]
    ))
    #expect(!BannerSuppressionPolicy.canRecoverParkedWindowGroup(
        candidateWindowNumbers: [10, 10], savedWindowNumbers: [10, 20]
    ))
    #expect(!BannerSuppressionPolicy.canRecoverParkedWindowGroup(
        candidateWindowNumbers: [20, 10], savedWindowNumbers: [nil, 10]
    ))
    #expect(!BannerSuppressionPolicy.canRecoverParkedWindowGroup(
        candidateWindowNumbers: [10], savedWindowNumbers: []
    ))
}

@Test func axRetryBackoffGrowsToFiveSeconds() {
    #expect(BannerSuppressionPolicy.nextAXRetryDelay(current: 1) == 2)
    #expect(BannerSuppressionPolicy.nextAXRetryDelay(current: 2) == 4)
    #expect(BannerSuppressionPolicy.nextAXRetryDelay(current: 4) == 5)
    #expect(BannerSuppressionPolicy.nextAXRetryDelay(current: 5) == 5)
}

@Test func staleRecoveryPersistsOnlyWhileCGWindowBoundsRemainParked() {
    let parkPoint = CGPoint(x: 0, y: -9999)
    let parkedBounds = CGRect(x: 0, y: -9999, width: 1470, height: 956)
    let restoredBounds = CGRect(x: 0, y: 0, width: 1470, height: 956)

    #expect(BannerSuppressionPolicy.shouldRetainRecoveryRecord(
        state: .parked, bounds: parkedBounds, parkPoint: parkPoint
    ))
    #expect(!BannerSuppressionPolicy.shouldRetainRecoveryRecord(
        state: .unknown, bounds: restoredBounds, parkPoint: parkPoint
    ))
    #expect(BannerSuppressionPolicy.shouldRetainRecoveryRecord(
        state: .unknown, bounds: nil, parkPoint: parkPoint
    ))
    #expect(!BannerSuppressionPolicy.shouldRetainRecoveryRecord(
        state: .visible, bounds: parkedBounds, parkPoint: parkPoint
    ))
    #expect(!BannerSuppressionPolicy.shouldRetainRecoveryRecord(
        state: .missing, bounds: nil, parkPoint: parkPoint
    ))
}

@Test func recoveryUsesExactCGWindowIdentityWhenAXPositionIsStale() {
    #expect(BannerSuppressionPolicy.shouldRecoverWindowByCGID(
        savedPID: 758, currentPID: 758, savedWindowNumber: 29, currentWindowNumber: 29, state: .parked
    ))
    #expect(!BannerSuppressionPolicy.shouldRecoverWindowByCGID(
        savedPID: 758, currentPID: 758, savedWindowNumber: 29, currentWindowNumber: 30, state: .parked
    ))
    #expect(!BannerSuppressionPolicy.shouldRecoverWindowByCGID(
        savedPID: 758, currentPID: 758, savedWindowNumber: 29, currentWindowNumber: 29, state: .visible
    ))
}

@Test func crashRecoveryOnlyTargetsParkedWindowFromSameNotificationCenterProcess() {
    let parkPoint = CGPoint(x: 0, y: -9999)
    #expect(BannerSuppressionPolicy.isAtParkPoint(parkPoint, parkPoint: parkPoint))
    #expect(!BannerSuppressionPolicy.isAtParkPoint(CGPoint(x: -9999, y: 0), parkPoint: parkPoint))
    #expect(BannerSuppressionPolicy.shouldRecoverParkedWindow(
        savedPID: 1046, currentPID: 1046, savedWindowNumber: 51, currentWindowNumber: 51,
        position: parkPoint, parkPoint: parkPoint
    ))
    #expect(BannerSuppressionPolicy.shouldRecoverParkedWindow(
        savedPID: 1046, currentPID: 1046, savedWindowNumber: nil, currentWindowNumber: 51,
        position: parkPoint, parkPoint: parkPoint
    ))
    #expect(!BannerSuppressionPolicy.shouldRecoverParkedWindow(
        savedPID: 1046, currentPID: 1046, savedWindowNumber: 51, currentWindowNumber: 52,
        position: parkPoint, parkPoint: parkPoint
    ))
    #expect(!BannerSuppressionPolicy.shouldRecoverParkedWindow(
        savedPID: 1046, currentPID: 2046, savedWindowNumber: 51, currentWindowNumber: 51,
        position: parkPoint, parkPoint: parkPoint
    ))
    #expect(!BannerSuppressionPolicy.shouldRecoverParkedWindow(
        savedPID: 1046, currentPID: 1046, savedWindowNumber: 51, currentWindowNumber: 51,
        position: CGPoint(x: 0, y: -9000), parkPoint: parkPoint
    ))
    #expect(!BannerSuppressionPolicy.shouldRecoverParkedWindow(
        savedPID: 1046, currentPID: 1046, savedWindowNumber: 51, currentWindowNumber: 51,
        position: .zero, parkPoint: parkPoint
    ))
}

@Test func transientWindowStatesDoNotCountAsFailedHideChecks() {
    #expect(BannerSuppressionPolicy.nextVisibleChecks(current: 0, state: .visible) == 1)
    #expect(BannerSuppressionPolicy.nextVisibleChecks(current: 3, state: .parked) == 0)
    #expect(BannerSuppressionPolicy.nextVisibleChecks(current: 3, state: .unknown) == 3)
    #expect(BannerSuppressionPolicy.nextVisibleChecks(current: 3, state: .missing) == 3)
    #expect(!BannerSuppressionPolicy.shouldFailOpen(visibleChecks: 14))
    #expect(BannerSuppressionPolicy.shouldFailOpen(visibleChecks: 15))
}

@Test func recentOffscreenMoveEchoIsIgnoredOnlyBriefly() {
    let parkPoint = CGPoint(x: 0, y: -9999)
    #expect(BannerSuppressionPolicy.shouldIgnoreSelfMoveEcho(
        elapsed: 0.4, position: CGPoint(x: 0, y: -9999), parkPoint: parkPoint
    ))
    #expect(!BannerSuppressionPolicy.shouldIgnoreSelfMoveEcho(
        elapsed: 0.7, position: CGPoint(x: 0, y: -9999), parkPoint: parkPoint
    ))
    #expect(!BannerSuppressionPolicy.shouldIgnoreSelfMoveEcho(
        elapsed: 0.2, position: .zero, parkPoint: parkPoint
    ))
}

@Test func replacementCGWindowIdentityRequiresOldWindowMissing() {
    #expect(BannerSuppressionPolicy.shouldAdoptReplacementWindow(state: .missing, oldID: 15, newID: 16))
    #expect(!BannerSuppressionPolicy.shouldAdoptReplacementWindow(state: .unknown, oldID: 15, newID: 16))
    #expect(!BannerSuppressionPolicy.shouldAdoptReplacementWindow(state: .missing, oldID: 15, newID: 15))
}

@Test func staleAXOmissionKeepsRecoveryUntilCGWindowIsConfirmedGone() {
    #expect(BannerSuppressionPolicy.nextMissingChecks(current: 2, state: .unknown) == 2)
    #expect(BannerSuppressionPolicy.nextMissingChecks(current: 2, state: .parked) == 0)
    #expect(BannerSuppressionPolicy.nextMissingChecks(current: 0, state: .missing) == 1)
    #expect(!BannerSuppressionPolicy.shouldDiscardStaleWindow(state: .missing, missingChecks: 4))
    #expect(BannerSuppressionPolicy.shouldDiscardStaleWindow(state: .missing, missingChecks: 5))
}

@Test func staleLedgerRecordsAreDroppedWhenAnotherRecordOwnsTheCGWindowOrItIsVisible() {
    #expect(!BannerSuppressionPolicy.shouldDropStaleRecord(
        state: .parked, hasLiveOwner: false, hasKeptStaleOwner: false
    ))
    // Repeated banners can hand out new AX wrappers for the same parked CG
    // window: old wrapper records must not accumulate forever.
    #expect(BannerSuppressionPolicy.shouldDropStaleRecord(
        state: .parked, hasLiveOwner: true, hasKeptStaleOwner: false
    ))
    #expect(BannerSuppressionPolicy.shouldDropStaleRecord(
        state: .parked, hasLiveOwner: false, hasKeptStaleOwner: true
    ))
    // A visible window is no longer hidden by Pulau; drop stale suppression state.
    #expect(BannerSuppressionPolicy.shouldDropStaleRecord(
        state: .visible, hasLiveOwner: false, hasKeptStaleOwner: false
    ))
    #expect(!BannerSuppressionPolicy.shouldDropStaleRecord(
        state: .missing, hasLiveOwner: false, hasKeptStaleOwner: false
    ))
}

@Test func directWindowIdentityWinsOverAmbiguousFrameMatches() {
    #expect(BannerSuppressionPolicy.cgWindowNumber(direct: 15, frameMatches: [15, 16]) == 15)
    #expect(BannerSuppressionPolicy.cgWindowNumber(direct: nil, frameMatches: [15]) == 15)
    #expect(BannerSuppressionPolicy.cgWindowNumber(direct: nil, frameMatches: [15, 16]) == nil)
}

@Test func cgWindowCorrelationRequiresMatchingAXFrameWithinTwoPoints() {
    let axFrame = CGRect(x: 1400, y: 40, width: 440, height: 90)
    #expect(BannerSuppressionPolicy.cgWindowBoundsMatchAXWindow(windowBounds: axFrame, axWindowBounds: axFrame))
    #expect(BannerSuppressionPolicy.cgWindowBoundsMatchAXWindow(
        windowBounds: CGRect(x: 1401, y: 39, width: 441, height: 89), axWindowBounds: axFrame
    ))
    #expect(!BannerSuppressionPolicy.cgWindowBoundsMatchAXWindow(
        windowBounds: CGRect(x: 1403, y: 40, width: 440, height: 90), axWindowBounds: axFrame
    ))
    #expect(!BannerSuppressionPolicy.cgWindowBoundsMatchAXWindow(
        windowBounds: CGRect(x: 1400, y: 40, width: 100, height: 20), axWindowBounds: axFrame
    ))
}

@Test func accessibilityCaptureRequiresEverySharedBannerToBeReadable() {
    #expect(BannerSuppressionPolicy.canSuppressAccessibilityBanners(capturedCount: 1, bannerCount: 1))
    #expect(!BannerSuppressionPolicy.canSuppressAccessibilityBanners(capturedCount: 1, bannerCount: 2))
    #expect(!BannerSuppressionPolicy.canSuppressAccessibilityBanners(capturedCount: 0, bannerCount: 1))
    #expect(!BannerSuppressionPolicy.canSuppressAccessibilityBanners(capturedCount: 0, bannerCount: 0))
}

@Test func decideParksWindowWhenAllBannersAreMirrored() {
    let suppressed: Set<String> = ["Mail"]
    #expect(BannerSuppressionPolicy.decide(appNames: ["Mail"], suppressedNames: suppressed, isParked: false) == .park)
    #expect(BannerSuppressionPolicy.decide(appNames: ["mail", "Mail"], suppressedNames: suppressed, isParked: true) == .park)
}

@Test func decideLeavesWindowWhenMutedOrUnknownAppPresent() {
    let suppressed: Set<String> = ["Mail"]
    #expect(BannerSuppressionPolicy.decide(appNames: ["Mail", "Slack"], suppressedNames: suppressed, isParked: false) == .leave)
    #expect(BannerSuppressionPolicy.decide(appNames: ["Something Else"], suppressedNames: suppressed, isParked: false) == .leave)
}

@Test func decideRestoresParkedWindowWhenMutedAppJoins() {
    let suppressed: Set<String> = ["Mail"]
    // A muted app appeared in a window Pulau had parked: bring it back.
    #expect(BannerSuppressionPolicy.decide(appNames: ["Mail", "Slack"], suppressedNames: suppressed, isParked: true) == .restore)
    #expect(BannerSuppressionPolicy.decide(appNames: [""], suppressedNames: suppressed, isParked: true) == .restore)
}

@Test func decideFailsVisibleWhenBannerDescriptionsUnreadable() {
    // Empty app names model an unreadable-description window: never hide it.
    #expect(BannerSuppressionPolicy.decide(appNames: [], suppressedNames: ["Mail"], isParked: false) == .leave)
    #expect(BannerSuppressionPolicy.decide(appNames: [], suppressedNames: ["Mail"], isParked: true) == .restore)
}

// MARK: - Banner capture lifetime deduplication

private func capturedBanner(
    _ identity: String, app: String = "Mail", title: String? = "Password reset"
) -> ParsedAccessibilityBanner {
    ParsedAccessibilityBanner(
        appName: app,
        identity: identity,
        notification: title.map { PulauNotification(app: app, title: $0, body: "") }
    )
}

@Test func bannerCaptureTrackerEmitsPersistentBannerExactlyOnce() {
    var tracker = AccessibilityBannerCaptureTracker()
    let banner = capturedBanner("ax-banner:42#7")
    // The banner stays in the AX tree across 100 sweeps (20 s — well past the
    // notification queue's five-second fingerprint window); it must be
    // captured exactly once.
    var mirrorCount = 0
    for _ in 0..<100 {
        tracker.capture([banner], mirroring: { _ in mirrorCount += 1; return true })
        tracker.retireMissing(observedIdentities: [banner.identity], sweepIsComplete: true)
    }
    #expect(mirrorCount == 1)
}

@Test func bannerCaptureTrackerDoesNotReemitWhileBannerRemainsObserved() {
    var tracker = AccessibilityBannerCaptureTracker()
    let banner = capturedBanner("ax-banner:42#7")
    var mirrorCount = 0
    #expect(tracker.capture([banner], mirroring: { _ in mirrorCount += 1; return true }) == 1)
    for _ in 0..<100 {
        tracker.capture([banner], mirroring: { _ in mirrorCount += 1; return true })
        tracker.retireMissing(observedIdentities: [banner.identity], sweepIsComplete: true)
    }
    #expect(mirrorCount == 1)
}

@Test func bannerCaptureTrackerRetiresMissingBannerAndEmitsDistinctLaterOne() {
    var tracker = AccessibilityBannerCaptureTracker()
    let first = capturedBanner("ax-banner:42#7")
    #expect(tracker.capture([first], mirroring: { _ in true }) == 1)
    // The banner is dismissed and leaves the AX tree.
    tracker.retireMissing(observedIdentities: [], sweepIsComplete: true)
    // A distinct later notification, even reusing the AX identifier, emits.
    let second = capturedBanner("ax-banner:42#9", title: "New message")
    #expect(tracker.capture([second], mirroring: { _ in true }) == 1)
}

@Test func bannerCaptureTrackerKeepsConcurrentBannersWithSharedIdentifierDistinct() {
    var tracker = AccessibilityBannerCaptureTracker()
    let stacked = [
        capturedBanner("ax-banner:shared#1", title: "First"),
        capturedBanner("ax-banner:shared#2", title: "Second"),
    ]
    var mirrorCount = 0
    #expect(tracker.capture(stacked, mirroring: { _ in mirrorCount += 1; return true }) == 2)
    #expect(mirrorCount == 2)
    // Both stay accepted (and un-re-emitted) while they remain on screen.
    #expect(tracker.capture(stacked, mirroring: { _ in mirrorCount += 1; return true }) == 2)
    tracker.retireMissing(observedIdentities: Set(stacked.map(\.identity)), sweepIsComplete: true)
    #expect(tracker.capture(stacked, mirroring: { _ in mirrorCount += 1; return true }) == 2)
    #expect(mirrorCount == 2)
}

@Test func bannerCaptureTrackerResetReemitsForNewObserverSession() {
    var tracker = AccessibilityBannerCaptureTracker()
    let banner = capturedBanner("ax-element:5")
    var mirrorCount = 0
    #expect(tracker.capture([banner], mirroring: { _ in mirrorCount += 1; return true }) == 1)
    tracker.capture([banner], mirroring: { _ in mirrorCount += 1; return true })
    #expect(mirrorCount == 1)
    // Notification Center restarted or the observer re-attached: banners still
    // on screen were not mirrored by the previous session, so emit again.
    tracker.reset()
    #expect(tracker.capture([banner], mirroring: { _ in mirrorCount += 1; return true }) == 1)
    #expect(mirrorCount == 2)
}

@Test func bannerCaptureTrackerEmitsUnreadableBannerOnceContentBecomesReadable() {
    var tracker = AccessibilityBannerCaptureTracker()
    let unreadable = capturedBanner("ax-banner:42#7", title: nil)
    #expect(tracker.capture([unreadable], mirroring: { _ in true }) == 0)
    let readable = capturedBanner("ax-banner:42#7", title: "Now readable")
    #expect(tracker.capture([readable], mirroring: { _ in true }) == 1)
    #expect(tracker.capture([readable], mirroring: { _ in true }) == 1)
}

@Test func bannerCaptureTrackerFailsVisibleWhenAcceptedBannerBecomesUnreadable() {
    var tracker = AccessibilityBannerCaptureTracker()
    let readable = capturedBanner("ax-banner:42#7")
    var mirrorCount = 0
    // Readable sweep: mirrored and accepted, so the shared host may park.
    #expect(tracker.capture([readable], mirroring: { _ in mirrorCount += 1; return true }) == 1)
    #expect(BannerSuppressionPolicy.canSuppressAccessibilityBanners(capturedCount: 1, bannerCount: 1))
    // The banner's payload goes unreadable mid-display: this sweep cannot
    // capture it, so it must fail visible even though an earlier sweep
    // accepted the identity — the shared native host stays on screen.
    let unreadable = capturedBanner("ax-banner:42#7", title: nil)
    #expect(tracker.capture([unreadable], mirroring: { _ in mirrorCount += 1; return true }) == 0)
    #expect(!BannerSuppressionPolicy.canSuppressAccessibilityBanners(capturedCount: 0, bannerCount: 1))
    // Readable again: lifetime dedup holds (no duplicate mirror) and the
    // earlier acceptance applies once more, so suppression may resume.
    #expect(tracker.capture([readable], mirroring: { _ in mirrorCount += 1; return true }) == 1)
    #expect(mirrorCount == 1)
    #expect(BannerSuppressionPolicy.canSuppressAccessibilityBanners(capturedCount: 1, bannerCount: 1))
}

@Test func rejectedBannerCaptureKeepsSuppressionFailVisible() {
    var tracker = AccessibilityBannerCaptureTracker()
    let banner = capturedBanner("ax-banner:42#7")
    // The watcher rejected the capture (unresolved or ambiguous identity, or
    // a muted app): the banner is not mirrored, so its native host must stay
    // visible rather than be parked off-screen.
    #expect(tracker.capture([banner], mirroring: { _ in false }) == 0)
    #expect(!BannerSuppressionPolicy.canSuppressAccessibilityBanners(capturedCount: 0, bannerCount: 1))
    // Rejection is sticky for the banner's lifetime: later sweeps neither
    // re-offer it nor count it as captured.
    #expect(tracker.capture([banner], mirroring: { _ in true }) == 0)
    #expect(!BannerSuppressionPolicy.canSuppressAccessibilityBanners(capturedCount: 0, bannerCount: 1))
    // An accepted sibling does not rescue a rejected banner's shared host.
    let sibling = capturedBanner("ax-banner:42#9", title: "Second")
    #expect(tracker.capture([banner, sibling], mirroring: { _ in true }) == 1)
    #expect(!BannerSuppressionPolicy.canSuppressAccessibilityBanners(capturedCount: 1, bannerCount: 2))
}

@Test func incompleteSweepRetainsBannerIdentityUntilCompleteAbsenceRetiresIt() {
    var tracker = AccessibilityBannerCaptureTracker()
    let banner = capturedBanner("ax-banner:42#7")
    #expect(tracker.capture([banner], mirroring: { _ in true }) == 1)
    // The next sweep could not read an AX window: absence is unproven, so
    // retiring would replay the banner once the subtree becomes readable.
    tracker.retireMissing(observedIdentities: [], sweepIsComplete: false)
    var mirrorCount = 0
    // The still-displayed banner is not re-offered after the tree recovers.
    #expect(tracker.capture([banner], mirroring: { _ in mirrorCount += 1; return true }) == 1)
    #expect(mirrorCount == 0)
    // A later complete sweep observing no banners proves dismissal: retire,
    // so a distinct subsequent banner still emits.
    tracker.retireMissing(observedIdentities: [], sweepIsComplete: true)
    let distinct = capturedBanner("ax-banner:42#9", title: "New message")
    #expect(tracker.capture([distinct], mirroring: { _ in true }) == 1)
}

@Test func openNotificationCenterIsNeverParkedAndItsHistoryIsIgnored() {
    let suppressed: Set<String> = ["Mail", "Slack"]
    #expect(BannerSuppressionPolicy.isNotificationListIdentifier("AXNotificationListItems"))
    #expect(!BannerSuppressionPolicy.isNotificationListIdentifier("AXNotificationCenterBanner"))
    // Even when every app in the shared window is mirrored, an open
    // Notification Center panel must stay visible instead of being parked.
    #expect(BannerSuppressionPolicy.decide(
        appNames: ["Mail", "Slack"], suppressedNames: suppressed,
        isParked: false, notificationCenterOpen: true
    ) == .leave)
    #expect(BannerSuppressionPolicy.decide(
        appNames: ["Mail"], suppressedNames: suppressed,
        isParked: true, notificationCenterOpen: true
    ) == .restore)
}

@MainActor
@Test func bannerSuppressorAndObserverDeactivateAndDeinitCleanly() {
    var suppressor: BannerSuppressor? = BannerSuppressor()
    suppressor?.deactivate()
    #expect(suppressor?.status == .off)
    #expect(suppressor?.isActive == false)
    suppressor = nil

    var observer: NCBannerObserver? = NCBannerObserver()
    observer?.stop()
    #expect(observer?.isObserving == false)
    observer = nil
}
