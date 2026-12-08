import AppKit
import Combine
import SwiftUI

@MainActor
final class NotificationWatcher: ObservableObject {
    @Published private(set) var isListening = false
    @Published private(set) var status = "Off"
    @Published private(set) var captureMode: NotificationCaptureMode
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
    private var agentRequestSubscription: AnyCancellable?
    private var pausedNotificationRemaining: TimeInterval?
    private var suppressorStatusSubscription: AnyCancellable?
    private var timer: Timer?
    private var captureStartTask: Task<Void, Never>?
    private var captureGeneration = 0
    private var isPolling = false
    private var captureIsHealthy = false
    let presenter = BannerPresenter()  // internal for the --e2e-hover test hook
    private var panel: NSPanel?
    private var dismissTask: Task<Void, Never>?
    private var currentNotificationPresentedAt: Date?
    private var currentDismissalDeadline: Date?
    private var isDismissingCurrentNotification = false
    private var hoverTask: Task<Void, Never>?
    private var globalMonitor: Any?
    private var localMonitor: Any?
    private let glm: GLMUsageStore
    private let codex: CodexUsageStore
    let sessionCenter: PiSessionCenterStore
    let geometryPreview: IslandGeometryPreviewStore
    private var pointerInside = false
    private var notchWidth: CGFloat = 185
    private var panelWidth: CGFloat = 440
    private var panelHeight: CGFloat = 490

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
    @Published var bottomCornerRadius: CGFloat {
        didSet {
            preferences.bottomCornerRadius = bottomCornerRadius
            presenter.bottomCornerRadius = bottomCornerRadius
        }
    }
    @Published var collapsedHeight: CGFloat {
        didSet {
            preferences.collapsedHeight = collapsedHeight
            presenter.collapsedHeight = collapsedHeight
            updatePointer()
        }
    }
    @Published var collapsedBottomCornerRadius: CGFloat {
        didSet {
            preferences.collapsedBottomCornerRadius = collapsedBottomCornerRadius
            presenter.collapsedBottomCornerRadius = collapsedBottomCornerRadius
        }
    }
    // Debug: swap the island for an unconditional red rect to isolate
    // panel+hosting rendering from view logic.
    private let plainRect = ProcessInfo.processInfo.arguments.contains("--plain")

    init(glm: GLMUsageStore, codex: CodexUsageStore, sessionCenter: PiSessionCenterStore, geometryPreview: IslandGeometryPreviewStore, defaults: UserDefaults = .standard) {
        self.glm = glm
        self.codex = codex
        self.sessionCenter = sessionCenter
        self.geometryPreview = geometryPreview
        self.defaults = defaults
        captureMode = NotificationCaptureMode.load(from: defaults)
        let sources = (defaults.stringArray(forKey: "notificationSourceApps") ?? []).filter { !$0.isEmpty }.sorted()
        let mutedApps = Set(defaults.stringArray(forKey: "mutedNotificationApps") ?? [])
        sourceApps = sources
        mutedNotificationApps = mutedApps
        appFilter = NotificationAppFilter(mutedBundleIDs: mutedApps)
        let preferences = IslandPreferences(defaults: defaults)
        self.preferences = preferences
        self.quotaThresholds = QuotaThresholdTracker(defaults: defaults)
        self.look = preferences.look
        self.expandPreference = preferences.expandPreference
        self.bottomCornerRadius = preferences.bottomCornerRadius
        self.collapsedHeight = preferences.collapsedHeight
        self.collapsedBottomCornerRadius = preferences.collapsedBottomCornerRadius
        presenter.bottomCornerRadius = preferences.bottomCornerRadius
        presenter.collapsedHeight = preferences.collapsedHeight
        presenter.collapsedBottomCornerRadius = preferences.collapsedBottomCornerRadius
        noteSubscription = presenter.$note.dropFirst().sink { [weak self] note in
            guard note == nil else { return }
            DispatchQueue.main.async { self?.presentNextNotificationIfIdle() }
        }
        agentRequestSubscription = sessionCenter.$activeRequest.removeDuplicates().sink { [weak self] request in
            DispatchQueue.main.async { self?.handleAgentRequestChange(request) }
        }
        suppressorStatusSubscription = suppressor.$status.sink { [weak self] status in
            guard let self, self.captureMode == .accessibility, self.isListening else { return }
            self.status = Self.accessibilityStatus(for: status)
        }
        presenter.onOpenSourceApp = { [weak self] note in self?.openSourceApp(for: note) }
        presenter.look = look
        presenter.expandPreference = expandPreference
        glm.onQuotaUpdate = { [weak self] in self?.receiveQuota($0, provider: .glm) }
        codex.onQuotaUpdate = { [weak self] in self?.receiveQuota($0, provider: .codex) }
        glm.onCredentialsChanged = { [weak self] in self?.quotaThresholds.reset(.glm) }
        codex.onCredentialsChanged = { [weak self] in self?.quotaThresholds.reset(.codex) }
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

    func resetIslandGeometry() {
        bottomCornerRadius = IslandState.expandedDefaultRadius
        collapsedHeight = IslandState.collapsedDefaultHeight
        collapsedBottomCornerRadius = IslandState.collapsedDefaultRadius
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
        startSelectedCaptureMode()
    }

    func stop() {
        preferences.notificationsEnabled = false
        isListening = false
        captureGeneration += 1
        captureIsHealthy = false
        // Restores any native banners parked off-screen before capture ended.
        suppressor.deactivate()
        timer?.invalidate()
        timer = nil
        captureStartTask?.cancel()
        captureStartTask = nil
        Task { await capture.stop() }
        status = "Off"
    }

    func setCaptureMode(_ mode: NotificationCaptureMode) {
        guard mode != captureMode else { return }
        captureMode = mode
        mode.save(to: defaults)
        guard isListening else { return }
        startSelectedCaptureMode()
    }

    private func startSelectedCaptureMode() {
        captureGeneration += 1
        let generation = captureGeneration
        captureIsHealthy = false
        timer?.invalidate()
        timer = nil
        captureStartTask?.cancel()
        suppressor.deactivate()
        captureStartTask = Task { @MainActor [weak self] in
            guard let self else { return }
            await capture.stop()
            guard isListening, generation == captureGeneration, !Task.isCancelled else { return }
            switch captureMode {
            case .sqlite:
                await capture.start()
                guard isListening, generation == captureGeneration, !Task.isCancelled else { return }
                await poll(generation: generation)
                guard isListening, generation == captureGeneration, !Task.isCancelled else { return }
                timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
                    Task { @MainActor in await self?.poll(generation: generation) }
                }
            case .accessibility:
                status = "Starting Accessibility capture…"
                applySuppressionNames()
            }
        }
    }

    private static func accessibilityStatus(for status: BannerSuppressor.Status) -> String {
        switch status {
        case .off: "Accessibility capture is off."
        case .active: "Listening for visible notification banners."
        case .needsPermission: "Accessibility permission is required to read banners."
        case .unavailable(let reason): "Accessibility capture unavailable: \(reason)"
        }
    }

    func showTestBanner() {
        enqueueNotification(
            PulauNotification(app: "Pulau", title: "Test notification", body: "Pulau banner is working."),
            recordsSourceApp: false
        )
    }

    func startGeometryPreview() {
        let blockedReason: String?
        if activeQuotaAlert != nil || presenter.quotaAlert != nil {
            blockedReason = "A quota alert has priority over the geometry preview."
        } else if sessionCenter.activeRequest != nil || presenter.agentRequest != nil {
            blockedReason = "A live Pi request has priority over the geometry preview."
        } else if presenter.note != nil {
            blockedReason = "A live notification has priority over the geometry preview."
        } else {
            blockedReason = nil
        }
        geometryPreview.setMaximumSurfaceWidth(maximumSurfaceWidth(for: NSScreen.main))
        guard geometryPreview.start(blockedReason: blockedReason) else { return }
        presenter.setHovered(false)
        showIsland()
        updatePointer()
    }

    func stopGeometryPreview(status: String = "Preview paused; Pulau’s normal island is restored.") {
        guard geometryPreview.isActive else { return }
        geometryPreview.stop(status: status)
        presenter.setHovered(false)
        updatePointer()
        presentNextNotificationIfIdle()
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
        let previewWasActive = geometryPreview.isActive
        enqueueNotification(note, priority: .alert, quotaAlert: alert, recordsSourceApp: false)
        if previewWasActive { stopGeometryPreview(status: "Quota alert took priority; preview paused.") }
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
            clearDismissalTiming()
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

    private func poll(generation: Int) async {
        guard isListening, captureMode.usesSQLitePolling, generation == captureGeneration, !isPolling else { return }
        isPolling = true
        defer { isPolling = false }
        let notifications = await capture.poll()
        guard isListening, captureMode.usesSQLitePolling, generation == captureGeneration else { return }
        status = await capture.status
        captureIsHealthy = await capture.isHealthy
        updateSuppressionForCaptureHealth()
        notifications.forEach { enqueueNotification($0) }
    }

    /// Only hide native banners while the selected source can mirror them.
    private func updateSuppressionForCaptureHealth() {
        guard captureMode == .sqlite else { return }
        if captureIsHealthy {
            applySuppressionNames()
        } else {
            suppressor.deactivate()
        }
    }

    private func applySuppressionNames() {
        guard isListening else {
            suppressor.deactivate()
            return
        }
        if captureMode.usesSQLitePolling && !captureIsHealthy {
            suppressor.deactivate()
            return
        }
        let onAccessibilityNotification: ((PulauNotification) -> Bool)? = captureMode == .accessibility
            ? { [weak self] note in self?.enqueueAccessibilityNotification(note) ?? false }
            : nil
        suppressor.activate(
            suppressedAppNames: BannerSuppressionPolicy.suppressedDisplayNames(
                for: sourceApps,
                isEnabled: { appFilter.isEnabled(for: $0) },
                displayName: { displayName(for: $0) }
            ),
            onAccessibilityNotification: onAccessibilityNotification
        )
    }

    /// Mirrors an accessibility-captured banner. Returns whether the watcher
    /// accepted the notification for mirroring; the suppressor keeps the
    /// native banner visible when this returns false (fail visible).
    private func enqueueAccessibilityNotification(_ notification: PulauNotification) -> Bool {
        switch resolveAppIdentity(forDisplayName: notification.app) {
        case .bundleID(let bundleID):
            return enqueueNotification(PulauNotification(
                app: bundleID, title: notification.title, body: notification.body, id: notification.id
            ))
        case .unresolved, .ambiguous:
            // Identity could not be pinned to exactly one app: fail visible.
            // The banner is not mirrored, and any legacy display-name alias is
            // discarded so it can neither suppress the native banner nor
            // bypass a mute recorded under the bundle ID.
            discardUnresolvedSourceAlias(notification.app)
            return false
        }
    }

    private func resolveAppIdentity(forDisplayName displayName: String) -> AccessibilityAppIdentity {
        AccessibilityNotificationParser.resolveAppIdentity(
            forDisplayName: displayName,
            runningApps: NSWorkspace.shared.runningApplications.map {
                (localizedName: $0.localizedName ?? "", bundleIdentifier: $0.bundleIdentifier)
            },
            knownApps: Set(sourceApps).union(mutedNotificationApps).map {
                (bundleID: $0, displayName: self.displayName(for: $0))
            }
        )
    }

    /// Removes a display-name alias persisted before banner app identity was
    /// resolved strictly. The alias never maps back to a real app, so keeping
    /// it only risks suppressing native banners (or muting) under a name the
    /// user never chose. Removing it makes unresolved apps fail visible.
    private func discardUnresolvedSourceAlias(_ displayName: String) {
        let alias = BannerSuppressionPolicy.cleanName(displayName)
        guard !alias.isEmpty else { return }
        let sourceIndex = sourceApps.firstIndex { BannerSuppressionPolicy.cleanName($0) == alias }
        let mutedAlias = mutedNotificationApps.first { BannerSuppressionPolicy.cleanName($0) == alias }
        guard sourceIndex != nil || mutedAlias != nil else { return }
        if let sourceIndex { sourceApps.remove(at: sourceIndex) }
        if let mutedAlias {
            appFilter.setEnabled(true, for: mutedAlias)
            mutedNotificationApps = appFilter.mutedBundleIDs
        }
        defaults.set(sourceApps, forKey: "notificationSourceApps")
        defaults.set(mutedNotificationApps.sorted(), forKey: "mutedNotificationApps")
        applySuppressionNames()
    }

    private func showIsland() {
        guard panel == nil else { return }
        let screen = NSScreen.main
        let notchDetectionWidth = max(440, geometryPreview.panelWidth)
        let notchWidth: CGFloat
        if let left = screen?.auxiliaryTopLeftArea, let right = screen?.auxiliaryTopRightArea,
           right.minX > left.maxX, right.minX - left.maxX < notchDetectionWidth {
            notchWidth = right.minX - left.maxX
        } else {
            notchWidth = IslandState.collapsedDefaultWidth
        }
        geometryPreview.setMinimumSurfaceWidth(notchWidth)
        geometryPreview.setMaximumSurfaceWidth(maximumSurfaceWidth(for: screen))
        let width = geometryPreview.panelWidth
        let height = min(490, max(190, (screen?.visibleFrame.height ?? 530) - 40))
        panelWidth = width
        panelHeight = height
        self.notchWidth = notchWidth
        let panel = makePanel(width: width, height: height)
        self.panel = panel
        let controller = NSHostingController(rootView: plainRect
            ? AnyView(Rectangle().fill(.red).frame(width: 440, height: 160))
            : AnyView(IslandBannerView(
                presenter: presenter,
                glm: glm,
                codex: codex,
                sessionCenter: sessionCenter,
                geometryPreview: geometryPreview,
                notchWidth: notchWidth,
                onPresentationSizeChange: { [weak self] in self?.updatePanelSizeForContent() }
            ).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)))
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

    private func maximumSurfaceWidth(for screen: NSScreen?) -> CGFloat {
        max(1, (screen?.visibleFrame.width ?? 1200) - 80)
    }

    private func updatePointer() {
        guard let panel else { return }
        if geometryPreview.isActive {
            hoverTask?.cancel()
            pointerInside = false
            panel.ignoresMouseEvents = true
            return
        }
        let frame = panel.frame
        let width = geometryPreview.isActive
            ? CGFloat(geometryPreview.previewWidth)
            : presenter.presentationWidth(
                minimum: notchWidth,
                maximum: maximumSurfaceWidth(for: panel.screen ?? NSScreen.main)
            )
        let height = presenter.presentationHeight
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

    /// Returns whether the notification was accepted for mirroring: false
    /// when the app is muted (the banner must stay visible natively). A
    /// notification deduplicated by the queue was already mirrored (or is
    /// queued), so it still counts as accepted — AX-captured banners always
    /// carry distinct per-element ids, so dedup only collapses repeated
    /// observations of the same banner, never a concurrent distinct banner.
    @discardableResult
    private func enqueueNotification(
        _ notification: PulauNotification,
        priority: PulauNotificationPriority = .reminder,
        quotaAlert: QuotaAlert? = nil,
        recordsSourceApp: Bool = true
    ) -> Bool {
        if recordsSourceApp {
            if !sourceApps.contains(notification.app) {
                sourceApps.append(notification.app)
                sourceApps.sort()
                defaults.set(sourceApps, forKey: "notificationSourceApps")
                applySuppressionNames()
            }
            guard appFilter.isEnabled(for: notification.app) else { return false }
        }
        guard notificationQueue.enqueue(notification, priority: priority, quotaAlert: quotaAlert) else { return true }
        presentNextNotificationIfIdle()
        shortenCurrentNotificationForBacklog()
        return true
    }

    private func handleAgentRequestChange(_ request: PiAgentRequest?) {
        if let request {
            if geometryPreview.isActive {
                stopGeometryPreview(status: "Live Pi request took priority; preview paused.")
            }
            if presenter.agentRequest == nil {
                showIsland()
                if activeQuotaAlert == nil { pauseNotificationDwell() }
            }
            presenter.presentAgentRequest(request)
        } else {
            presenter.clearAgentRequest()
            if activeQuotaAlert == nil { resumeNotificationDwell() }
            if presenter.note == nil { presentNextNotificationIfIdle() }
        }
        updatePointer()
    }

    private func pauseNotificationDwell() {
        guard !isDismissingCurrentNotification,
              activeQuotaAlert == nil,
              let deadline = currentDismissalDeadline else { return }
        pausedNotificationRemaining = max(0, deadline.timeIntervalSinceNow)
        currentDismissalDeadline = nil
        dismissTask?.cancel()
        dismissTask = nil
    }

    private func resumeNotificationDwell() {
        guard let remaining = pausedNotificationRemaining else { return }
        pausedNotificationRemaining = nil
        guard presenter.note != nil, activeQuotaAlert == nil else { return }
        currentNotificationPresentedAt = Date()
        currentDismissalDeadline = Date().addingTimeInterval(remaining)
        isDismissingCurrentNotification = false
        scheduleDismissal(generation: presenter.generation)
    }

    private func presentNextNotificationIfIdle() {
        guard !geometryPreview.isActive, presenter.note == nil, sessionCenter.activeRequest == nil else { return }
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
        let presentedAt = Date()
        currentNotificationPresentedAt = presentedAt
        currentDismissalDeadline = presentedAt.addingTimeInterval(NotificationPresentationTiming.dwellSeconds(
            pendingCount: notificationQueue.pending.count,
            isQuotaAlert: next.quotaAlert != nil
        ))
        isDismissingCurrentNotification = false
        scheduleDismissal(generation: generation)
    }

    private func shortenCurrentNotificationForBacklog() {
        guard activeQuotaAlert == nil,
              !isDismissingCurrentNotification,
              let presentedAt = currentNotificationPresentedAt,
              let deadline = currentDismissalDeadline,
              let remaining = NotificationPresentationTiming.burstTimeRemaining(
                presentedAt: presentedAt, now: .now, pendingCount: notificationQueue.pending.count
              ) else { return }
        let burstDeadline = Date().addingTimeInterval(remaining)
        guard burstDeadline < deadline else { return }
        currentDismissalDeadline = burstDeadline
        scheduleDismissal(generation: presenter.generation)
    }

    private func scheduleDismissal(generation: UUID) {
        dismissTask?.cancel()
        guard let deadline = currentDismissalDeadline else { return }
        dismissTask = Task { [weak self] in
            let delay = max(0, deadline.timeIntervalSinceNow)
            do { try await Task.sleep(for: .seconds(delay)) } catch { return }
            guard !Task.isCancelled, let self, self.presenter.generation == generation else { return }
            self.beginDismissalTransition(generation: generation)
        }
    }

    /// Collapses the current banner through the shared dismiss animation, then
    /// clears it so the queue can present the next notification. Used by both
    /// the dwell deadline and click-to-open.
    private func beginDismissalTransition(generation: UUID) {
        guard presenter.generation == generation, !isDismissingCurrentNotification else { return }
        isDismissingCurrentNotification = true
        let duration = activeQuotaAlert != nil && !Motion.reduce
            ? QuotaLiquidAlert.duration : Motion.dismissDuration
        presenter.dismiss(duration: duration)
        dismissTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(duration))
            guard !Task.isCancelled, let self, self.presenter.generation == generation else { return }
            self.activeQuotaAlert = nil
            self.clearDismissalTiming()
            self.presenter.clear()
            self.updatePointer()
        }
    }

    /// Click-to-open: launching or activating the tapped banner's source app
    /// by bundle ID. The banner is dismissed through the shared animated
    /// transition only after the app opens successfully; an unresolvable
    /// identity or a failed open leaves the banner (and its scheduled
    /// lifecycle) untouched.
    func openSourceApp(for notification: PulauNotification) {
        guard !isDismissingCurrentNotification,
              presenter.note == notification,
              activeQuotaAlert == nil,
              case .openable(let url) = NotificationAppTarget.resolve(
                  bundleID: notification.app,
                  urlForBundleID: NSWorkspace.shared.urlForApplication(withBundleIdentifier:)
              ) else { return }
        let generation = presenter.generation
        Task { @MainActor [weak self] in
            do {
                _ = try await NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
            } catch { return } // Failed open: keep the banner on its normal lifecycle.
            guard let self, self.presenter.generation == generation,
                  self.presenter.note == notification,
                  !self.isDismissingCurrentNotification else { return }
            self.dismissTask?.cancel()
            self.beginDismissalTransition(generation: generation)
        }
    }

    private func clearDismissalTiming() {
        currentNotificationPresentedAt = nil
        currentDismissalDeadline = nil
        isDismissingCurrentNotification = false
    }

    private func updatePanelSizeForContent() {
        guard let panel else { return }
        let screen = panel.screen ?? NSScreen.main
        let maximumSurfaceWidth = maximumSurfaceWidth(for: screen)
        let maximumPanelWidth = maximumSurfaceWidth + Design.panelMargin
        let requestedPanelWidth = geometryPreview.isActive
            ? geometryPreview.panelWidth
            : Design.expandedPanelWidth(
                surfaceWidth: presenter.presentationWidth(minimum: notchWidth, maximum: maximumSurfaceWidth),
                maximumSurfaceWidth: maximumSurfaceWidth
            )
        let width = min(requestedPanelWidth, maximumPanelWidth)
        let maximumHeight = max(190, (screen?.visibleFrame.height ?? 530) - 40)
        let baseHeight = min(490, maximumHeight)
        let contentHeight = geometryPreview.isActive
            ? CGFloat(geometryPreview.previewHeight ?? 0)
            : presenter.presentationHeight
        let height = min(max(baseHeight, contentHeight), maximumHeight)
        guard abs(width - panelWidth) >= 1 || abs(height - panelHeight) >= 1 else { return }
        panelWidth = width
        panelHeight = height
        panel.setContentSize(NSSize(width: width, height: height))
        if let screen {
            panel.setFrameTopLeftPoint(NSPoint(x: screen.frame.midX - panel.frame.width / 2, y: screen.frame.maxY))
        }
        updatePointer()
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

