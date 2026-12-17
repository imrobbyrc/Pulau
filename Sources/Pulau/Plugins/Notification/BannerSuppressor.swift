import AppKit
@preconcurrency import ApplicationServices
import CoreFoundation
import Combine
import CoreGraphics
import Darwin
import OSLog

private typealias AXWindowIDLookup = @convention(c) (AXUIElement, UnsafeMutablePointer<CGWindowID>) -> AXError

/// Pure decision logic for hiding Notification Center banners. Kept free of
/// Accessibility calls so the rules are unit-testable.
enum BannerSuppressionPolicy {
    /// Host windows carry these subroles on their banner elements (macOS 26
    /// shares one persistent host; older macOS used one window per banner).
    static let bannerSubroles: Set<String> = [
        "AXNotificationCenterBanner",
        "AXNotificationCenterBannerStack",
        "AXNotificationCenterAlert",
        "AXNotificationCenterAlertStack",
    ]

    static func isBannerSubrole(_ subrole: String) -> Bool {
        bannerSubroles.contains(subrole)
    }

    /// Strips invisible formatting scalars (e.g. U+200E) and surrounding whitespace.
    static func cleanName(_ name: String) -> String {
        name.unicodeScalars
            .filter { !$0.properties.isDefaultIgnorableCodePoint }
            .reduce(into: "") { $0.append(Character($1)) }
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// A banner's app name is the first comma-separated segment of its
    /// attributed description, e.g. "Mail, Password reset" -> "Mail".
    static func string(fromAXValue value: CFTypeRef) -> String? {
        if let string = value as? String { return string }
        guard CFGetTypeID(value) == CFAttributedStringGetTypeID() else { return nil }
        return CFAttributedStringGetString((value as! CFAttributedString)) as String
    }

    static func appName(fromAttributedDescription raw: String, title: String? = nil) -> String? {
        let cleaned = cleanName(raw)
        if let title {
            let cleanTitle = cleanName(title)
            if !cleanTitle.isEmpty {
                let padded = cleaned + ", "
                for marker in [", \(cleanTitle), ", " \(cleanTitle), "] {
                    guard let range = padded.range(of: marker) else { continue }
                    let name = cleanName(String(padded[..<range.lowerBound]))
                    if !name.isEmpty, !name.contains(", ") { return name }
                }
            }
        }
        guard let range = cleaned.range(of: ", ") else { return cleaned.isEmpty ? nil : cleaned }
        let name = cleanName(String(cleaned[..<range.lowerBound]))
        return name.isEmpty ? nil : name
    }

    /// Accessibility capture may hide a shared host only when every banner
    /// in it was accepted for mirroring — readable and taken by the watcher
    /// (identity resolved, app not muted). Any rejected banner fails visible.
    static func canSuppressAccessibilityBanners(capturedCount: Int, bannerCount: Int) -> Bool {
        bannerCount > 0 && capturedCount == bannerCount
    }

    static func matches(_ appName: String, suppressed: Set<String>) -> Bool {
        let key = cleanName(appName).lowercased()
        guard !key.isEmpty else { return false }
        return suppressed.contains { $0.lowercased() == key }
    }

    static func nextAXRetryDelay(current: TimeInterval) -> TimeInterval {
        min(max(current * 2, 2), 5)
    }

    static func firstRecoveryRecordIndices(windowNumbers: [UInt32?]) -> [Int] {
        var seen = Set<UInt32>()
        return windowNumbers.enumerated().compactMap { index, number in
            guard let number else { return index }
            return seen.insert(number).inserted ? index : nil
        }
    }

    static func canRecoverParkedWindowGroup(
        candidateWindowNumbers: [UInt32], savedWindowNumbers: [UInt32?]
    ) -> Bool {
        guard !candidateWindowNumbers.isEmpty, candidateWindowNumbers.count == savedWindowNumbers.count,
              Set(candidateWindowNumbers).count == candidateWindowNumbers.count else { return false }
        if candidateWindowNumbers.count == 1 {
            return savedWindowNumbers[0] == nil || savedWindowNumbers[0] == candidateWindowNumbers[0]
        }
        let savedIDs = savedWindowNumbers.compactMap { $0 }
        return savedIDs.count == savedWindowNumbers.count && Set(savedIDs) == Set(candidateWindowNumbers)
    }

    static func isAtParkPoint(_ position: CGPoint, parkPoint: CGPoint) -> Bool {
        abs(position.x - parkPoint.x) <= 2 && abs(position.y - parkPoint.y) <= 2
    }

    static func shouldIgnoreSelfMoveEcho(elapsed: TimeInterval, position: CGPoint, parkPoint: CGPoint) -> Bool {
        elapsed >= 0 && elapsed < 0.6 && isAtParkPoint(position, parkPoint: parkPoint)
    }

    static func shouldRecoverParkedWindow(
        savedPID: Int32, currentPID: Int32, savedWindowNumber: UInt32?, currentWindowNumber: UInt32,
        position: CGPoint, parkPoint: CGPoint
    ) -> Bool {
        savedPID == currentPID && savedPID > 0 &&
            (savedWindowNumber == nil || savedWindowNumber == currentWindowNumber) &&
            abs(position.x - parkPoint.x) <= 2 && abs(position.y - parkPoint.y) <= 2
    }

    static func shouldRecoverWindowByCGID(
        savedPID: Int32, currentPID: Int32, savedWindowNumber: UInt32?, currentWindowNumber: UInt32,
        state: VerificationState
    ) -> Bool {
        savedPID == currentPID && savedPID > 0 && savedWindowNumber == currentWindowNumber && state == .parked
    }

    enum VerificationState {
        case parked
        case visible
        case missing
        case unknown
    }

    static func nextVisibleChecks(current: Int, state: VerificationState) -> Int {
        switch state {
        case .parked: 0
        case .visible: current + 1
        case .missing, .unknown: current
        }
    }

    static func shouldFailOpen(visibleChecks: Int) -> Bool {
        visibleChecks >= 15
    }

    static func nextMissingChecks(current: Int, state: VerificationState) -> Int {
        switch state {
        case .missing: current + 1
        case .parked, .visible: 0
        case .unknown: current
        }
    }

    static func shouldDiscardStaleWindow(state: VerificationState, missingChecks: Int) -> Bool {
        state == .missing && missingChecks >= 5
    }

    static func shouldRetainRecoveryRecord(state: VerificationState, bounds: CGRect?, parkPoint: CGPoint) -> Bool {
        switch state {
        case .parked: return true
        case .visible, .missing: return false
        case .unknown:
            guard let bounds else { return true }
            return isAtParkPoint(CGPoint(x: bounds.minX, y: bounds.minY), parkPoint: parkPoint)
        }
    }

    static func shouldAdoptReplacementWindow(state: VerificationState, oldID: UInt32, newID: UInt32) -> Bool {
        state == .missing && oldID != 0 && newID != 0 && oldID != newID
    }

    static func cgWindowNumber(direct: UInt32?, frameMatches: [UInt32]) -> UInt32? {
        if let direct, direct != 0 { return direct }
        return frameMatches.count == 1 ? frameMatches.first : nil
    }

    static func cgWindowBoundsMatchAXWindow(
        windowBounds: CGRect, axWindowBounds: CGRect, tolerance: CGFloat = 2
    ) -> Bool {
        abs(windowBounds.minX - axWindowBounds.minX) <= tolerance &&
            abs(windowBounds.minY - axWindowBounds.minY) <= tolerance &&
            abs(windowBounds.width - axWindowBounds.width) <= tolerance &&
            abs(windowBounds.height - axWindowBounds.height) <= tolerance
    }

    /// Display names Pulau may hide: mirrored source apps that are not muted.
    /// Display-name-only identities (such as iPhone Mirroring apps) map to
    /// their cleaned display name, which matches the banner description;
    /// ambiguous or muted apps are excluded so their native banners stay
    /// visible.
    static func suppressedDisplayNames(
        for bundleIDs: [String],
        isEnabled: (String) -> Bool,
        displayName: (String) -> String
    ) -> Set<String> {
        Set(bundleIDs.filter(isEnabled).map(displayName))
    }

    /// What to do with one Notification Center window given the app names of
    /// the banners it hosts. `nil` app names (unreadable descriptions) always
    /// fail visible: unknown banners must not be hidden.
    enum WindowDecision: Equatable {
        case park    // hide off-screen (or keep hidden)
        case leave   // leave the native window alone
        case restore // move back to its recorded position
    }

    /// Identifier of the notification history list inside macOS 26's shared
    /// Notification Center window. It only appears while the panel is open;
    /// its rows reuse the banner subroles but are history, not live banners.
    static let notificationListIdentifier = "AXNotificationListItems"

    static func isNotificationListIdentifier(_ identifier: String) -> Bool {
        identifier == notificationListIdentifier
    }

    static func decide(
        appNames: [String], suppressedNames: Set<String>, isParked: Bool,
        notificationCenterOpen: Bool = false
    ) -> WindowDecision {
        // Never park while the user has Notification Center open: the shared
        // window is the panel itself, and its rows are history to be left alone.
        if notificationCenterOpen { return isParked ? .restore : .leave }
        guard !appNames.isEmpty else { return isParked ? .restore : .leave }
        let allMirrored = appNames.allSatisfy { matches($0, suppressed: suppressedNames) }
        if allMirrored { return .park }
        // A muted (or unknown) app shares the window: native banners win.
        return isParked ? .restore : .leave
    }
}

private struct PersistedBannerPosition: Codable {
    let windowNumber: UInt32?
    let x: Double
    let y: Double

    init(_ point: CGPoint, windowNumber: UInt32? = nil) {
        self.windowNumber = windowNumber
        x = point.x
        y = point.y
    }

    var point: CGPoint { CGPoint(x: x, y: y) }
}

private struct PersistedBannerRecovery: Codable {
    let processID: Int32
    let parkPoint: PersistedBannerPosition
    var originalPositions: [PersistedBannerPosition]
}

/// One parsed banner element: its app display name, a stable identity for
/// lifetime deduplication, and the notification payload when readable.
struct ParsedAccessibilityBanner {
    let appName: String
    let identity: String
    let notification: PulauNotification?
}

/// Deduplicates AX banner capture across sweeps at the banner-lifetime layer:
/// a banner that remains in the AX tree is emitted exactly once per observer
/// session, identities retire once their banner disappears so later distinct
/// notifications still emit, and a session reset re-emits banners observed by
/// a previous observer session. Independent of the notification queue's
/// short-window payload fingerprint.
struct AccessibilityBannerCaptureTracker {
    private(set) var emittedIdentities: Set<String> = []
    private var acceptedIdentities: Set<String> = []

    /// Offers the notifications of `banners` whose identity was not yet
    /// emitted this session to `mirroring` and records acceptance per banner.
    /// Returns how many of `banners` are currently accepted for mirroring: a
    /// banner counts only when its content is readable on this sweep and
    /// `mirroring` took the notification (identity resolved to one bundle
    /// ID, app not muted). A banner whose payload is unreadable on the
    /// current sweep counts as rejected even when an earlier sweep accepted
    /// its identity — its native host must fail visible while it cannot be
    /// captured — but lifetime dedup state is kept, so it is not replayed
    /// when it becomes readable again and its earlier acceptance applies
    /// once more. Rejection by `mirroring` is sticky for the banner's
    /// lifetime, so a rejected banner keeps its native host visible instead
    /// of being re-offered each sweep. Banners without readable content are
    /// not recorded, so they still emit once content appears.
    @discardableResult
    mutating func capture(
        _ banners: [ParsedAccessibilityBanner], mirroring: (PulauNotification) -> Bool
    ) -> Int {
        for banner in banners {
            guard let notification = banner.notification,
                  !emittedIdentities.contains(banner.identity) else { continue }
            emittedIdentities.insert(banner.identity)
            if mirroring(notification) { acceptedIdentities.insert(banner.identity) }
        }
        return banners.filter { banner in
            banner.notification != nil && acceptedIdentities.contains(banner.identity)
        }.count
    }

    /// Retires identities absent from the latest sweep (banner dismissed or
    /// torn down) so a later banner reusing an identity still emits.
    /// Retirement requires a complete sweep: when an AX window was
    /// unreadable, absence is unproven, and retiring would replay banners
    /// once the subtree becomes readable again.
    mutating func retireMissing(observedIdentities: Set<String>, sweepIsComplete: Bool) {
        guard sweepIsComplete else { return }
        emittedIdentities.formIntersection(observedIdentities)
        acceptedIdentities.formIntersection(observedIdentities)
    }

    mutating func reset() {
        emittedIdentities.removeAll()
        acceptedIdentities.removeAll()
    }
}

/// Hides macOS Notification Center banners for apps Pulau mirrors, so the
/// native banner and Pulau's notch banner don't both appear.
///
/// Adapted (much reduced) from NotificationNanny's AX approach. Requires
/// Accessibility permission; every failure path is fail-open — native banners
/// are left untouched whenever permission, Notification Center, or an AX call
/// is unavailable. Windows parked off-screen are restored when suppression
/// stops, the permission disappears, or the app terminates.
@MainActor
final class BannerSuppressor: ObservableObject {
    private static let processImageHandle = dlopen(nil, RTLD_LAZY)

    enum Status: Equatable {
        case off                 // suppression not running; native untouched
        case active              // parking mirrored banners
        case needsPermission     // Accessibility not granted; native untouched
        case unavailable(String) // AX/Notification Center failure; native untouched
    }

    @Published private(set) var status: Status = .off
    @Published private(set) var parkedCount = 0
    @Published private(set) var lastScanSummary = "Waiting for Notification Center scan."

    struct ParkedWindow {
        let element: AXUIElement
        let originalPosition: CGPoint
        let processID: pid_t
        var cgWindowNumber: CGWindowID
        var visibleChecks = 0
        var missingChecks = 0
    }

    private typealias CGWindowState = BannerSuppressionPolicy.VerificationState

    private static let logger = Logger(subsystem: "com.robby.Pulau", category: "BannerSuppressor")
    private static let recoveryDefaultsKey = "com.robby.Pulau.parkedNotificationWindows.v1"

    /// Off-screen parking spot in AX global coordinates (top-left origin).
    private static let parkPoint = CGPoint(x: 0, y: -9999)
    private static let maxConsecutiveAXFailures = 3

    private(set) var isActive = false
    private var suppressedAppNames: Set<String> = []
    /// Mirrors one captured banner; returns whether the notification was
    /// accepted for mirroring (resolved identity, not muted). A rejected
    /// banner must stay visible natively, so suppression may proceed only
    /// when every banner in a shared host was accepted.
    private var accessibilityCaptureHandler: ((PulauNotification) -> Bool)?
    private var bannerCaptureTracker = AccessibilityBannerCaptureTracker()
    private var ledger: [CFHashCode: ParkedWindow] = [:]
    private var recentParkMoves: [CFHashCode: Date] = [:]
    private var observer: NCBannerObserver?
    private var sweepTimer: Timer?
    private var consecutiveAXFailures = 0
    private var nextAXRetryDate = Date.distantPast
    private var axRetryDelay: TimeInterval = 2
    private var sweepScheduled = false
    private var lastLoggedScanSummary: String?
    private var lastScanLogDate = Date.distantPast
    private var recoveryAttemptedPID: pid_t?
    private var recoveryState: PersistedBannerRecovery?
    private var recoveryFailureLogged = false
    private var verificationFailed = false
    private var verificationRetryDate = Date.distantPast
    private var lastCorrelationFailureDate = Date.distantPast
    private var terminateToken: (any NSObjectProtocol)?

    /// Starts (or keeps) suppression for the given app display names.
    /// Called repeatedly as source/muted apps change.
    func activate(
        suppressedAppNames: Set<String>,
        onAccessibilityNotification: ((PulauNotification) -> Bool)? = nil
    ) {
        accessibilityCaptureHandler = onAccessibilityNotification
        if self.suppressedAppNames != suppressedAppNames {
            verificationFailed = false
            verificationRetryDate = .distantPast
            resetAXRetryBackoff()
        }
        self.suppressedAppNames = suppressedAppNames
        if verificationFailed {
            guard Date() >= verificationRetryDate else { return }
            verificationFailed = false
        }
        guard !isActive else { return }
        isActive = true
        installTerminateHandler()
        startSweepTimer()
        attachObserverIfNeeded()
    }

    /// Stops suppression and restores every parked window to its recorded
    /// position. Safe to call repeatedly.
    func deactivate() {
        isActive = false
        sweepTimer?.invalidate()
        sweepTimer = nil
        observer?.stop()
        accessibilityCaptureHandler = nil
        bannerCaptureTracker.reset()
        removeTerminateHandler()
        restoreAll()
        observer = nil
        recoveryAttemptedPID = nil
        verificationFailed = false
        verificationRetryDate = .distantPast
        resetAXRetryBackoff()
        status = ledger.isEmpty ? .off : .unavailable("Could not restore a native banner; recovery will retry next launch.")
    }

    // MARK: Attachment

    private func attachObserverIfNeeded() {
        guard isActive, observer?.isObserving != true else { return }
        guard AXIsProcessTrusted() else {
            Self.logger.error("Accessibility permission missing; native banners remain visible.")
            status = .needsPermission
            return
        }
        let candidate = NCBannerObserver()
        guard candidate.start(onEvent: { [weak self] element, notification in
            self?.handleAXEvent(element: element, notification: notification)
        }) else {
            let failure = candidate.lastStartFailure ?? "Notification Center is unavailable."
            Self.logger.error("Could not attach Notification Center AX observer: \(failure, privacy: .public)")
            status = .unavailable(failure)
            scheduleAXRetry()
            return // fail-open: native banners untouched
        }
        observer = candidate
        // A fresh observer session may re-observe banners still on screen
        // from the previous session; emit them again.
        bannerCaptureTracker.reset()
        Self.logger.info("Attached Notification Center AX observer to pid \(candidate.observedPid); registered events: \(candidate.registeredNotifications.joined(separator: ", "), privacy: .public).")
        status = .active
    }

    // MARK: Sweep

    private func startSweepTimer() {
        guard sweepTimer == nil else { return }
        sweepTimer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
    }

    /// Backstop for missed AX events, permission re-grants, and NC restarts.
    private func tick() {
        guard isActive else { return }
        if let observer, observer.isObserving, observer.currentNCProcessPid != observer.observedPid {
            observer.stop() // Notification Center restarted; re-attach below.
            self.observer = nil
            resetAXRetryBackoff()
        }
        guard Date() >= nextAXRetryDate else { return }
        attachObserverIfNeeded()
        guard observer?.isObserving == true else { return }
        sweep()
    }

    func handleAXEvent(element: AXUIElement, notification: String) {
        guard isActive else { return }
        Self.logger.info("Received Notification Center AX event: \(notification, privacy: .public)")
        resetAXRetryBackoff()
        let key = CFHash(element)
        if notification == kAXWindowMovedNotification as String,
           let movedAt = recentParkMoves[key],
           let current = position(of: element),
           BannerSuppressionPolicy.shouldIgnoreSelfMoveEcho(
               elapsed: Date().timeIntervalSince(movedAt), position: current, parkPoint: Self.parkPoint
           ) { return }
        if notification == kAXUIElementDestroyedNotification as String {
            // The system dismissed or tore down the window; nothing to restore.
            // AX destruction can precede CGWindowList retirement. Let stale-window
            // verification confirm disappearance before dropping recovery state.
            sweepSoon()
            return
        }
        sweepSoon()
    }

    private func sweepSoon() {
        guard !sweepScheduled else { return }
        sweepScheduled = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            defer { sweepScheduled = false }
            sweep()
            for delay in [30, 30, 40, 100, 200, 400, 700, 1_000] {
                try? await Task.sleep(for: .milliseconds(delay))
                guard isActive else { return }
                sweep()
            }
        }
    }

    private func sweep() {
        guard isActive else { return }
        guard AXIsProcessTrusted() else {
            handlePermissionLost()
            return
        }
        guard let ncApp = observer?.ncApp else { return }
        var value: CFTypeRef?
        let error = AXUIElementCopyAttributeValue(ncApp, kAXWindowsAttribute as CFString, &value)
        guard error == .success, let windows = value as? [AXUIElement] else {
            Self.logger.error("Could not read Notification Center AX windows (error \(error.rawValue)).")
            recordAXFailure(error)
            return
        }
        consecutiveAXFailures = 0
        resetAXRetryBackoff()
        recoverAbandonedWindows(in: windows)

        var seenKeys = Set<CFHashCode>()
        var bannerNames: [String] = []
        var observedBannerIdentities = Set<String>()
        var axShapes = Set<String>()
        var unreadableWindows = 0
        var notificationCenterOpen = false
        for window in windows {
            let key = CFHash(window)
            seenKeys.insert(key)
            if var record = ledger[key] {
                record.missingChecks = 0
                if let pid = observer?.observedPid, pid == record.processID,
                   let frame = frame(of: window),
                   let currentNumber = cgWindowNumber(for: window, pid: pid, axFrame: frame),
                   BannerSuppressionPolicy.shouldAdoptReplacementWindow(
                       state: cgWindowState(pid: pid, number: record.cgWindowNumber),
                       oldID: record.cgWindowNumber, newID: currentNumber
                   ) {
                    let oldNumber = record.cgWindowNumber
                    record.cgWindowNumber = currentNumber
                    record.visibleChecks = 0
                    recordRecoveryPosition(record.originalPosition, windowNumber: currentNumber)
                    removeRecoveryPosition(record.originalPosition, windowNumber: oldNumber, processID: record.processID)
                }
                ledger[key] = record
            }
            var windowShowsNotificationList = false
            let parsed = parsedBanners(
                in: window, shapes: &axShapes, notificationCenterOpen: &windowShowsNotificationList
            )
            // The panel tree includes unrelated deep subtrees that make the
            // banner parse return nil; the list marker still proves the panel
            // is open, so check it before treating the window as unreadable.
            if windowShowsNotificationList {
                notificationCenterOpen = true
                switch BannerSuppressionPolicy.decide(
                    appNames: [], suppressedNames: suppressedAppNames,
                    isParked: ledger[key] != nil, notificationCenterOpen: true
                ) {
                case .restore:
                    releaseParkedWindowForNotificationCenter(window: window, key: key)
                case .leave, .park:
                    break
                }
                continue
            }
            guard let banners = parsed else {
                unreadableWindows += 1
                if ledger[key] != nil { restore(window: window, key: key) }
                continue
            }
            guard !banners.isEmpty else { continue } // not a banner window
            banners.forEach { observedBannerIdentities.insert($0.identity) }
            let appNames = banners.map(\.appName)
            bannerNames.append(contentsOf: appNames)
            if let accessibilityCaptureHandler {
                let acceptedCount = bannerCaptureTracker.capture(banners, mirroring: accessibilityCaptureHandler)
                guard BannerSuppressionPolicy.canSuppressAccessibilityBanners(
                    capturedCount: acceptedCount,
                    bannerCount: banners.count
                ) else {
                    if ledger[key] != nil { restore(window: window, key: key) }
                    continue // rejected (unresolved, ambiguous, muted) or unreadable: leave host visible
                }
            }
            switch BannerSuppressionPolicy.decide(appNames: appNames, suppressedNames: suppressedAppNames, isParked: ledger[key] != nil) {
            case .park:
                ensureParked(window: window, key: key)
            case .restore:
                if ledger[key] != nil { restore(window: window, key: key) }
            case .leave:
                break
            }
        }
        let staleKeys = ledger.keys.filter { !seenKeys.contains($0) }
        for key in staleKeys {
            guard var record = ledger[key] else { continue }
            let state = cgWindowState(pid: observer?.observedPid ?? 0, number: record.cgWindowNumber)
            record.missingChecks = BannerSuppressionPolicy.nextMissingChecks(
                current: record.missingChecks, state: state
            )
            if BannerSuppressionPolicy.shouldDiscardStaleWindow(
                state: state, missingChecks: record.missingChecks
            ) {
                ledger.removeValue(forKey: key)
                recentParkMoves.removeValue(forKey: key)
                removeRecoveryPosition(record.originalPosition, windowNumber: record.cgWindowNumber, processID: record.processID)
            } else {
                ledger[key] = record
            }
        }
        let staleMoveKeys = recentParkMoves.keys.filter { ledger[$0] == nil }
        for key in staleMoveKeys { recentParkMoves.removeValue(forKey: key) }
        // Banners absent from this sweep were dismissed or torn down; retire
        // their identities so a later distinct banner can be captured again.
        // Retirement requires a complete sweep: an unreadable AX window
        // cannot prove its banners left the tree, and retiring then would
        // replay them once the subtree becomes readable again.
        bannerCaptureTracker.retireMissing(
            observedIdentities: observedBannerIdentities,
            sweepIsComplete: unreadableWindows == 0 && !notificationCenterOpen
        )
        parkedCount = ledger.count
        guard verifyParkedWindows(pid: observer?.observedPid ?? 0) else { return }
        let uniqueNames = Array(Set(bannerNames)).sorted()
        let unmatched = uniqueNames.filter { !BannerSuppressionPolicy.matches($0, suppressed: suppressedAppNames) }
        let labels = uniqueNames.prefix(4).joined(separator: ", ")
        let unmatchedLabels = unmatched.prefix(4).joined(separator: ", ")
        let shapeLabels = axShapes.sorted().prefix(16).joined(separator: ", ")
        let summary = "AX saw \(windows.count) windows; \(bannerNames.count) banners [\(labels)]" +
            (unmatched.isEmpty ? "" : "; unmatched: \(unmatchedLabels)") +
            (unreadableWindows == 0 ? "" : "; \(unreadableWindows) unreadable windows") +
            (notificationCenterOpen ? "; Notification Center open" : "") +
            "; AX roles/subroles: \(shapeLabels)"
        lastScanSummary = summary
        if summary != lastLoggedScanSummary || Date().timeIntervalSince(lastScanLogDate) >= 5 {
            Self.logger.info("AX scan: \(summary, privacy: .private); parked \(self.parkedCount)")
            lastLoggedScanSummary = summary
            lastScanLogDate = Date()
        }
    }

    private func recoverAbandonedWindows(in windows: [AXUIElement]) {
        guard let pid = observer?.observedPid, pid > 0, recoveryAttemptedPID != pid else { return }
        recoveryAttemptedPID = pid
        guard let data = UserDefaults.standard.data(forKey: Self.recoveryDefaultsKey) else { return }
        guard var saved = try? JSONDecoder().decode(PersistedBannerRecovery.self, from: data) else {
            Self.logger.error("Discarding unreadable parked-window recovery data.")
            UserDefaults.standard.removeObject(forKey: Self.recoveryDefaultsKey)
            return
        }
        guard saved.processID == pid else {
            Self.logger.info("Discarding parked-window recovery data for restarted Notification Center.")
            UserDefaults.standard.removeObject(forKey: Self.recoveryDefaultsKey)
            return
        }

        let uniqueRecordIndices = BannerSuppressionPolicy.firstRecoveryRecordIndices(
            windowNumbers: saved.originalPositions.map(\.windowNumber)
        )
        if uniqueRecordIndices.count != saved.originalPositions.count {
            saved.originalPositions = uniqueRecordIndices.map { saved.originalPositions[$0] }
            Self.logger.error("Discarding duplicate parked-window recovery entries by CGWindowID.")
        }

        struct Candidate {
            let window: AXUIElement
            let windowNumbers: [CGWindowID]
        }

        Self.logger.info("Recovering parked windows for Notification Center PID \(pid), AX windows \(windows.count), saved CGWindowIDs \(saved.originalPositions.compactMap(\.windowNumber).map(String.init).joined(separator: ","), privacy: .public).")
        var pending = saved.originalPositions.filter { position in
            guard let number = position.windowNumber else { return true }
            let state = cgWindowState(pid: pid, number: number, parkPoint: saved.parkPoint.point)
            return BannerSuppressionPolicy.shouldRetainRecoveryRecord(
                state: state, bounds: cgWindowBounds(pid: pid, number: number), parkPoint: saved.parkPoint.point
            )
        }
        var failed: [PersistedBannerPosition] = []
        var ambiguousCandidates: [Candidate] = []
        var processedWindowNumbers = Set<CGWindowID>()

        for window in windows {
            let current = position(of: window)
            let axFrame = frame(of: window)
            let numbers = cgWindowNumbers(for: window, pid: pid, axFrame: axFrame)
                .filter { cgWindowState(pid: pid, number: $0, parkPoint: saved.parkPoint.point) == .parked }
                .sorted()
            let role = stringAttribute(window, kAXRoleAttribute as String) ?? "?"
            let subrole = stringAttribute(window, kAXSubroleAttribute as String) ?? "-"
            let directNumber = directCGWindowNumber(for: window) ?? 0
            Self.logger.info("Recovery AX window role=\(role, privacy: .public), subrole=\(subrole, privacy: .public), position=\(current?.debugDescription ?? "unavailable", privacy: .public), frame=\(axFrame?.debugDescription ?? "unavailable", privacy: .public), direct CGWindowID=\(directNumber), parked CGWindowIDs=\(numbers.map(String.init).joined(separator: ","), privacy: .public).")
            guard !numbers.isEmpty else { continue }
            if numbers.count == 1, processedWindowNumbers.insert(numbers[0]).inserted {
                let state = cgWindowState(pid: pid, number: numbers[0], parkPoint: saved.parkPoint.point)
                let exactIndex = pending.firstIndex {
                    BannerSuppressionPolicy.shouldRecoverWindowByCGID(
                        savedPID: saved.processID, currentPID: pid, savedWindowNumber: $0.windowNumber,
                        currentWindowNumber: numbers[0], state: state
                    )
                }
                let legacyIndex = current.flatMap { position in
                    pending.firstIndex {
                        $0.windowNumber == nil && BannerSuppressionPolicy.shouldRecoverParkedWindow(
                            savedPID: saved.processID, currentPID: pid, savedWindowNumber: nil,
                            currentWindowNumber: numbers[0], position: position, parkPoint: saved.parkPoint.point
                        )
                    }
                }
                if let index = exactIndex ?? legacyIndex {
                    let original = pending.remove(at: index)
                    if moveTo(window: window, point: original.point) {
                        ledger.removeValue(forKey: CFHash(window))
                        Self.logger.info("Recovered abandoned Notification Center window by CGWindowID.")
                    } else {
                        failed.append(original)
                        if !recoveryFailureLogged {
                            Self.logger.error("Could not recover abandoned Notification Center window; will retry next launch.")
                            recoveryFailureLogged = true
                        }
                    }
                } else {
                    ambiguousCandidates.append(Candidate(window: window, windowNumbers: numbers))
                }
            } else if numbers.count > 1 {
                ambiguousCandidates.append(Candidate(window: window, windowNumbers: numbers))
            }
        }

        var processedGroups = Set<[CGWindowID]>()
        for candidate in ambiguousCandidates {
            let group = candidate.windowNumbers
            guard processedGroups.insert(group).inserted else { continue }
            let candidates = ambiguousCandidates.filter { $0.windowNumbers == group }
                .sorted { ($0.windowNumbers.first ?? .max) < ($1.windowNumbers.first ?? .max) }
            let positions = pending.filter { position in
                guard let number = position.windowNumber else { return group.count == 1 }
                return group.contains(number) && cgWindowState(pid: pid, number: number, parkPoint: saved.parkPoint.point) == .parked
            }.sorted {
                switch ($0.windowNumber, $1.windowNumber) {
                case let (lhs?, rhs?): lhs < rhs
                case (_?, nil): true
                case (nil, _?): false
                case (nil, nil): ($0.x, $0.y) < ($1.x, $1.y)
                }
            }
            let candidateNumbers = candidates.compactMap { $0.windowNumbers.first }
            guard BannerSuppressionPolicy.canRecoverParkedWindowGroup(
                candidateWindowNumbers: candidateNumbers, savedWindowNumbers: positions.map(\.windowNumber)
            ) else {
                continue
            }
            for (candidate, original) in zip(candidates, positions) {
                if moveTo(window: candidate.window, point: original.point) {
                    ledger.removeValue(forKey: CFHash(candidate.window))
                    Self.logger.info("Recovered ambiguous parked Notification Center window group by CGWindowID set.")
                } else {
                    failed.append(original)
                }
                if let index = pending.firstIndex(where: {
                    $0.windowNumber == original.windowNumber && abs($0.x - original.x) < 0.5 && abs($0.y - original.y) < 0.5
                }) {
                    pending.remove(at: index)
                }
            }
        }

        saved.originalPositions = failed + pending
        recoveryState = saved.originalPositions.isEmpty ? nil : saved
        saveRecoveryState()
    }

    private func recordRecoveryPosition(_ point: CGPoint, windowNumber: CGWindowID) {
        guard let pid = observer?.observedPid, pid > 0 else { return }
        if recoveryState?.processID != pid {
            recoveryState = PersistedBannerRecovery(
                processID: pid,
                parkPoint: PersistedBannerPosition(Self.parkPoint),
                originalPositions: []
            )
        }
        guard recoveryState?.originalPositions.contains(where: { $0.windowNumber == windowNumber }) != true else { return }
        recoveryState?.originalPositions.append(PersistedBannerPosition(point, windowNumber: windowNumber))
        saveRecoveryState()
    }

    private func removeRecoveryPosition(_ point: CGPoint, windowNumber: CGWindowID, processID: pid_t) {
        guard var saved = recoveryState, saved.processID == processID else { return }
        if let index = saved.originalPositions.firstIndex(where: {
            abs($0.x - point.x) < 0.5 && abs($0.y - point.y) < 0.5 &&
                ($0.windowNumber == nil || $0.windowNumber == windowNumber)
        }) {
            saved.originalPositions.remove(at: index)
        }
        recoveryState = saved.originalPositions.isEmpty ? nil : saved
        saveRecoveryState()
    }

    private func saveRecoveryState() {
        guard let recoveryState, !recoveryState.originalPositions.isEmpty else {
            UserDefaults.standard.removeObject(forKey: Self.recoveryDefaultsKey)
            return
        }
        do {
            UserDefaults.standard.set(try JSONEncoder().encode(recoveryState), forKey: Self.recoveryDefaultsKey)
        } catch {
            Self.logger.error("Could not persist parked-window recovery data: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Returns banner metadata from `window`; unreadable AX subtrees fail visible.
    private func parsedBanners(
        in element: AXUIElement, depth: Int = 0, shapes: inout Set<String>,
        notificationCenterOpen: inout Bool
    ) -> [ParsedAccessibilityBanner]? {
        let role = stringAttribute(element, kAXRoleAttribute as String) ?? "?"
        let subrole = stringAttribute(element, kAXSubroleAttribute as String) ?? "-"
        let identifier = stringAttribute(element, kAXIdentifierAttribute as String)
        if let identifier, BannerSuppressionPolicy.isNotificationListIdentifier(identifier) {
            notificationCenterOpen = true
            shapes.insert("\(role)/\(subrole):notification-list")
            return []
        }
        shapes.insert("\(role)/\(subrole)")
        if BannerSuppressionPolicy.isBannerSubrole(subrole) {
            let identifiedText = identifiedTextValues(in: element)
            guard let raw = stringAttribute(element, "AXAttributedDescription"),
                  let appName = BannerSuppressionPolicy.appName(
                    fromAttributedDescription: raw, title: identifiedText["title"]
                  ) else { return nil }
            let elementHash = CFHash(element)
            let notification = AccessibilityNotificationParser.parse(
                description: raw,
                identifiedText: identifiedText,
                staticText: staticTextValues(in: element),
                identifier: identifier,
                elementHash: elementHash
            )
            return [ParsedAccessibilityBanner(
                appName: appName,
                identity: AccessibilityNotificationParser.bannerIdentity(
                    identifier: identifier, elementHash: elementHash
                ),
                notification: notification
            )]
        }
        guard depth < 6 else { return nil }
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &value) == .success,
              let children = value as? [AXUIElement] else { return nil }
        var banners: [ParsedAccessibilityBanner] = []
        for child in children {
            if notificationCenterOpen { break }
            guard let childBanners = parsedBanners(
                in: child, depth: depth + 1, shapes: &shapes, notificationCenterOpen: &notificationCenterOpen
            ) else { return nil }
            banners.append(contentsOf: childBanners)
        }
        return banners
    }

    private func identifiedTextValues(in element: AXUIElement) -> [String: String] {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &value) == .success,
              let children = value as? [AXUIElement] else { return [:] }
        var values: [String: String] = [:]
        for child in children {
            guard let identifier = stringAttribute(child, kAXIdentifierAttribute as String),
                  ["title", "subtitle", "body"].contains(identifier),
                  let text = stringAttribute(child, kAXValueAttribute as String) else { continue }
            values[identifier] = text
        }
        return values
    }

    private func staticTextValues(in element: AXUIElement, depth: Int = 0) -> [String] {
        guard depth < 6 else { return [] }
        let role = stringAttribute(element, kAXRoleAttribute as String)
        if role == kAXStaticTextRole as String,
           let value = stringAttribute(element, kAXValueAttribute as String) {
            return [value]
        }
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &value) == .success,
              let children = value as? [AXUIElement] else { return [] }
        return children.flatMap { staticTextValues(in: $0, depth: depth + 1) }
    }

    // MARK: Park & restore

    private func ensureParked(window: AXUIElement, key: CFHashCode) {
        if ledger[key] != nil {
            // Re-park if Notification Center moved the host back; keep the
            // first recorded natural position as the restore target.
            if let position = position(of: window),
               !BannerSuppressionPolicy.isAtParkPoint(position, parkPoint: Self.parkPoint),
               !moveTo(window: window, point: Self.parkPoint) {
                recordAXFailure(.failure)
            }
            return
        }
        guard let processID = observer?.observedPid, processID > 0,
              let original = position(of: window),
              !BannerSuppressionPolicy.isAtParkPoint(original, parkPoint: Self.parkPoint),
              let frame = frame(of: window),
              let cgWindowNumber = cgWindowNumber(for: window, pid: processID, axFrame: frame) else {
            if Date().timeIntervalSince(lastCorrelationFailureDate) >= 5 {
                Self.logger.error("Could not uniquely correlate Notification Center AX window to a CGWindow; leaving banner visible.")
                lastCorrelationFailureDate = Date()
            }
            return
        }
        ledger[key] = ParkedWindow(element: window, originalPosition: original, processID: processID, cgWindowNumber: cgWindowNumber)
        recordRecoveryPosition(original, windowNumber: cgWindowNumber)
        guard moveTo(window: window, point: Self.parkPoint) else {
            // Failed or unverified moves must not strand the native banner.
            if moveTo(window: window, point: original) {
                ledger.removeValue(forKey: key)
                removeRecoveryPosition(original, windowNumber: cgWindowNumber, processID: processID)
            }
            parkedCount = ledger.count
            recordAXFailure(.failure)
            return
        }
        parkedCount = ledger.count
        let actual = position(of: window)?.debugDescription ?? "unavailable"
        Self.logger.info("Parked native banner window from \(original.debugDescription, privacy: .public); AX position now \(actual, privacy: .public).")
    }

    private func verifyParkedWindows(pid: pid_t) -> Bool {
        guard !ledger.isEmpty else { return true }
        for (key, var record) in Array(ledger) {
            let state = cgWindowState(pid: pid, number: record.cgWindowNumber)
            if record.visibleChecks == 0 {
                let bounds = cgWindowBounds(pid: pid, number: record.cgWindowNumber)?.debugDescription ?? "unavailable"
                Self.logger.info("CGWindow verification for \(record.cgWindowNumber): \(String(describing: state), privacy: .public); bounds \(bounds, privacy: .public).")
            }
            if state == .parked {
                record.visibleChecks = BannerSuppressionPolicy.nextVisibleChecks(
                    current: record.visibleChecks, state: .parked
                )
                ledger[key] = record
                continue
            }
            if state == .visible {
                _ = moveTo(window: record.element, point: Self.parkPoint)
            }
            record.visibleChecks = BannerSuppressionPolicy.nextVisibleChecks(
                current: record.visibleChecks, state: state
            )
            ledger[key] = record
            if BannerSuppressionPolicy.shouldFailOpen(visibleChecks: record.visibleChecks) {
                Self.logger.error("CG window remained visible after 15 re-park checks; restoring and retrying suppression.")
                failOpenAfterVerificationFailure()
                return false
            }
        }
        parkedCount = ledger.count
        return true
    }

    private func matchingCGWindowNumbers(pid: pid_t, axFrame: CGRect) -> [CGWindowID] {
        guard pid > 0, let windows = windowList(.optionAll) else { return [] }
        return windows.compactMap { window -> CGWindowID? in
            guard ownerPID(of: window) == pid,
                  let bounds = windowBounds(of: window),
                  BannerSuppressionPolicy.cgWindowBoundsMatchAXWindow(windowBounds: bounds, axWindowBounds: axFrame) else { return nil }
            return windowNumber(of: window)
        }
    }

    private func cgWindowNumber(for element: AXUIElement, pid: pid_t, axFrame: CGRect) -> CGWindowID? {
        cgWindowNumbers(for: element, pid: pid, axFrame: axFrame).first
    }

    private func cgWindowNumbers(for element: AXUIElement, pid: pid_t, axFrame: CGRect?) -> [CGWindowID] {
        let direct = directCGWindowNumber(for: element)
        let frameMatches = axFrame.map { matchingCGWindowNumbers(pid: pid, axFrame: $0) } ?? []
        guard let selected = BannerSuppressionPolicy.cgWindowNumber(direct: direct, frameMatches: frameMatches),
              windowList(.optionAll)?.contains(where: {
                  ownerPID(of: $0) == pid && windowNumber(of: $0) == selected
              }) == true else { return [] }
        return [selected]
    }

    private func directCGWindowNumber(for element: AXUIElement) -> CGWindowID? {
        guard let symbol = Self.processImageHandle.flatMap({ dlsym($0, "_AXUIElementGetWindow") }) else { return nil }
        let lookup = unsafeBitCast(symbol, to: AXWindowIDLookup.self)
        var number: CGWindowID = 0
        guard lookup(element, &number) == .success, number != 0 else { return nil }
        return number
    }

    private func cgWindowBounds(pid: pid_t, number: CGWindowID) -> CGRect? {
        guard let window = windowList(.optionAll)?.first(where: {
            ownerPID(of: $0) == pid && windowNumber(of: $0) == number
        }) else { return nil }
        return windowBounds(of: window)
    }

    private func cgWindowState(pid: pid_t, number: CGWindowID, parkPoint: CGPoint = CGPoint(x: 0, y: -9999)) -> CGWindowState {
        guard let all = windowList(.optionAll) else { return .unknown }
        guard let window = all.first(where: { ownerPID(of: $0) == pid && windowNumber(of: $0) == number }) else {
            return .missing
        }
        guard let onScreen = windowList(.optionOnScreenOnly), let bounds = windowBounds(of: window) else { return .unknown }
        if BannerSuppressionPolicy.isAtParkPoint(CGPoint(x: bounds.minX, y: bounds.minY), parkPoint: parkPoint) {
            return .parked
        }
        return onScreen.contains(where: { ownerPID(of: $0) == pid && windowNumber(of: $0) == number })
            ? .visible : .unknown
    }

    private func windowList(_ option: CGWindowListOption) -> [[String: Any]]? {
        CGWindowListCopyWindowInfo(option, kCGNullWindowID) as? [[String: Any]]
    }

    private func ownerPID(of window: [String: Any]) -> pid_t? {
        (window[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value
    }

    private func windowNumber(of window: [String: Any]) -> CGWindowID? {
        (window[kCGWindowNumber as String] as? NSNumber)?.uint32Value
    }

    private func windowBounds(of window: [String: Any]) -> CGRect? {
        guard let bounds = window[kCGWindowBounds as String] as? [String: Any],
              let x = (bounds["X"] as? NSNumber)?.doubleValue,
              let y = (bounds["Y"] as? NSNumber)?.doubleValue,
              let width = (bounds["Width"] as? NSNumber)?.doubleValue,
              let height = (bounds["Height"] as? NSNumber)?.doubleValue,
              width > 0, height > 0 else { return nil }
        return CGRect(x: x, y: y, width: width, height: height)
    }

    private func failOpenAfterVerificationFailure() {
        lastScanSummary = "Verification failed; native banners are visible while suppression retries."
        restoreAll()
        isActive = false
        sweepTimer?.invalidate()
        sweepTimer = nil
        observer?.stop()
        observer = nil
        removeTerminateHandler()
        verificationFailed = true
        verificationRetryDate = Date().addingTimeInterval(5)
        status = .unavailable(ledger.isEmpty
            ? "Could not verify the native banner was hidden; suppression was stopped."
            : "Could not restore a native banner; recovery will retry next launch.")
    }

    private func restore(window: AXUIElement, key: CFHashCode) {
        guard let record = ledger[key] else { return }
        guard moveTo(window: window, point: record.originalPosition) else {
            Self.logger.error("Could not restore native banner; keeping recovery record.")
            return
        }
        forgetParkedWindow(key: key, record: record)
    }

    /// Lets the shared Notification Center window stay on screen while the
    /// panel is open. The system usually brings the window back on screen
    /// itself as the panel opens; if it is still parked, move it to the
    /// recorded position. Either way, drop suppression state so the panel is
    /// never re-parked while the user is looking at it.
    private func releaseParkedWindowForNotificationCenter(window: AXUIElement, key: CFHashCode) {
        guard let record = ledger[key] else { return }
        if let current = position(of: window),
           !BannerSuppressionPolicy.isAtParkPoint(current, parkPoint: Self.parkPoint) {
            forgetParkedWindow(key: key, record: record)
            return
        }
        guard moveTo(window: window, point: record.originalPosition) else {
            Self.logger.error("Could not restore native banner for open Notification Center; will retry.")
            return
        }
        forgetParkedWindow(key: key, record: record)
    }

    private func forgetParkedWindow(key: CFHashCode, record: ParkedWindow) {
        ledger.removeValue(forKey: key)
        recentParkMoves.removeValue(forKey: key)
        removeRecoveryPosition(record.originalPosition, windowNumber: record.cgWindowNumber, processID: record.processID)
        parkedCount = ledger.count
    }

    private func restoreAll() {
        for (key, record) in Array(ledger) {
            guard moveTo(window: record.element, point: record.originalPosition) else {
                Self.logger.error("Could not restore native banner during shutdown; keeping recovery record.")
                continue
            }
            ledger.removeValue(forKey: key)
            recentParkMoves.removeValue(forKey: key)
            removeRecoveryPosition(record.originalPosition, windowNumber: record.cgWindowNumber, processID: record.processID)
        }
        parkedCount = ledger.count
    }

    @discardableResult
    private func moveTo(window: AXUIElement, point: CGPoint) -> Bool {
        var target = point
        guard let value = AXValueCreate(.cgPoint, &target),
              AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, value) == .success,
              let actual = position(of: window) else { return false }
        let matchesTarget = abs(actual.x - point.x) <= 1 && abs(actual.y - point.y) <= 1
        if matchesTarget, BannerSuppressionPolicy.isAtParkPoint(point, parkPoint: Self.parkPoint) {
            recentParkMoves[CFHash(window)] = Date()
        }
        return matchesTarget
    }

    // MARK: Failure handling

    private func recordAXFailure(_ error: AXError) {
        guard error != .success else { return }
        consecutiveAXFailures += 1
        Self.logger.error("Notification Center AX call failed: \(error.rawValue); consecutive failures \(self.consecutiveAXFailures).")
        if consecutiveAXFailures >= Self.maxConsecutiveAXFailures {
            handlePermissionLost()
            scheduleAXRetry()
        }
    }

    /// Permission revoked or AX broken: show native banners again and stop
    /// suppressing. `isActive` stays true so a re-granted permission is picked
    /// up by the next tick.
    private func handlePermissionLost() {
        guard isActive else { return }
        restoreAll()
        observer?.stop()
        observer = nil
        consecutiveAXFailures = 0
        if !ledger.isEmpty {
            status = .unavailable("Could not restore native banners; recovery will retry next launch.")
        } else {
            status = AXIsProcessTrusted()
                ? .unavailable("Accessibility reads failed; native banners were restored.")
                : .needsPermission
        }
    }

    private func scheduleAXRetry() {
        nextAXRetryDate = Date().addingTimeInterval(axRetryDelay)
        axRetryDelay = BannerSuppressionPolicy.nextAXRetryDelay(current: axRetryDelay)
    }

    private func resetAXRetryBackoff() {
        nextAXRetryDate = .distantPast
        axRetryDelay = 2
    }

    // MARK: Attributes

    private func stringAttribute(_ element: AXUIElement, _ name: String) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success,
              let value else { return nil }
        return BannerSuppressionPolicy.string(fromAXValue: value)
    }

    private func frame(of element: AXUIElement) -> CGRect? {
        guard let origin = position(of: element) else { return nil }
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXSizeAttribute as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        var size = CGSize.zero
        guard AXValueGetValue(value as! AXValue, .cgSize, &size), size.width > 0, size.height > 0 else { return nil }
        return CGRect(origin: origin, size: size)
    }

    private func position(of element: AXUIElement) -> CGPoint? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXPositionAttribute as CFString, &value) == .success,
              let ref = value, CFGetTypeID(ref) == AXValueGetTypeID() else { return nil }
        var point = CGPoint.zero
        AXValueGetValue(ref as! AXValue, .cgPoint, &point)
        return point
    }

    // MARK: Termination & permission helpers

    private func installTerminateHandler() {
        guard terminateToken == nil else { return }
        terminateToken = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.restoreAll() }
        }
    }

    private func removeTerminateHandler() {
        if let terminateToken { NotificationCenter.default.removeObserver(terminateToken) }
        terminateToken = nil
    }

    /// Shows the system's "Pulau would like to control this computer" prompt.
    static func promptForAccessibilityPermission() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue(): true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }

    static func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }
}

/// Owns the AXObserver subscription to Notification Center layout/destroyed
/// events. Failure to start always means suppression stays off (fail-open).
@MainActor
final class NCBannerObserver {
    private(set) var isObserving = false
    private(set) var observedPid: pid_t = 0
    private(set) var ncApp: AXUIElement?
    private(set) var lastStartFailure: String?
    private var observer: AXObserver?
    private var onEvent: ((AXUIElement, String) -> Void)?
    private(set) var registeredNotifications: [String] = []

    private static let logger = Logger(subsystem: "com.robby.Pulau", category: "BannerSuppressor")

    private static let messagingTimeout: Float = 1

    var currentNCProcessPid: pid_t { Self.findNotificationCenterPid() }

    func start(onEvent: @escaping (AXUIElement, String) -> Void) -> Bool {
        stop()
        self.onEvent = onEvent
        lastStartFailure = nil

        guard AXIsProcessTrusted() else {
            lastStartFailure = "Accessibility permission not granted"
            return false
        }
        let pid = Self.findNotificationCenterPid()
        guard pid > 0 else {
            lastStartFailure = "Notification Center isn't running"
            return false
        }
        // Bound every AX wait so an unresponsive Notification Center cannot
        // stall the main thread.
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, Self.messagingTimeout)

        var newObserver: AXObserver?
        let created = AXObserverCreate(pid, bannerObserverCallback, &newObserver)
        guard created == .success, let newObserver else {
            lastStartFailure = "Accessibility observer failed (\(created.rawValue))"
            return false
        }

        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        // macOS 26: banner arrivals surface as layout changes on the shared
        // host; destroyed events retire dismissed windows from the ledger.
        // A missed event only delays hiding — the sweep timer backstops.
        let watched = [
            kAXLayoutChangedNotification,
            kAXUIElementDestroyedNotification,
            kAXWindowCreatedNotification,
            kAXWindowMovedNotification,
            kAXMainWindowChangedNotification,
            kAXFocusedWindowChangedNotification,
        ]
        registeredNotifications = []
        for name in watched {
            let result = AXObserverAddNotification(newObserver, app, name as CFString, selfPtr)
            if result == .success {
                registeredNotifications.append(name as String)
            } else {
                Self.logger.error("AX observer registration failed for \(name, privacy: .public) (error \(result.rawValue)).")
            }
        }
        if registeredNotifications.isEmpty {
            Self.logger.error("No Notification Center AX events registered; using polling fallback only.")
        }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(newObserver), .defaultMode)

        observer = newObserver
        ncApp = app
        observedPid = pid
        isObserving = true
        return true
    }

    func dispatchAXEvent(element: AXUIElement, notification: String) {
        onEvent?(element, notification)
    }

    func stop() {
        if let observer {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .defaultMode)
        }
        observer = nil
        ncApp = nil
        observedPid = 0
        registeredNotifications = []
        isObserving = false
        onEvent = nil
    }

    /// Finds Notification Center by bundle ID, then by window owner name.
    private static func findNotificationCenterPid() -> pid_t {
        if let app = NSRunningApplication
            .runningApplications(withBundleIdentifier: "com.apple.notificationcenterui").first {
            return app.processIdentifier
        }
        let windows = CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as NSArray? as? [[String: Any]] ?? []
        for info in windows {
            guard let ownerName = info[kCGWindowOwnerName as String] as? String,
                  ownerName.localizedCaseInsensitiveContains("notification"),
                  let pid = info[kCGWindowOwnerPID as String] as? Int32 else { continue }
            return pid
        }
        return 0
    }
}

/// AXObserver callback. AX observer sources run on the main run loop, so the
/// MainActor isolation assumption holds; no Sendable value crosses a Task here.
private func bannerObserverCallback(
    observer: AXObserver, element: AXUIElement, notification: CFString, refcon: UnsafeMutableRawPointer?
) {
    guard let refcon else { return }
    let bannerObserver = Unmanaged<NCBannerObserver>.fromOpaque(refcon).takeUnretainedValue()
    let name = notification as String
    MainActor.assumeIsolated {
        bannerObserver.dispatchAXEvent(element: element, notification: name)
    }
}
