import AppKit
import Combine
import SwiftUI

@MainActor
final class NotificationWatcher: ObservableObject {
    @Published private(set) var isListening = false
    @Published private(set) var status = "Off"
    @Published private(set) var sourceApps: [String] = []
    @Published private(set) var mutedNotificationApps: Set<String> = []

    private let capture = NotificationCapture()
    /// Hides native NC banners for mirrored apps so they don't double up with
    /// Pulau's notch banner. Fail-open: untouched without Accessibility access.
    let suppressor = BannerSuppressor()
    private let preferences: IslandPreferences
    private let quotaThresholds: QuotaThresholdTracker
    private let defaults: UserDefaults
    private var appFilter = NotificationAppFilter()
    private var notificationQueue = PulauNotificationQueue()
    private var appNameCache: [String: String] = [:]
    private var activeQuotaAlert: QuotaAlert?
    private var noteSubscription: AnyCancellable?
    private var timer: Timer?
    private var captureStartTask: Task<Void, Never>?
    private var isPolling = false
    let presenter = BannerPresenter()  // internal for the --e2e-hover test hook
    private var panel: NSPanel?
    private var dismissTask: Task<Void, Never>?
    private var hoverTask: Task<Void, Never>?
    private var rexSubscription: AnyCancellable?
    private var rexEventSubscription: AnyCancellable?
    private var globalMonitor: Any?
    private var localMonitor: Any?
    private let glm: GLMUsageStore
    private let codex: CodexUsageStore
    private let rex: RexAgentStore
    @Published private(set) var sleepPreventing = false
    let sleepGuard: SleepGuard
    private var sleepSubscription: AnyCancellable?
    private var pointerInside = false
    private var notchWidth: CGFloat = 185

    /// Active island look; persisted so the choice survives relaunch.
    /// Published so the menu checkmark follows immediately.
    @Published var look: IslandLook {
        didSet {
            presenter.look = look
            preferences.look = look
        }
    }
    @Published var expandPreference: ExpandPreference {
        didSet {
            presenter.expandPreference = expandPreference
            preferences.expandPreference = expandPreference
            updatePointer()
        }
    }
    // Debug: swap the island for an unconditional red rect to isolate
    // panel+hosting rendering from view logic.
    private let plainRect = ProcessInfo.processInfo.arguments.contains("--plain")

    init(glm: GLMUsageStore, codex: CodexUsageStore, rex: RexAgentStore, defaults: UserDefaults = .standard) {
        self.glm = glm
        self.codex = codex
        self.rex = rex
        self.defaults = defaults
        let sources = (defaults.stringArray(forKey: "notificationSourceApps") ?? []).filter { !$0.isEmpty }.sorted()
        let mutedApps = Set(defaults.stringArray(forKey: "mutedNotificationApps") ?? [])
        sourceApps = sources
        mutedNotificationApps = mutedApps
        appFilter = NotificationAppFilter(mutedBundleIDs: mutedApps)
        let preferences = IslandPreferences(defaults: defaults)
        self.preferences = preferences
        self.quotaThresholds = QuotaThresholdTracker(defaults: defaults)
        self.sleepGuard = SleepGuard(preferences: AgentAwakePreferences(defaults: defaults))
        self.look = preferences.look
        self.expandPreference = preferences.expandPreference
        sleepSubscription = sleepGuard.$preventingSleep.sink { [weak self] in self?.sleepPreventing = $0 }
        noteSubscription = presenter.$note.dropFirst().sink { [weak self] note in
            guard note == nil else { return }
            DispatchQueue.main.async { self?.presentNextNotificationIfIdle() }
        }
        presenter.onAgentActionPreempt = { [weak self] in self?.queueCurrentNotificationForAgentAction() }
        presenter.look = look
        presenter.expandPreference = expandPreference
        glm.onQuotaUpdate = { [weak self] in self?.receiveQuota($0, provider: .glm) }
        codex.onQuotaUpdate = { [weak self] in self?.receiveQuota($0, provider: .codex) }
        glm.onCredentialsChanged = { [weak self] in self?.quotaThresholds.reset(.glm) }
        codex.onCredentialsChanged = { [weak self] in self?.quotaThresholds.reset(.codex) }
        rexSubscription = rex.$snapshot.sink { [weak self] snapshot in
            self?.presenter.updateAgentActivity(snapshot)
            self?.sleepGuard.update(snapshot: snapshot)
        }
        rexEventSubscription = rex.$activityEvent.compactMap { $0 }.sink { [weak self] event in
            self?.presenter.updateAgentActivity(event: event)
        }
        if preferences.notificationsEnabled { start() }
        DispatchQueue.main.async { [weak self] in self?.showIsland() }
        // Debug affordance: run the binary with --test-banner to flash a
        // banner and quit, so capture can be checked without UI scripting.
        if ProcessInfo.processInfo.arguments.contains("--test-banner") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { self.showTestBanner() }
            DispatchQueue.main.asyncAfter(deadline: .now() + 9) { NSApplication.shared.terminate(nil) }
        }
        // Renders the banner view to /tmp/pulau_banner.png without needing
        // Screen Recording permission, to prove what the hosting view draws.
        if ProcessInfo.processInfo.arguments.contains("--snapshot-banner") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { self.showTestBanner() }
            DispatchQueue.main.asyncAfter(deadline: .now() + 3.5) { self.snapshotAndQuit() }
        }
    }

    private func snapshotAndQuit() {
        defer { NSApplication.shared.terminate(nil) }
        guard let view = panel?.contentView else { NSLog("SNAPSHOT no contentView"); return }
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { NSLog("SNAPSHOT no rep"); return }
        view.cacheDisplay(in: view.bounds, to: rep)
        if let bytes = rep.bitmapData {
            let bpr = rep.bytesPerRow, spp = rep.samplesPerPixel
            var transparent = 0, partial = 0, opaque = 0, total = 0
            let alphaIndex = spp - 1
            let width = rep.pixelsWide
            let height = rep.pixelsHigh
            for y in stride(from: 0, to: height, by: 4) {
                for x in stride(from: 0, to: width, by: 4) {
                    let offset = y * bpr + x * spp + alphaIndex
                    let alpha = bytes[offset]
                    total += 1
                    if alpha == 0 { transparent += 1 } else if alpha == 255 { opaque += 1 } else { partial += 1 }
                }
            }
            NSLog("SNAPSHOT alpha total=\(total) transparent=\(transparent) partial=\(partial) opaque=\(opaque)")
        }
        guard let data = rep.representation(using: .png, properties: [:]) else { NSLog("SNAPSHOT encode failed"); return }
        try? data.write(to: URL(fileURLWithPath: "/tmp/pulau_banner.png"))
        NSLog("SNAPSHOT written bytes=\(data.count) bounds=\(view.bounds)")
    }


    func start() {
        guard !isListening else { return }
        preferences.notificationsEnabled = true
        isListening = true
        applySuppressionNames()
        captureStartTask = Task { @MainActor [weak self] in
            guard let self else { return }
            await capture.start()
            guard isListening, !Task.isCancelled else { return }
            await poll()
            guard isListening, !Task.isCancelled else { return }
            timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
                Task { @MainActor in await self?.poll() }
            }
        }
    }

    func stop() {
        preferences.notificationsEnabled = false
        isListening = false
        // Restores any native banners parked off-screen before capture ended.
        suppressor.deactivate()
        timer?.invalidate()
        timer = nil
        captureStartTask?.cancel()
        captureStartTask = nil
        Task { await capture.stop() }
        status = "Off"
    }

    func showTestBanner() {
        enqueueNotification(PulauNotification(app: "Pulau", title: "Test notification", body: "Pulau banner is working."))
    }

    func showTestQuotaAlert() {
        enqueueQuotaAlert(QuotaAlert(provider: .glm, remaining: 30))
    }

    private func receiveQuota(_ remaining: Double, provider: QuotaThresholdTracker.Provider) {
        guard quotaThresholds.crossedThreshold(for: provider, remaining: remaining) != nil else { return }
        enqueueQuotaAlert(QuotaAlert(provider: provider, remaining: Int(ceil(remaining))))
    }

    private func enqueueQuotaAlert(_ alert: QuotaAlert) {
        let name = alert.provider == .glm ? "GLM" : "Codex"
        let note = PulauNotification(app: name, title: "5h limit: \(alert.remaining)% left", body: "")
        enqueueNotification(note, priority: .alert, quotaAlert: alert, recordsSourceApp: false)
    }

    func isNotificationAppEnabled(_ bundleID: String) -> Bool {
        appFilter.isEnabled(for: bundleID)
    }

    func setNotificationAppEnabled(_ enabled: Bool, for bundleID: String) {
        appFilter.setEnabled(enabled, for: bundleID)
        mutedNotificationApps = appFilter.mutedBundleIDs
        defaults.set(mutedNotificationApps.sorted(), forKey: "mutedNotificationApps")
        applySuppressionNames()
        guard !enabled else { return }

        notificationQueue.removePending(from: bundleID)
        if presenter.note?.app == bundleID && activeQuotaAlert == nil {
            dismissTask?.cancel()
            presenter.clear()
            updatePointer()
        }
    }

    func displayName(for bundleID: String) -> String {
        if let cached = appNameCache[bundleID] { return cached }
        guard let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID),
              let bundle = Bundle(url: appURL) else { return bundleID }
        let name = bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String
            ?? bundle.object(forInfoDictionaryKey: "CFBundleName") as? String
            ?? bundleID
        appNameCache[bundleID] = name
        return name
    }

    private func poll() async {
        guard isListening, !isPolling else { return }
        isPolling = true
        defer { isPolling = false }
        let notifications = await capture.poll()
        guard isListening else { return }
        notifications.forEach { enqueueNotification($0) }
        status = await capture.status
        updateSuppressionForCaptureHealth()
    }

    /// Only hide native banners while capture actually works. Without Full
    /// Disk Access Pulau mirrors nothing, so hiding the native banner would
    /// leave the user with no banner at all — fail visible instead.
    private func updateSuppressionForCaptureHealth() {
        if status == "Listening for new notifications" {
            applySuppressionNames()
        } else {
            suppressor.deactivate()
        }
    }

    private func applySuppressionNames() {
        guard isListening else { suppressor.deactivate(); return }
        suppressor.activate(suppressedAppNames: BannerSuppressionPolicy.suppressedDisplayNames(
            for: sourceApps,
            isEnabled: { appFilter.isEnabled(for: $0) },
            displayName: { displayName(for: $0) }
        ))
    }

    private func showIsland() {
        guard panel == nil else { return }
        let width: CGFloat = 440
        let screen = NSScreen.main
        let height = min(490, max(190, (screen?.visibleFrame.height ?? 530) - 40))
        let notchWidth: CGFloat
        if let left = screen?.auxiliaryTopLeftArea, let right = screen?.auxiliaryTopRightArea,
           right.minX > left.maxX, right.minX - left.maxX < width {
            notchWidth = right.minX - left.maxX
        } else {
            notchWidth = 185
        }
        self.notchWidth = notchWidth
        let panel = makePanel(width: width, height: height)
        self.panel = panel
        let controller = NSHostingController(rootView: plainRect
            ? AnyView(Rectangle().fill(.red).frame(width: 440, height: 160))
            : AnyView(IslandBannerView(presenter: presenter, glm: glm, codex: codex, rex: rex, notchWidth: notchWidth).frame(width: width, height: height, alignment: .top)))
        controller.sizingOptions = []
        panel.contentViewController = controller
        panel.setContentSize(NSSize(width: width, height: height))
        if let screen {
            // The fixed-size panel stays pinned while only its contents animate.
            panel.setFrameTopLeftPoint(NSPoint(x: screen.frame.midX - panel.frame.width / 2, y: screen.frame.maxY))
        }
        panel.orderFrontRegardless()
        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged, .rightMouseDragged]) { [weak self] _ in
            Task { @MainActor in self?.updatePointer() }
        }
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged, .rightMouseDragged]) { [weak self] event in
            self?.updatePointer()
            return event
        }
        updatePointer()
    }

    private func updatePointer() {
        guard let panel else { return }
        let frame = panel.frame
        let width = presenter.quotaAlert == nil ? presenter.state.width : IslandState.collapsed.width
        let height = presenter.quotaAlert == nil ? presenter.state.height(notification: presenter.note != nil) : IslandState.collapsed.height(notification: false)
        let rect = NSRect(x: frame.midX - width / 2, y: frame.maxY - height,
                          width: width, height: height).insetBy(dx: -4, dy: -4)
        let point = NSEvent.mouseLocation
        let inside = rect.contains(point)
        panel.ignoresMouseEvents = !inside
        guard inside != pointerInside else { return }
        pointerInside = inside
        hoverTask?.cancel()
        if inside {
            presenter.setHovered(true)
        } else {
            hoverTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(0.5))
                guard !Task.isCancelled else { return }
                self?.presenter.setHovered(false)
            }
        }
    }

    private func enqueueNotification(
        _ notification: PulauNotification,
        priority: PulauNotificationPriority = .reminder,
        quotaAlert: QuotaAlert? = nil,
        recordsSourceApp: Bool = true
    ) {
        if recordsSourceApp {
            if !sourceApps.contains(notification.app) {
                sourceApps.append(notification.app)
                sourceApps.sort()
                defaults.set(sourceApps, forKey: "notificationSourceApps")
                applySuppressionNames()
            }
            guard appFilter.isEnabled(for: notification.app) else { return }
        }
        guard notificationQueue.enqueue(notification, priority: priority, quotaAlert: quotaAlert) else { return }
        presentNextNotificationIfIdle()
    }

    private func queueCurrentNotificationForAgentAction() {
        guard presenter.activeActionKey == nil, let notification = presenter.note else { return }
        let quotaAlert = presenter.quotaAlert
        let priority: PulauNotificationPriority = quotaAlert == nil ? .reminder : .alert
        notificationQueue.requeue(QueuedPulauNotification(
            notification: notification,
            priority: priority,
            quotaAlert: quotaAlert
        ))
        activeQuotaAlert = nil
        dismissTask?.cancel()
    }

    private func presentNextNotificationIfIdle() {
        guard presenter.note == nil else { return }
        guard let next = notificationQueue.dequeue() else {
            updatePointer()
            return
        }
        activeQuotaAlert = next.quotaAlert
        showIsland()
        presenter.present(next.notification, quotaAlert: next.quotaAlert)
        updatePointer()
        let generation = presenter.generation
        DispatchQueue.main.async { [weak self] in
            guard let presenter = self?.presenter, presenter.generation == generation else { return }
            presenter.expandFromView()
        }
        dismissTask?.cancel()
        dismissTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(6)) } catch { return }
            guard !Task.isCancelled, let self, self.presenter.generation == generation else { return }
            let duration = self.activeQuotaAlert != nil && !Motion.reduce
                ? QuotaLiquidAlert.duration : Motion.dismissDuration
            self.presenter.dismiss(duration: duration)
            try? await Task.sleep(for: .seconds(duration))
            guard !Task.isCancelled, self.presenter.generation == generation else { return }
            self.activeQuotaAlert = nil
            self.presenter.clear()
            self.updatePointer()
        }
    }

    private func makePanel(width: CGFloat, height: CGFloat) -> NSPanel {
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: width, height: height),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.ignoresMouseEvents = true
        panel.isOpaque = false
        panel.hasShadow = false
        panel.animationBehavior = .none
        panel.backgroundColor = .clear
        panel.level = .statusBar
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        return panel
    }
}

