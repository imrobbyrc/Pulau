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
    private var batterySubscription: AnyCancellable?
    private var deviceConnectSubscription: AnyCancellable?
    private var agentRequestSubscription: AnyCancellable?
    private var agentQueueSubscription: AnyCancellable?
    private var presenterStateSubscription: AnyCancellable?
    private var presenterPageSubscription: AnyCancellable?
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
    private static let activePointerInterval: TimeInterval = 1.0 / 30.0
    private static let idlePointerInterval: TimeInterval = 0.2
    private var hoverTask: Task<Void, Never>?
    private var pointerTimer: Timer?
    private var currentPointerInterval: TimeInterval?
    private var globalClickOutsideMonitor: Any?
    private var localClickOutsideMonitor: Any?
    let glm: GLMUsageStore
    let codex: CodexUsageStore
    let claude: ClaudeUsageStore
    let antigravity: AGYUsageStore
    let sessionCenter: PiSessionCenterStore
    let devices: DeviceBatteryStore
    let compress: VideoCompressStore
    let imageCompress: ImageCompressStore
    let shelf: FileShelfStore
    let vault: BitwardenVaultStore
    let clipboard: ClipboardHistoryStore
    let commands: CommandSnippetsStore
    let keepAwake: KeepAwakeStore
    private var compressSubscription: AnyCancellable?
    private var compressDismissTask: Task<Void, Never>?
    private var imageCompressSubscription: AnyCancellable?
    private var imageCompressDismissTask: Task<Void, Never>?
    private let shortcuts = GlobalShortcutController()
    private var pointerInside = false
    private var notchWidth: CGFloat = 185
    private var isFloating = false
    private var panelWidth: CGFloat = 440
    private var panelHeight: CGFloat = 490
    private var panelSizeUpdateScheduled = false
    private var hostingView: NSHostingView<AnyView>?
    private var batteryMonitor: BatteryMonitor?
    private var pendingBatteryAlerts: [BatteryAlert] = []
    private var batteryDismissTask: Task<Void, Never>?
    private var pendingDeviceConnectAlerts: [DeviceConnectionAlert] = []
    private var deviceConnectDismissTask: Task<Void, Never>?
    private var isLocked = false
    private var isSleeping = false
    private var isSystemSuspended: Bool { isSleeping || isLocked }
    private var isFullscreen = false
    private var visibilityTimer: Timer?
    private var pauseResumeTask: Task<Void, Never>?
    private var notificationObservers: [NSObjectProtocol] = []
    private var distributedObservers: [NSObjectProtocol] = []
    private var workspaceObservers: [NSObjectProtocol] = []
    @Published private(set) var availableDisplays: [IslandDisplayOption] = []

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
    @Published var displayLocation: IslandDisplayLocation {
        didSet {
            preferences.displayLocation = displayLocation
            if displayLocation == .specific, preferredDisplayUUID == nil {
                preferredDisplayUUID = availableDisplays.first(where: \.isMain)?.displayUUID
                    ?? availableDisplays.first?.displayUUID
            }
            handleDisplayPreferenceChange()
        }
    }
    @Published var preferredDisplayUUID: String? {
        didSet {
            preferences.preferredDisplayUUID = preferredDisplayUUID
            handleDisplayPreferenceChange()
        }
    }
    @Published var autoSwitchDisplay: Bool {
        didSet {
            preferences.autoSwitchDisplay = autoSwitchDisplay
            handleDisplayPreferenceChange()
        }
    }
    @Published var hideInFullscreen: Bool {
        didSet {
            preferences.hideInFullscreen = hideInFullscreen
            refreshVisibility()
        }
    }
    @Published var batteryAlertsEnabled: Bool {
        didSet {
            preferences.batteryAlertsEnabled = batteryAlertsEnabled
            syncBatteryMonitor()
        }
    }
    @Published var deviceConnectAlertsEnabled: Bool {
        didSet {
            preferences.deviceConnectAlertsEnabled = deviceConnectAlertsEnabled
            if !deviceConnectAlertsEnabled {
                pendingDeviceConnectAlerts.removeAll()
                deviceConnectDismissTask?.cancel()
                deviceConnectDismissTask = nil
                if presenter.deviceConnectionAlert != nil {
                    presenter.clearDeviceConnectionAlert()
                    updatePointer()
                }
            }
        }
    }
    @Published var globalShortcutsEnabled: Bool {
        didSet {
            preferences.globalShortcutsEnabled = globalShortcutsEnabled
            syncGlobalShortcuts()
        }
    }
    /// Mirroring can be paused temporarily without turning capture off. Native
    /// banners show normally while paused; Pulau resumes at the deadline.
    @Published private(set) var pausedUntil: Date?
    // Debug: swap the island for an unconditional red rect to isolate
    // panel+hosting rendering from view logic.
    private let plainRect = ProcessInfo.processInfo.arguments.contains("--plain")
    /// Offscreen snapshot runs must not fight the hover and click-outside
    /// systems, which react to the developer's live mouse position.
    private let isSnapshotMode = ProcessInfo.processInfo.arguments.contains("--snapshot-vault")

    init(
        glm: GLMUsageStore,
        codex: CodexUsageStore,
        claude: ClaudeUsageStore = ClaudeUsageStore(),
        antigravity: AGYUsageStore = AGYUsageStore(),
        sessionCenter: PiSessionCenterStore,
        devices: DeviceBatteryStore = DeviceBatteryStore(),
        compress: VideoCompressStore = VideoCompressStore(),
        imageCompress: ImageCompressStore = ImageCompressStore(),
        shelf: FileShelfStore = FileShelfStore(),
        vault: BitwardenVaultStore = BitwardenVaultStore(),
        clipboard: ClipboardHistoryStore = ClipboardHistoryStore(),
        commands: CommandSnippetsStore = CommandSnippetsStore(),
        keepAwake: KeepAwakeStore = KeepAwakeStore(autoStart: false),
        defaults: UserDefaults = .standard
    ) {
        self.glm = glm
        self.codex = codex
        self.claude = claude
        self.antigravity = antigravity
        self.sessionCenter = sessionCenter
        self.devices = devices
        self.compress = compress
        self.imageCompress = imageCompress
        self.shelf = shelf
        self.vault = vault
        self.clipboard = clipboard
        self.commands = commands
        self.keepAwake = keepAwake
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
        self.displayLocation = preferences.displayLocation
        self.preferredDisplayUUID = preferences.preferredDisplayUUID
        self.autoSwitchDisplay = preferences.autoSwitchDisplay
        self.hideInFullscreen = preferences.hideInFullscreen
        self.batteryAlertsEnabled = preferences.batteryAlertsEnabled
        self.deviceConnectAlertsEnabled = preferences.deviceConnectAlertsEnabled
        self.globalShortcutsEnabled = preferences.globalShortcutsEnabled
        let restoredPause = preferences.notificationPauseUntil
        if let restoredPause, restoredPause > Date() {
            self.pausedUntil = restoredPause
        } else {
            self.pausedUntil = nil
            if restoredPause != nil { preferences.notificationPauseUntil = nil }
        }
        self.availableDisplays = NSScreen.islandDisplayOptions()
        noteSubscription = presenter.$note.dropFirst().sink { [weak self] note in
            guard note == nil else { return }
            DispatchQueue.main.async {
                self?.presentNextNotificationIfIdle()
                self?.presentNextBatteryAlertIfIdle()
                self?.presentNextDeviceConnectAlertIfIdle()
            }
        }
        batterySubscription = presenter.$batteryAlert.dropFirst().sink { [weak self] alert in
            guard alert == nil else { return }
            DispatchQueue.main.async {
                self?.batteryDismissTask?.cancel()
                self?.batteryDismissTask = nil
                self?.presentNextNotificationIfIdle()
                self?.presentNextBatteryAlertIfIdle()
                self?.presentNextDeviceConnectAlertIfIdle()
            }
        }
        deviceConnectSubscription = presenter.$deviceConnectionAlert.dropFirst().sink { [weak self] alert in
            guard alert == nil else { return }
            DispatchQueue.main.async {
                self?.deviceConnectDismissTask?.cancel()
                self?.deviceConnectDismissTask = nil
                self?.presentNextNotificationIfIdle()
                self?.presentNextBatteryAlertIfIdle()
                self?.presentNextDeviceConnectAlertIfIdle()
            }
        }
        agentRequestSubscription = sessionCenter.$activeRequest.removeDuplicates().sink { [weak self] request in
            DispatchQueue.main.async { self?.handleAgentRequestChange(request) }
        }
        agentQueueSubscription = sessionCenter.$pendingRequests.removeDuplicates().sink { [weak self] requests in
            DispatchQueue.main.async { self?.presenter.setAgentQueue(requests) }
        }
        presenterStateSubscription = presenter.$state.removeDuplicates().sink { [weak self] state in
            DispatchQueue.main.async {
                guard let self else { return }
                if state == .full, self.presenter.state == .full, !self.presenter.hasImportantContent {
                    self.devices.refreshPeripheralsIfStale()
                }
                self.updatePointer()
            }
        }
        presenterPageSubscription = presenter.$activeIdlePage.removeDuplicates().sink { [weak self] page in
            DispatchQueue.main.async {
                guard let self else { return }
                if page == .battery, self.presenter.state == .full, !self.presenter.hasImportantContent {
                    self.devices.refreshPeripheralsIfStale()
                    self.keepAwake.refreshNow()
                } else if page == .commands, self.presenter.state == .full, !self.presenter.hasImportantContent {
                    self.commands.reload()
                }
            }
        }
        compressSubscription = compress.$current.sink { [weak self] job in
            DispatchQueue.main.async { self?.handleCompressChange(job) }
        }
        imageCompressSubscription = imageCompress.$current.sink { [weak self] job in
            DispatchQueue.main.async { self?.handleImageCompressChange(job) }
        }
        suppressorStatusSubscription = suppressor.$status.sink { [weak self] status in
            guard let self, self.captureMode == .accessibility, self.isListening else { return }
            self.status = Self.accessibilityStatus(for: status)
        }
        presenter.onOpenSourceApp = { [weak self] note in self?.openSourceApp(for: note) }
        presenter.onMuteApp = { [weak self] note in self?.muteNotificationApp(note) }
        presenter.onReplayHistory = { [weak self] note in self?.replayHistoryNotification(note) }
        // An agent request parking the quota bubble aside pauses the quota
        // dwell; the bubble stays owned by this watcher (`activeQuotaAlert`
        // remains set) and the dwell re-arms from scratch on restore.
        presenter.onQuotaSuspended = { [weak self] in
            guard let self else { return }
            self.dismissTask?.cancel()
            self.clearDismissalTiming()
        }
        presenter.onQuotaRestored = { [weak self] in
            guard let self, self.activeQuotaAlert != nil else { return }
            let presentedAt = Date()
            self.currentNotificationPresentedAt = presentedAt
            self.currentDismissalDeadline = presentedAt.addingTimeInterval(NotificationPresentationTiming.dwellSeconds(
                pendingCount: self.notificationQueue.pending.count,
                isQuotaAlert: true
            ))
            self.isDismissingCurrentNotification = false
            self.scheduleDismissal(generation: self.presenter.generation)
        }
        presenter.look = look
        presenter.expandPreference = expandPreference
        shortcuts.onToggleIsland = { [weak self] in self?.toggleIsland() }
        shortcuts.onOpenSessionCenter = { [weak self] in
            guard let self else { return }
            SessionCenterWindowController.show(store: self.sessionCenter)
        }
        shortcuts.onOpenClipboard = { [weak self] in self?.openClipboardPage() }
        shortcuts.onOpenCommands = { [weak self] in self?.openCommandsPage() }
        syncGlobalShortcuts()
        if pausedUntil != nil { schedulePauseResume() }
        glm.onQuotaUpdate = { [weak self] in self?.receiveQuota($0, provider: .glm) }
        codex.onQuotaUpdate = { [weak self] in self?.receiveQuota($0, provider: .codex) }
        claude.onQuotaUpdate = { [weak self] in self?.receiveQuota($0, provider: .claude) }
        antigravity.onQuotaUpdate = { [weak self] in self?.receiveQuota($0, provider: .antigravity) }
        glm.onCredentialsChanged = { [weak self] in self?.quotaThresholds.reset(.glm) }
        codex.onCredentialsChanged = { [weak self] in self?.quotaThresholds.reset(.codex) }
        claude.onCredentialsChanged = { [weak self] in self?.quotaThresholds.reset(.claude) }
        antigravity.onCredentialsChanged = { [weak self] in self?.quotaThresholds.reset(.antigravity) }
        devices.onDeviceConnected = { [weak self] device in self?.handleDeviceConnected(device) }
        installSystemObservers()
        syncBatteryMonitor()
        if preferences.notificationsEnabled { start() }
        DispatchQueue.main.async { [weak self] in self?.showIsland() }
        // Debug affordance: run the binary with `--test-compress <file>` to
        // enqueue a video for the island's drop-to-compress card without a
        // real drag-and-drop session.
        if let index = ProcessInfo.processInfo.arguments.firstIndex(of: "--test-compress"),
           ProcessInfo.processInfo.arguments.indices.contains(index + 1) {
            let path = ProcessInfo.processInfo.arguments[index + 1]
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
                self?.compress.enqueue([URL(fileURLWithPath: path)])
            }
        }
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
        // Same offscreen render for the Bitwarden vault page. Click-outside
        // monitors and hover collapse keep flipping the idle surface while we
        // wait, so each frame re-expands and captures after a short settle.
        if ProcessInfo.processInfo.arguments.contains("--snapshot-vault") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                self.vault.isEnabled = true
                self.presenter.expandFromView()
                self.presenter.setVaultPageVisible(true)
            }
            for index in 0..<5 {
                let reExpand = 2.0 + Double(index) * 0.4
                let capture = reExpand + 0.15
                DispatchQueue.main.asyncAfter(deadline: .now() + reExpand) {
                    // Quota alerts and minimal-only battery alerts outrank the
                    // idle surface; clear both before forcing the vault page.
                    self.presenter.clear()
                    self.presenter.clearBatteryAlert()
                    self.presenter.clearDeviceConnectionAlert()
                    self.presenter.expandFromView()
                    if !self.presenter.isVaultPageVisible { self.presenter.setVaultPageVisible(true) }
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + capture) {
                    self.snapshotVaultFrame(to: "/tmp/pulau_vault_\(index).png")
                }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 4.5) { NSApplication.shared.terminate(nil) }
        }
    }

    isolated deinit {
        timer?.invalidate()
        pointerTimer?.invalidate()
        visibilityTimer?.invalidate()
        captureStartTask?.cancel()
        dismissTask?.cancel()
        hoverTask?.cancel()
        compressDismissTask?.cancel()
        imageCompressDismissTask?.cancel()
        batteryDismissTask?.cancel()
        deviceConnectDismissTask?.cancel()
        pauseResumeTask?.cancel()
        batteryMonitor?.stop()
        shortcuts.unregister()
        suppressor.deactivate()
        if let globalClickOutsideMonitor {
            NSEvent.removeMonitor(globalClickOutsideMonitor)
        }
        if let localClickOutsideMonitor {
            NSEvent.removeMonitor(localClickOutsideMonitor)
        }
        let center = NotificationCenter.default
        for observer in notificationObservers {
            center.removeObserver(observer)
        }
        let distributed = DistributedNotificationCenter.default()
        for observer in distributedObservers {
            distributed.removeObserver(observer)
        }
        let workspace = NSWorkspace.shared.notificationCenter
        for observer in workspaceObservers {
            workspace.removeObserver(observer)
        }
    }

    private func snapshotAndQuit(to path: String = "/tmp/pulau_banner.png") {
        defer { NSApplication.shared.terminate(nil) }
        snapshotVaultFrame(to: path)
    }

    private func snapshotVaultFrame(to path: String) {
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
        try? data.write(to: URL(fileURLWithPath: path))
        NSLog("SNAPSHOT written bytes=\(data.count) bounds=\(view.bounds)")
    }


    var isPaused: Bool {
        guard let pausedUntil else { return false }
        return pausedUntil > Date()
    }

    var pauseStatusText: String {
        guard let pausedUntil else { return "" }
        return NotificationPauseStatus.text(until: pausedUntil)
    }

    func pauseNotifications(_ option: NotificationPauseOption, now: Date = .now) {
        guard isListening else { return }
        let deadline = option.deadline(from: now)
        pausedUntil = deadline
        preferences.notificationPauseUntil = deadline
        stopMirroringForPause()
        applySuppressionNames()
        schedulePauseResume()
    }

    func resumeNotifications() {
        guard pausedUntil != nil else { return }
        pausedUntil = nil
        preferences.notificationPauseUntil = nil
        pauseResumeTask?.cancel()
        pauseResumeTask = nil
        applySuppressionNames()
        DispatchQueue.main.async { [weak self] in
            self?.presentNextNotificationIfIdle()
            self?.presentPendingCompressIfIdle()
            self?.presentPendingImageCompressIfIdle()
            self?.presentNextBatteryAlertIfIdle()
            self?.presentNextDeviceConnectAlertIfIdle()
        }
    }

    private func stopMirroringForPause() {
        notificationQueue.removePendingNotifications()
        guard activeQuotaAlert == nil else { return }
        if presenter.note != nil {
            dismissTask?.cancel()
            clearDismissalTiming()
            presenter.clear()
            updatePointer()
        }
    }

    private func schedulePauseResume() {
        pauseResumeTask?.cancel()
        guard let pausedUntil else { return }
        let delay = max(0, pausedUntil.timeIntervalSinceNow)
        pauseResumeTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(delay)) } catch { return }
            guard !Task.isCancelled, let self, self.pausedUntil == pausedUntil else { return }
            self.resumeNotifications()
        }
    }

    private func syncGlobalShortcuts() {
        if globalShortcutsEnabled {
            shortcuts.register()
        } else {
            shortcuts.unregister()
        }
    }

    /// Global shortcut: toggle the idle usage panel. Transient alerts keep
    /// their own rules; an explicit toggle also surfaces the panel out of
    /// fullscreen hiding.
    func toggleIsland() {
        showIsland()
        presenter.toggleExpanded()
        if presenter.state == .full {
            panel?.orderFrontRegardless()
        }
        refreshVisibility()
        updatePointer()
    }

    /// Global shortcut (`⌃⌥V`): open the Clipboard page with keyboard focus, or
    /// collapse it when already visible on screen.
    func openClipboardPage() {
        guard clipboard.isEnabled else { return }
        showIsland()
        if presenter.state == .full && presenter.activeIdlePage == .clipboard && !presenter.hasImportantContent {
            presenter.toggleExpanded()
        } else if !presenter.hasImportantContent {
            presenter.expandFromView()
            presenter.setIdlePage(.clipboard)
            panel?.orderFrontRegardless()
            panel?.makeKey()
            NSApp.activate(ignoringOtherApps: true)
        }
        refreshVisibility()
        updatePointer()
    }

    /// Global shortcut (`⌃⌥K`): open the Commands page with keyboard focus, or
    /// collapse it when already visible on screen.
    func openCommandsPage() {
        guard commands.isEnabled else { return }
        commands.reload()
        showIsland()
        if presenter.state == .full && presenter.activeIdlePage == .commands && !presenter.hasImportantContent {
            presenter.toggleExpanded()
        } else if !presenter.hasImportantContent {
            presenter.expandFromView()
            presenter.setIdlePage(.commands)
            panel?.orderFrontRegardless()
            panel?.makeKey()
            NSApp.activate(ignoringOtherApps: true)
        }
        refreshVisibility()
        updatePointer()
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

    func showTestQuotaAlert() {
        enqueueQuotaAlert(QuotaAlert(provider: .glm, remaining: 30))
    }

    private func receiveQuota(_ remaining: Double, provider: QuotaThresholdTracker.Provider) {
        guard quotaThresholds.crossedThreshold(for: provider, remaining: remaining) != nil else { return }
        enqueueQuotaAlert(QuotaAlert(provider: provider, remaining: Int(ceil(remaining))))
    }

    private func enqueueQuotaAlert(_ alert: QuotaAlert) {
        let name = alert.provider.displayName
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
        let isShowingMutedApp = presenter.note?.app == bundleID && activeQuotaAlert == nil
        if isShowingMutedApp {
            dismissTask?.cancel()
            clearDismissalTiming()
            presenter.clear()
            updatePointer()
        }
        presenter.removeHistory(for: bundleID)
        if isShowingMutedApp {
            DispatchQueue.main.async { [weak self] in
                self?.presentNextNotificationIfIdle()
                self?.presentNextBatteryAlertIfIdle()
                self?.presentNextDeviceConnectAlertIfIdle()
            }
        }
    }

    private func muteNotificationApp(_ notification: PulauNotification) {
        guard activeQuotaAlert == nil, sourceApps.contains(notification.app) else { return }
        setNotificationAppEnabled(false, for: notification.app)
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
        guard isListening, captureMode.usesSQLitePolling, generation == captureGeneration, !isPolling, !isSystemSuspended else { return }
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
        guard isListening, !isPaused else {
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
        let identity = resolveAppIdentity(forDisplayName: notification.app)
        guard let app = AccessibilityNotificationParser.sourceAppKey(
            forDisplayName: notification.app,
            identity: identity
        ) else {
            // Ambiguous identity: fail visible. Discard any conflicting
            // display-name alias so it can neither suppress the native banner
            // nor bypass a mute recorded under a known bundle ID.
            discardConflictingDisplayAlias(notification.app)
            return false
        }
        return enqueueNotification(PulauNotification(
            app: app, title: notification.title, body: notification.body, id: notification.id
        ))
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

    /// Removes a persisted display-name alias when a banner's display name
    /// becomes ambiguous with a known bundle ID. Keeping the alias would let
    /// it suppress native banners (or hold a mute) under a name that cannot
    /// be pinned to one app; removing it makes the banner fail visible.
    private func discardConflictingDisplayAlias(_ displayName: String) {
        let alias = BannerSuppressionPolicy.cleanName(displayName)
        guard !alias.isEmpty else { return }
        let sourceIndex = sourceApps.firstIndex {
            BannerSuppressionPolicy.cleanName($0) == alias &&
                NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) == nil
        }
        let mutedAlias = mutedNotificationApps.first {
            BannerSuppressionPolicy.cleanName($0) == alias &&
                NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) == nil
        }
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
        refreshAvailableDisplays()
        let screen = resolvedScreen()
        let metrics = IslandDisplayMetrics.resolve(for: screen)
        let screenNotchWidth = metrics.notchWidth
        self.notchWidth = screenNotchWidth
        self.isFloating = metrics.isFloating
        let maximumSurfaceWidth = Design.maximumSurfaceWidth(notchWidth: screenNotchWidth)
        let width = Design.expandedPanelWidth(
            surfaceWidth: presenter.presentationWidth(minimum: screenNotchWidth, maximum: maximumSurfaceWidth),
            maximumSurfaceWidth: maximumSurfaceWidth
        )
        let height = min(490, max(190, (screen?.visibleFrame.height ?? 530) - 40))
        panelWidth = width
        panelHeight = height
        let panel = makePanel(width: width, height: height)
        self.panel = panel
        let view = NSHostingView(rootView: makeRootView())
        view.sizingOptions = []
        view.frame = NSRect(origin: .zero, size: NSSize(width: width, height: height))
        view.autoresizingMask = [.width, .height]
        hostingView = view
        panel.contentView = view
        applyPanelFrame(width: width, height: height, screen: screen)
        panel.orderFrontRegardless()
        startPointerPolling()
        startClickOutsideMonitoring()
        startVisibilityPolling()
        updatePointer()
        refreshVisibility()
    }

    private func makeRootView() -> AnyView {
        if plainRect {
            return AnyView(Rectangle().fill(.red).frame(width: 440, height: 160))
        }
        return AnyView(IslandBannerView(
            presenter: presenter,
            glm: glm,
            codex: codex,
            claude: claude,
            antigravity: antigravity,
            devices: devices,
            compress: compress,
            imageCompress: imageCompress,
            shelf: shelf,
            sessionCenter: sessionCenter,
            vault: vault,
            clipboard: clipboard,
            commands: commands,
            keepAwake: keepAwake,
            notchWidth: notchWidth,
            isFloating: isFloating,
            onPresentationSizeChange: { [weak self] in self?.schedulePanelSizeUpdate() },
            onNotificationSwipeDown: { [weak self] in
                self?.dismissCurrentNotificationFromUser()
            },
            onFileDropEnded: { [weak self] in
                guard let self else { return }
                self.presentNextNotificationIfIdle()
                self.presentNextBatteryAlertIfIdle()
                self.presentNextDeviceConnectAlertIfIdle()
            },
            onCompressFinished: { [weak self] in
                self?.handleCompressCardDismissRequested()
            },
            onImageCompressFinished: { [weak self] in
                self?.handleImageCompressCardDismissRequested()
            },
            onOpenUsageSettings: { [weak self] in
                guard let self else { return }
                SettingsWindowController.show(tab: .usage, watcher: self)
            }
        ).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top))
    }

    // MARK: - Display selection, system visibility, and battery

    private func resolvedScreen() -> NSScreen? {
        let candidates = NSScreen.islandDisplayCandidates()
        let uuid = IslandDisplayResolver.resolveDisplayUUID(
            location: displayLocation,
            preferredDisplayUUID: preferredDisplayUUID,
            autoSwitch: autoSwitchDisplay,
            candidates: candidates,
            mainDisplayID: CGMainDisplayID()
        )
        guard let uuid else {
            if displayLocation == .specific && !autoSwitchDisplay {
                return nil
            }
            return NSScreen.main ?? NSScreen.screens.first
        }
        if let screen = NSScreen.islandScreen(forDisplayUUID: uuid) {
            return screen
        }
        return NSScreen.main ?? NSScreen.screens.first
    }

    private func refreshAvailableDisplays() {
        let options = NSScreen.islandDisplayOptions()
        if options != availableDisplays {
            availableDisplays = options
        }
    }

    private func handleDisplayPreferenceChange() {
        refreshAvailableDisplays()
        guard panel != nil else { return }
        repositionPanelForDisplay()
    }

    private func repositionPanelForDisplay() {
        guard panel != nil else { return }
        refreshAvailableDisplays()
        let screen = resolvedScreen()
        let metrics = IslandDisplayMetrics.resolve(for: screen)
        let surfaceChanged = metrics.notchWidth != notchWidth || metrics.isFloating != isFloating
        notchWidth = metrics.notchWidth
        isFloating = metrics.isFloating
        if surfaceChanged {
            hostingView?.rootView = makeRootView()
        }
        updatePanelSizeForContent()
        updatePointer()
        refreshVisibility()
    }

    private func handleScreenParametersChange() {
        refreshAvailableDisplays()
        guard panel != nil else { return }
        repositionPanelForDisplay()
    }

    private func installSystemObservers() {
        let center = NotificationCenter.default
        notificationObservers.append(center.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.handleScreenParametersChange() }
        })

        let distributed = DistributedNotificationCenter.default()
        distributedObservers.append(distributed.addObserver(
            forName: NSNotification.Name("com.apple.screenIsLocked"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.handleSystemStateChange(locked: true)
            }
        })
        distributedObservers.append(distributed.addObserver(
            forName: NSNotification.Name("com.apple.screenIsUnlocked"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.handleSystemStateChange(locked: false)
            }
        })

        let workspace = NSWorkspace.shared.notificationCenter
        workspaceObservers.append(workspace.addObserver(
            forName: NSWorkspace.willSleepNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.handleSystemStateChange(sleeping: true)
            }
        })
        workspaceObservers.append(workspace.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.handleSystemStateChange(sleeping: false)
            }
        })
        workspaceObservers.append(workspace.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.refreshVisibility() }
        })
    }

    private func handleSystemStateChange(locked: Bool? = nil, sleeping: Bool? = nil) {
        let wasSuspended = isLocked || isSleeping
        if let locked { isLocked = locked }
        if let sleeping { isSleeping = sleeping }
        let isSuspended = isLocked || isSleeping
        if isSuspended {
            pauseInteractiveTimers()
            refreshVisibility()
        } else if wasSuspended {
            if panel != nil {
                startPointerPolling()
                startVisibilityPolling()
            }
            refreshVisibility()
            updatePointer()
            // Surfaces notifications that queued while the Mac was locked or asleep.
            if isListening, captureMode.usesSQLitePolling {
                let generation = captureGeneration
                Task { @MainActor in await self.poll(generation: generation) }
            }
        } else {
            refreshVisibility()
        }
    }

    private func pauseInteractiveTimers() {
        pointerTimer?.invalidate()
        pointerTimer = nil
        currentPointerInterval = nil
        visibilityTimer?.invalidate()
        visibilityTimer = nil
        let hadHover = pointerInside || hoverTask != nil || presenter.hovered
        pointerInside = false
        hoverTask?.cancel()
        hoverTask = nil
        if hadHover {
            presenter.setHovered(false)
        }
    }

    private func startVisibilityPolling() {
        guard !isLocked, !isSleeping else { return }
        visibilityTimer?.invalidate()
        let timer = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshVisibility() }
        }
        RunLoop.main.add(timer, forMode: .common)
        visibilityTimer = timer
    }

    private func refreshVisibility() {
        guard let panel else { return }
        let screen = resolvedScreen()
        let fullscreen = (!isLocked && !isSleeping && hideInFullscreen)
            ? currentFullscreenState(for: screen)
            : false
        isFullscreen = fullscreen
        let shouldShow = IslandVisibilityPolicy.shouldShow(
            hasDisplay: screen != nil,
            isLocked: isLocked,
            isSleeping: isSleeping,
            isFullscreen: fullscreen,
            hideInFullscreen: hideInFullscreen,
            hasImportantContent: presenter.hasImportantContent || presenter.state == .full
        )
        if shouldShow {
            if !panel.isVisible { panel.orderFrontRegardless() }
        } else if panel.isVisible {
            panel.orderOut(nil)
        }
    }

    private func currentFullscreenState(for screen: NSScreen?) -> Bool {
        guard let screen, let displayID = screen.displayID else { return false }
        let screenFrame = CGDisplayBounds(displayID)
        guard screenFrame.width > 0, screenFrame.height > 0 else { return false }
        let rawWindows = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements],
            kCGNullWindowID
        ) as? [[String: Any]] ?? []
        let windows: [IslandWindowInfo] = rawWindows.compactMap { entry in
            guard let layer = entry[kCGWindowLayer as String] as? Int,
                  let ownerPID = entry[kCGWindowOwnerPID as String] as? pid_t,
                  let boundsDictionary = entry[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: boundsDictionary) else {
                return nil
            }
            let alpha = (entry[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 1
            return IslandWindowInfo(
                layer: layer,
                ownerPID: ownerPID,
                bounds: bounds,
                alpha: CGFloat(alpha)
            )
        }
        return IslandFullscreenDetector.hasFullscreenWindow(
            windows: windows,
            screenFrame: screenFrame,
            ownPID: getpid()
        )
    }

    private func syncBatteryMonitor() {
        if batteryAlertsEnabled {
            guard batteryMonitor == nil else { return }
            let monitor = BatteryMonitor()
            monitor.onAlert = { [weak self] alert in
                DispatchQueue.main.async {
                    self?.handleBatteryAlert(alert)
                }
            }
            batteryMonitor = monitor
            monitor.start()
        } else {
            batteryMonitor?.stop()
            batteryMonitor = nil
            pendingBatteryAlerts.removeAll()
            batteryDismissTask?.cancel()
            batteryDismissTask = nil
            if presenter.batteryAlert != nil {
                presenter.clearBatteryAlert()
                updatePointer()
            }
        }
    }

    private func handleBatteryAlert(_ alert: BatteryAlert) {
        guard batteryAlertsEnabled else { return }
        pendingBatteryAlerts.append(alert)
        presentNextBatteryAlertIfIdle()
    }

    private func presentNextBatteryAlertIfIdle() {
        guard presenter.batteryAlert == nil,
              presenter.deviceConnectionAlert == nil,
              !pendingBatteryAlerts.isEmpty,
              presenter.note == nil,
              presenter.agentRequest == nil,
              presenter.quotaAlert == nil,
              presenter.compressJob == nil,
              presenter.imageCompressJob == nil,
              presenter.isFileDropTargeted == false,
              sessionCenter.activeRequest == nil,
              !isDismissingCurrentNotification else { return }
        let alert = pendingBatteryAlerts.removeFirst()
        showIsland()
        presenter.presentBatteryAlert(alert)
        refreshVisibility()
        updatePointer()
        batteryDismissTask?.cancel()
        batteryDismissTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(5)) } catch { return }
            guard !Task.isCancelled, let self, self.presenter.batteryAlert == alert else { return }
            self.presenter.dismissBatteryAlert()
            try? await Task.sleep(for: .seconds(Motion.dismissDuration))
            guard !Task.isCancelled, self.presenter.batteryAlert == alert else { return }
            self.presenter.clearBatteryAlert()
            self.updatePointer()
            self.presentNextNotificationIfIdle()
            self.presentPendingCompressIfIdle()
            self.presentPendingImageCompressIfIdle()
            self.presentNextBatteryAlertIfIdle()
            self.presentNextDeviceConnectAlertIfIdle()
        }
    }

    private func handleDeviceConnected(_ device: DeviceBattery) {
        guard deviceConnectAlertsEnabled else { return }
        if presenter.deviceConnectionAlert?.device.id == device.id { return }
        pendingDeviceConnectAlerts.removeAll { $0.device.id == device.id }
        pendingDeviceConnectAlerts.append(DeviceConnectionAlert(device: device))
        presentNextDeviceConnectAlertIfIdle()
    }

    private func presentNextDeviceConnectAlertIfIdle() {
        guard deviceConnectAlertsEnabled,
              presenter.deviceConnectionAlert == nil,
              !pendingDeviceConnectAlerts.isEmpty,
              presenter.batteryAlert == nil,
              presenter.note == nil,
              presenter.agentRequest == nil,
              presenter.quotaAlert == nil,
              presenter.compressJob == nil,
              presenter.imageCompressJob == nil,
              presenter.isFileDropTargeted == false,
              sessionCenter.activeRequest == nil,
              !isDismissingCurrentNotification else { return }
        let alert = pendingDeviceConnectAlerts.removeFirst()
        showIsland()
        presenter.presentDeviceConnectionAlert(alert)
        refreshVisibility()
        updatePointer()
        deviceConnectDismissTask?.cancel()
        deviceConnectDismissTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(4.5)) } catch { return }
            guard !Task.isCancelled, let self, self.presenter.deviceConnectionAlert == alert else { return }
            self.presenter.dismissDeviceConnectionAlert()
            try? await Task.sleep(for: .seconds(Motion.dismissDuration))
            guard !Task.isCancelled, self.presenter.deviceConnectionAlert == alert else { return }
            self.presenter.clearDeviceConnectionAlert()
            self.updatePointer()
            self.presentNextNotificationIfIdle()
            self.presentPendingCompressIfIdle()
            self.presentPendingImageCompressIfIdle()
            self.presentNextBatteryAlertIfIdle()
            self.presentNextDeviceConnectAlertIfIdle()
        }
    }

    /// Clicks outside the island dismiss transient content. Global monitors
    /// are fail-open: if macOS does not deliver them, hover/dismiss timers
    /// still work.
    private func startClickOutsideMonitoring() {
        guard !isSnapshotMode else { return }
        globalClickOutsideMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor in self?.handleClickOutside() }
        }
        localClickOutsideMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            Task { @MainActor in self?.handleClickOutside() }
            return event
        }
    }

    private func handleClickOutside() {
        updatePointer()
        guard !pointerInside else { return }
        let hadQuotaAlert = activeQuotaAlert != nil && presenter.quotaAlert != nil
        presenter.clickOutside()
        guard hadQuotaAlert, presenter.quotaAlert == nil else { return }
        // The bubble went away through presenter.clickOutside(); the armed
        // dwell task would otherwise fire later and dismiss whatever presents
        // next (battery/device alerts never bump generation).
        dismissTask?.cancel()
        clearDismissalTiming()
        activeQuotaAlert = nil
        DispatchQueue.main.async { [weak self] in
            self?.presentNextNotificationIfIdle()
            self?.presentPendingCompressIfIdle()
            self?.presentPendingImageCompressIfIdle()
            self?.presentNextBatteryAlertIfIdle()
            self?.presentNextDeviceConnectAlertIfIdle()
        }
    }

    private var maximumSurfaceWidth: CGFloat {
        Design.maximumSurfaceWidth(notchWidth: notchWidth)
    }

    /// Polls the pointer instead of relying on global mouse-move monitors,
    /// which can be unavailable by permission and do not fire for an
    /// `ignoresMouseEvents` panel until the first accepted move.
    private func startPointerPolling(interval: TimeInterval = NotificationWatcher.idlePointerInterval) {
        guard !isSnapshotMode, !isLocked, !isSleeping else { return }
        if pointerTimer != nil, currentPointerInterval == interval { return }
        pointerTimer?.invalidate()
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.updatePointer() }
        }
        RunLoop.main.add(timer, forMode: .common)
        pointerTimer = timer
        currentPointerInterval = interval
    }

    private func updatePointerPollingRate(active: Bool) {
        startPointerPolling(interval: active ? Self.activePointerInterval : Self.idlePointerInterval)
    }

    private func updatePointer() {
        guard !isSnapshotMode else { return }
        guard let panel else { return }
        if isLocked || isSleeping || !panel.isVisible {
            if pointerInside || hoverTask != nil {
                pointerInside = false
                hoverTask?.cancel()
                hoverTask = nil
                presenter.setHovered(false)
            }
            if !isLocked && !isSleeping {
                updatePointerPollingRate(active: presenter.state != .collapsed)
            }
            return
        }
        let frame = panel.frame
        let width = presenter.presentationWidth(minimum: notchWidth, maximum: maximumSurfaceWidth)
        let height = presenter.presentationHeight
        let topInset = isFloating ? IslandDisplayMetrics.floatingTopInset : 0
        let rect = NSRect(x: frame.midX - width / 2, y: frame.maxY - topInset - height,
                          width: width, height: height).insetBy(dx: -4, dy: -4)
        let point = NSEvent.mouseLocation
        let inside = rect.contains(point)
        // Never turn off mouse events while a file drag is actively hovering
        // over the island, or AppKit immediately terminates the drag session.
        panel.ignoresMouseEvents = presenter.isFileDropTargeted ? false : !inside
        if inside != pointerInside {
            pointerInside = inside
            hoverTask?.cancel()
            hoverTask = nil
            if inside {
                presenter.setHovered(true)
            } else if !presenter.isFileDropTargeted {
                hoverTask = Task { [weak self] in
                    try? await Task.sleep(for: .seconds(0.5))
                    guard !Task.isCancelled else { return }
                    self?.hoverTask = nil
                    self?.presenter.setHovered(false)
                }
            }
        }
        let screenFrame = panel.screen?.frame ?? resolvedScreen()?.frame
        let withinScreenX = screenFrame.map { point.x >= $0.minX && point.x <= $0.maxX } ?? true
        let nearTopEdge = withinScreenX
            && (frame.maxY - point.y <= 140)
            && (point.y <= frame.maxY + 20)
        let needsActiveRate = pointerInside || presenter.state != .collapsed || presenter.isFileDropTargeted || nearTopEdge
        updatePointerPollingRate(active: needsActiveRate)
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
        // Paused mirroring keeps native banners visible and leaves Pulau's own
        // quota alerts working.
        if isPaused, quotaAlert == nil { return false }
        let now = Date()
        guard !notification.isStale(at: now) else { return false }
        if recordsSourceApp {
            if !sourceApps.contains(notification.app) {
                sourceApps.append(notification.app)
                sourceApps.sort()
                defaults.set(sourceApps, forKey: "notificationSourceApps")
                applySuppressionNames()
            }
            guard appFilter.isEnabled(for: notification.app) else { return false }
        }
        let incomingPriority: IslandContentPriority = priority == .alert
            ? .alertNotification : .reminderNotification
        if quotaAlert == nil,
           !isDismissingCurrentNotification,
           presenter.quotaAlert == nil,
           activeQuotaAlert == nil,
           let current = presenter.note,
           current.app == notification.app,
           presenter.activeContentPriority == incomingPriority {
            guard notificationQueue.accepts(notification, at: now) else { return true }
            let grouped = current.grouped(with: notification)
            presenter.updateNote(grouped)
            presenter.updateLatestHistory(grouped)
            refreshCurrentNotificationDwell(at: now)
            return true
        }
        guard notificationQueue.enqueue(notification, priority: priority, quotaAlert: quotaAlert, at: now) else { return true }
        presentNextNotificationIfIdle()
        shortenCurrentNotificationForBacklog()
        return true
    }

    /// A newer notification from the same app arrives while its banner is
    /// already showing: keep the banner up for a fresh dwell instead of
    /// queuing a duplicate surface.
    private func refreshCurrentNotificationDwell(at date: Date) {
        guard activeQuotaAlert == nil, presenter.note != nil else { return }
        currentNotificationPresentedAt = date
        currentDismissalDeadline = date.addingTimeInterval(NotificationPresentationTiming.dwellSeconds(
            pendingCount: notificationQueue.pending.count
        ))
        isDismissingCurrentNotification = false
        scheduleDismissal(generation: presenter.generation)
    }

    /// Explicit user replay from the compact history menu. The saved copy is
    /// shown even while automatic mirroring is paused or the original id was
    /// recently deduplicated.
    private func replayHistoryNotification(_ notification: PulauNotification) {
        let replay = PulauNotification(
            app: notification.app,
            title: notification.title,
            body: notification.body,
            id: notification.id,
            groupCount: notification.groupCount
        )
        guard notificationQueue.enqueue(
            replay,
            priority: .reminder,
            quotaAlert: nil,
            at: .now,
            deduplicate: false
        ) else { return }
        presentNextNotificationIfIdle()
        shortenCurrentNotificationForBacklog()
        updatePointer()
    }

    private func handleAgentRequestChange(_ request: PiAgentRequest?) {
        if let request {
            if presenter.agentRequest == nil {
                showIsland()
                if activeQuotaAlert == nil { pauseNotificationDwell() }
            }
            presenter.presentAgentRequest(request)
            refreshVisibility()
        } else {
            presenter.clearAgentRequest()
            if activeQuotaAlert == nil { resumeNotificationDwell() }
            if presenter.note == nil {
                presentNextNotificationIfIdle()
                presentNextBatteryAlertIfIdle()
                presentNextDeviceConnectAlertIfIdle()
            }
            presentPendingCompressIfIdle()
            presentPendingImageCompressIfIdle()
        }
        updatePointer()
    }

    // MARK: - Drop-to-compress surface

    private func handleCompressChange(_ job: VideoCompressJob?) {
        guard let job else { return }
        if job.isTerminal {
            presentPendingCompressIfIdle()
            scheduleCompressCardDismissal(for: job)
        } else {
            compressDismissTask?.cancel()
            compressDismissTask = nil
            presentPendingCompressIfIdle()
        }
        updatePointer()
    }

    /// Surfaces the compress card only when nothing outranks it. Quota alerts,
    /// Pi requests, and queued notifications reclaim the surface first; the
    /// card returns through the shared clear paths.
    private func presentPendingCompressIfIdle() {
        guard let job = compress.current else { return }
        guard presenter.quotaAlert == nil,
              presenter.note == nil,
              presenter.agentRequest == nil,
              presenter.batteryAlert == nil,
              presenter.imageCompressJob == nil,
              activeQuotaAlert == nil,
              sessionCenter.activeRequest == nil else { return }
        showIsland()
        presenter.presentCompress(job)
        refreshVisibility()
    }

    /// The terminal card dwells briefly, then the surface clears and the next
    /// queued job starts.
    private func scheduleCompressCardDismissal(for job: VideoCompressJob) {
        compressDismissTask?.cancel()
        let dwell: TimeInterval = job.state == .completed ? 6 : 8
        compressDismissTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(dwell)) } catch { return }
            guard !Task.isCancelled, let self, self.compress.current?.id == job.id else { return }
            self.presenter.clearCompress()
            self.compress.beginNextAfterDismissal()
            self.updatePointer()
            self.presentPendingCompressIfIdle()
            self.presentPendingImageCompressIfIdle()
            self.presentNextNotificationIfIdle()
            self.presentNextBatteryAlertIfIdle()
            self.presentNextDeviceConnectAlertIfIdle()
        }
    }

    /// Explicit "Done"/"Cancel" card dismissal from the compress card.
    func handleCompressCardDismissRequested() {
        compressDismissTask?.cancel()
        compressDismissTask = nil
        presenter.clearCompress()
        compress.beginNextAfterDismissal()
        updatePointer()
        presentPendingCompressIfIdle()
        presentPendingImageCompressIfIdle()
        presentNextNotificationIfIdle()
        presentNextBatteryAlertIfIdle()
        presentNextDeviceConnectAlertIfIdle()
    }

    private func handleImageCompressChange(_ job: ImageCompressJob?) {
        guard let job else { return }
        if job.isTerminal {
            presentPendingImageCompressIfIdle()
            scheduleImageCompressCardDismissal(for: job)
        } else {
            imageCompressDismissTask?.cancel()
            imageCompressDismissTask = nil
            presentPendingImageCompressIfIdle()
        }
        updatePointer()
    }

    private func presentPendingImageCompressIfIdle() {
        guard let job = imageCompress.current else { return }
        guard presenter.quotaAlert == nil,
              presenter.note == nil,
              presenter.agentRequest == nil,
              presenter.batteryAlert == nil,
              presenter.compressJob == nil,
              activeQuotaAlert == nil,
              sessionCenter.activeRequest == nil else { return }
        showIsland()
        presenter.presentImageCompress(job)
        refreshVisibility()
    }

    private func scheduleImageCompressCardDismissal(for job: ImageCompressJob) {
        imageCompressDismissTask?.cancel()
        let dwell: TimeInterval = job.state == .completed ? 6 : 8
        imageCompressDismissTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(dwell)) } catch { return }
            guard !Task.isCancelled, let self, self.imageCompress.current?.id == job.id else { return }
            self.presenter.clearImageCompress()
            self.imageCompress.beginNextAfterDismissal()
            self.updatePointer()
            self.presentPendingCompressIfIdle()
            self.presentPendingImageCompressIfIdle()
            self.presentNextNotificationIfIdle()
            self.presentNextBatteryAlertIfIdle()
            self.presentNextDeviceConnectAlertIfIdle()
        }
    }

    /// Explicit "Done"/"Cancel" card dismissal from the image compress card.
    func handleImageCompressCardDismissRequested() {
        imageCompressDismissTask?.cancel()
        imageCompressDismissTask = nil
        presenter.clearImageCompress()
        imageCompress.beginNextAfterDismissal()
        updatePointer()
        presentPendingCompressIfIdle()
        presentPendingImageCompressIfIdle()
        presentNextNotificationIfIdle()
        presentNextBatteryAlertIfIdle()
        presentNextDeviceConnectAlertIfIdle()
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
        // Pi requests and compress jobs outrank notifications. Notifications
        // wait in their queue; quota alerts still preempt compress jobs.
        guard presenter.note == nil,
              sessionCenter.activeRequest == nil else { return }
        notificationQueue.discardStale(at: .now)
        let hasPendingQuotaAlert = notificationQueue.pending.contains { $0.quotaAlert != nil }
        let incomingPriority: IslandContentPriority = hasPendingQuotaAlert ? .quotaAlert : .reminderNotification
        let hasCompressJob = presenter.compressJob != nil || presenter.imageCompressJob != nil
        guard !IslandContentScheduler.shouldDelayNotification(
            agentRequestActive: presenter.agentRequest != nil,
            compressActive: hasCompressJob,
            dropTargeted: presenter.isFileDropTargeted,
            incoming: incomingPriority
        ) else { return }
        if presenter.batteryAlert != nil {
            // Alert notifications outrank battery alerts; reminders wait for
            // the battery dwell to finish.
            guard let peek = notificationQueue.pending.first, peek.priority == .alert else { return }
            batteryDismissTask?.cancel()
            presenter.clearBatteryAlert()
        }
        if presenter.deviceConnectionAlert != nil {
            // Alert notifications and quota alerts outrank device connect toasts;
            // reminders wait for the toast dwell to finish.
            guard let peek = notificationQueue.pending.first,
                  peek.priority == .alert || peek.quotaAlert != nil else { return }
            deviceConnectDismissTask?.cancel()
            deviceConnectDismissTask = nil
            presenter.clearDeviceConnectionAlert()
        }
        guard let next = hasCompressJob
            ? notificationQueue.dequeueQuotaAlert()
            : notificationQueue.dequeue() else {
            updatePointer()
            return
        }
        activeQuotaAlert = next.quotaAlert
        showIsland()
        let contentPriority: IslandContentPriority = next.quotaAlert != nil
            ? .quotaAlert
            : (next.priority == .alert ? .alertNotification : .reminderNotification)
        presenter.present(next.notification, quotaAlert: next.quotaAlert, priority: contentPriority)
        if next.quotaAlert == nil {
            presenter.recordHistory(next.notification)
        }
        refreshVisibility()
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
            self.presentPendingCompressIfIdle()
            self.presentPendingImageCompressIfIdle()
            self.presentNextBatteryAlertIfIdle()
            self.presentNextDeviceConnectAlertIfIdle()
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

    private func dismissCurrentNotificationFromUser() {
        dismissTask?.cancel()
        clearDismissalTiming()
        activeQuotaAlert = nil
        presenter.clear()
        updatePointer()
        DispatchQueue.main.async { [weak self] in
            self?.presentNextNotificationIfIdle()
            self?.presentPendingCompressIfIdle()
            self?.presentPendingImageCompressIfIdle()
            self?.presentNextBatteryAlertIfIdle()
            self?.presentNextDeviceConnectAlertIfIdle()
        }
    }

    /// Resizing the panel from inside a SwiftUI layout/preference pass makes
    /// NSHostingView's `windowDidLayout` resize the window reentrantly while the
    /// Pi request's NSScrollView is still laying out, which trips AppKit's
    /// layout-loop guard. Coalesce size changes and apply them on the next
    /// runloop turn instead.
    private func schedulePanelSizeUpdate() {
        guard !panelSizeUpdateScheduled else { return }
        panelSizeUpdateScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.panelSizeUpdateScheduled = false
            self.updatePanelSizeForContent()
        }
    }

    private func updatePanelSizeForContent() {
        guard let panel else { return }
        let screen = resolvedScreen() ?? panel.screen ?? NSScreen.main
        let maximumPanelWidth = maximumSurfaceWidth + Design.panelMargin
        let requestedPanelWidth = Design.expandedPanelWidth(
            surfaceWidth: presenter.presentationWidth(minimum: notchWidth, maximum: maximumSurfaceWidth),
            maximumSurfaceWidth: maximumSurfaceWidth
        )
        let width = min(requestedPanelWidth, maximumPanelWidth)
        // The window is a canvas, not the surface: the surface is drawn
        // top-aligned at `presenter.presentationHeight` (the one height source,
        // also used by the pointer hit test). This floor only keeps the window
        // tall enough for the tallest fallback surface (an agent request with
        // four questions is 435 pt) so the panel does not resize mid-transition.
        let maximumHeight = max(190, (screen?.visibleFrame.height ?? 530) - 40)
        let baseHeight = min(490, maximumHeight)
        let contentHeight = presenter.presentationHeight
        let height = min(max(baseHeight, contentHeight), maximumHeight)
        applyPanelFrame(width: width, height: height, screen: screen)
        updatePointer()
    }

    /// Locks the panel to an exact centered top-aligned frame so neither
    /// AppKit nor SwiftUI layout passes can shrink or shift it off the notch.
    private func applyPanelFrame(width: CGFloat, height: CGFloat, screen: NSScreen?) {
        guard let panel else { return }
        let size = NSSize(width: width, height: height)
        let origin: NSPoint
        if let screen {
            origin = NSPoint(
                x: (screen.frame.midX - width / 2).rounded(),
                y: screen.frame.maxY - height
            )
        } else {
            origin = NSPoint(x: panel.frame.origin.x, y: panel.frame.maxY - height)
        }
        let targetFrame = NSRect(origin: origin, size: size)
        panel.minSize = size
        panel.maxSize = size
        let current = panel.frame
        if abs(current.origin.x - targetFrame.origin.x) >= 0.5
            || abs(current.origin.y - targetFrame.origin.y) >= 0.5
            || abs(current.width - targetFrame.width) >= 0.5
            || abs(current.height - targetFrame.height) >= 0.5 {
            panel.setFrame(targetFrame, display: true)
        }
        panelWidth = width
        panelHeight = height
    }

    private func makePanel(width: CGFloat, height: CGFloat) -> NSPanel {
        let panel = PulauPanel(
            contentRect: NSRect(x: 0, y: 0, width: width, height: height),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.ignoresMouseEvents = true
        panel.acceptsMouseMovedEvents = true
        panel.isOpaque = false
        panel.hasShadow = false
        panel.animationBehavior = .none
        panel.backgroundColor = .clear
        panel.level = .statusBar
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.shouldActivateForKeyboard = { [weak self] in
            // Vault unlock/search, Clipboard search/navigation, Commands search/params, and Pi requests need keyboard input.
            guard let self else { return false }
            return self.presenter.agentRequest != nil
                || self.presenter.isVaultPageVisible
                || self.presenter.activeIdlePage == .clipboard
                || self.presenter.activeIdlePage == .commands
        }
        return panel
    }
}

/// A non-activating status panel that can still become key. Without this,
/// SwiftUI `TextField`s in Pi agent requests cannot take first responder.
private final class PulauPanel: NSPanel {
    var shouldActivateForKeyboard: (() -> Bool)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func becomeKey() {
        super.becomeKey()
        // Non-activating panels do not bring their agent process forward, but
        // text input needs an active application to receive keyboard events.
        if shouldActivateForKeyboard?() == true {
            NSApp.activate(ignoringOtherApps: true)
        }
    }
}

