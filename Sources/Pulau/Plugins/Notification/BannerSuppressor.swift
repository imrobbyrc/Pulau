import AppKit
@preconcurrency import ApplicationServices
import Combine
import CoreGraphics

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
    static func appName(fromAttributedDescription raw: String) -> String? {
        let cleaned = cleanName(raw)
        guard let range = cleaned.range(of: ", ") else { return cleaned.isEmpty ? nil : cleaned }
        let name = cleanName(String(cleaned[..<range.lowerBound]))
        return name.isEmpty ? nil : name
    }

    static func matches(_ appName: String, suppressed: Set<String>) -> Bool {
        let key = cleanName(appName).lowercased()
        guard !key.isEmpty else { return false }
        return suppressed.contains { $0.lowercased() == key }
    }

    /// Display names Pulau may hide: mirrored source apps that are not muted.
    /// Names that cannot be resolved are still included; they simply never
    /// match a banner description, so those apps fail visible.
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

    static func decide(appNames: [String], suppressedNames: Set<String>, isParked: Bool) -> WindowDecision {
        guard !appNames.isEmpty else { return isParked ? .restore : .leave }
        let allMirrored = appNames.allSatisfy { matches($0, suppressed: suppressedNames) }
        if allMirrored { return .park }
        // A muted (or unknown) app shares the window: native banners win.
        return isParked ? .restore : .leave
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
    enum Status: Equatable {
        case off                 // suppression not running; native untouched
        case active              // parking mirrored banners
        case needsPermission     // Accessibility not granted; native untouched
        case unavailable(String) // AX/Notification Center failure; native untouched
    }

    @Published private(set) var status: Status = .off
    @Published private(set) var parkedCount = 0

    struct ParkedWindow {
        let element: AXUIElement
        let originalPosition: CGPoint
    }

    /// Off-screen parking spot in AX global coordinates (top-left origin).
    private static let parkPoint = CGPoint(x: -9999, y: 0)
    private static let maxConsecutiveAXFailures = 3

    private(set) var isActive = false
    private var suppressedAppNames: Set<String> = []
    private var ledger: [CFHashCode: ParkedWindow] = [:]
    private var observer: NCBannerObserver?
    private var sweepTimer: Timer?
    private var consecutiveAXFailures = 0
    private var sweepScheduled = false
    private var terminateToken: (any NSObjectProtocol)?

    /// Starts (or keeps) suppression for the given app display names.
    /// Called repeatedly as source/muted apps change.
    func activate(suppressedAppNames: Set<String>) {
        self.suppressedAppNames = suppressedAppNames
        guard !isActive else { return }
        isActive = true
        installTerminateHandler()
        startSweepTimer()
        attachObserverIfNeeded()
    }

    /// Stops suppression and restores every parked window to its recorded
    /// position. Safe to call repeatedly.
    func deactivate() {
        guard isActive else { return }
        isActive = false
        sweepTimer?.invalidate()
        sweepTimer = nil
        observer?.stop()
        observer = nil
        removeTerminateHandler()
        restoreAll()
        status = .off
    }

    // MARK: Attachment

    private func attachObserverIfNeeded() {
        guard isActive, observer?.isObserving != true else { return }
        guard AXIsProcessTrusted() else {
            status = .needsPermission
            return
        }
        let candidate = NCBannerObserver()
        guard candidate.start(onEvent: { [weak self] element, notification in
            self?.handleAXEvent(element: element, notification: notification)
        }) else {
            status = .unavailable(candidate.lastStartFailure ?? "Notification Center is unavailable.")
            return // fail-open: native banners untouched
        }
        observer = candidate
        status = .active
    }

    // MARK: Sweep

    private func startSweepTimer() {
        guard sweepTimer == nil else { return }
        sweepTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
    }

    /// Backstop for missed AX events, permission re-grants, and NC restarts.
    private func tick() {
        guard isActive else { return }
        if let observer, observer.isObserving, observer.currentNCProcessPid != observer.observedPid {
            observer.stop() // Notification Center restarted; re-attach below.
            self.observer = nil
        }
        attachObserverIfNeeded()
        guard observer?.isObserving == true else { return }
        sweep()
    }

    func handleAXEvent(element: AXUIElement, notification: String) {
        guard isActive else { return }
        if notification == kAXUIElementDestroyedNotification as String {
            // The system dismissed or tore down the window; nothing to restore.
            if ledger.removeValue(forKey: CFHash(element)) != nil { parkedCount = ledger.count }
            return
        }
        sweepSoon()
    }

    private func sweepSoon() {
        guard !sweepScheduled else { return }
        sweepScheduled = true
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(50))
            guard let self else { return }
            sweepScheduled = false
            guard isActive else { return }
            sweep()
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
            recordAXFailure(error)
            return
        }
        consecutiveAXFailures = 0

        var seenKeys = Set<CFHashCode>()
        for window in windows {
            let key = CFHash(window)
            seenKeys.insert(key)
            guard let appNames = bannerAppNames(in: window) else {
                if ledger[key] != nil { restore(window: window, key: key) }
                continue
            }
            guard !appNames.isEmpty else { continue } // not a banner window
            switch BannerSuppressionPolicy.decide(appNames: appNames, suppressedNames: suppressedAppNames, isParked: ledger[key] != nil) {
            case .park:
                ensureParked(window: window, key: key)
            case .restore:
                if ledger[key] != nil { restore(window: window, key: key) }
            case .leave:
                break
            }
        }
        for key in ledger.keys where !seenKeys.contains(key) {
            ledger.removeValue(forKey: key) // window gone; nothing to restore
        }
        parkedCount = ledger.count
    }

    /// Returns the app names of the banners hosted in `window`.
    /// `nil` means banners exist but at least one description is unreadable
    /// (fail visible); `[]` means the window hosts no banners.
    private func bannerAppNames(in element: AXUIElement, depth: Int = 0) -> [String]? {
        if let subrole = stringAttribute(element, kAXSubroleAttribute as String),
           BannerSuppressionPolicy.isBannerSubrole(subrole) {
            guard let raw = stringAttribute(element, "AXAttributedDescription"),
                  let name = BannerSuppressionPolicy.appName(fromAttributedDescription: raw) else { return nil }
            return [name] // banners do not nest
        }
        guard depth < 6 else { return [] }
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &value) == .success,
              let children = value as? [AXUIElement] else { return [] }
        var names: [String] = []
        for child in children {
            guard let childNames = bannerAppNames(in: child, depth: depth + 1) else { return nil }
            names.append(contentsOf: childNames)
        }
        return names
    }

    // MARK: Park & restore

    private func ensureParked(window: AXUIElement, key: CFHashCode) {
        if let record = ledger[key] {
            // Re-park if Notification Center moved the host back; keep the
            // first recorded natural position as the restore target.
            if let position = position(of: window), position.x > Self.parkPoint.x + 1000 {
                moveTo(window: window, point: Self.parkPoint)
                _ = record // original position retained
            }
            return
        }
        guard let original = position(of: window), original.x > Self.parkPoint.x + 1000 else { return }
        guard moveTo(window: window, point: Self.parkPoint) else {
            // Cannot hide this window: make sure nothing half-parked lingers.
            recordAXFailure(.failure)
            return
        }
        ledger[key] = ParkedWindow(element: window, originalPosition: original)
        parkedCount = ledger.count
    }

    private func restore(window: AXUIElement, key: CFHashCode) {
        guard let record = ledger.removeValue(forKey: key) else { return }
        moveTo(window: window, point: record.originalPosition) // best effort
        parkedCount = ledger.count
    }

    private func restoreAll() {
        for record in ledger.values {
            moveTo(window: record.element, point: record.originalPosition) // best effort
        }
        ledger.removeAll()
        parkedCount = 0
    }

    @discardableResult
    private func moveTo(window: AXUIElement, point: CGPoint) -> Bool {
        var target = point
        guard let value = AXValueCreate(.cgPoint, &target) else { return false }
        return AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, value) == .success
    }

    // MARK: Failure handling

    private func recordAXFailure(_ error: AXError) {
        guard error != .success else { return }
        consecutiveAXFailures += 1
        if consecutiveAXFailures >= Self.maxConsecutiveAXFailures { handlePermissionLost() }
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
        status = AXIsProcessTrusted()
            ? .unavailable("Accessibility reads failed; native banners were restored.")
            : .needsPermission
    }

    // MARK: Attributes

    private func stringAttribute(_ element: AXUIElement, _ name: String) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success,
              let string = value as? String else { return nil }
        return string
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
        AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), Self.messagingTimeout)
        let app = AXUIElementCreateApplication(pid)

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
        let watched = [kAXLayoutChangedNotification, kAXUIElementDestroyedNotification]
        for name in watched {
            AXObserverAddNotification(newObserver, app, name as CFString, selfPtr)
        }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(newObserver), .defaultMode)

        observer = newObserver
        ncApp = app
        observedPid = pid
        isObserving = true
        return true
    }

    func stop() {
        if let observer {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .defaultMode)
        }
        observer = nil
        ncApp = nil
        observedPid = 0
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
    let suppressor = Unmanaged<BannerSuppressor>.fromOpaque(refcon).takeUnretainedValue()
    let name = notification as String
    MainActor.assumeIsolated {
        suppressor.handleAXEvent(element: element, notification: name)
    }
}
