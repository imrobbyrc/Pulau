import AppKit
import ScreenCaptureKit
import SwiftUI

@main
struct PulauApp: App {
    @StateObject private var notifications: NotificationWatcher
    @StateObject private var glm: GLMUsageStore
    @StateObject private var codex: CodexUsageStore
    @StateObject private var claude: ClaudeUsageStore
    @StateObject private var antigravity: AGYUsageStore
    @StateObject private var sessionCenter: PiSessionCenterStore
    @StateObject private var devices: DeviceBatteryStore
    @StateObject private var compress: VideoCompressStore
    @StateObject private var imageCompress: ImageCompressStore
    @StateObject private var shelf: FileShelfStore
    @StateObject private var vault: BitwardenVaultStore
    @StateObject private var clipboard: ClipboardHistoryStore
    @StateObject private var commands: CommandSnippetsStore
    @StateObject private var keepAwake: KeepAwakeStore

    /// SwiftUI can construct the App struct more than once; shared stores keep a
    /// single NotificationWatcher (and a single island panel) alive.
    @MainActor
    enum SharedStores {
        static let glm = GLMUsageStore()
        static let codex = CodexUsageStore()
        static let claude = ClaudeUsageStore()
        static let antigravity = AGYUsageStore()
        static let vault = BitwardenVaultStore()
        static let clipboard = ClipboardHistoryStore()
        static let commands = CommandSnippetsStore()
        static let sessionCenter = PiSessionCenterStore(vault: vault)
        static let devices = DeviceBatteryStore()
        static let keepAwake = KeepAwakeStore(sessionCenter: sessionCenter, devices: devices)
        static let compress = VideoCompressStore()
        static let imageCompress = ImageCompressStore()
        static let shelf = FileShelfStore()
        static let notifications = NotificationWatcher(
            glm: glm,
            codex: codex,
            claude: claude,
            antigravity: antigravity,
            sessionCenter: sessionCenter,
            devices: devices,
            compress: compress,
            imageCompress: imageCompress,
            shelf: shelf,
            vault: vault,
            clipboard: clipboard,
            commands: commands,
            keepAwake: keepAwake
        )
    }

    init() {
        _notifications = StateObject(wrappedValue: SharedStores.notifications)
        _glm = StateObject(wrappedValue: SharedStores.glm)
        _codex = StateObject(wrappedValue: SharedStores.codex)
        _claude = StateObject(wrappedValue: SharedStores.claude)
        _antigravity = StateObject(wrappedValue: SharedStores.antigravity)
        _sessionCenter = StateObject(wrappedValue: SharedStores.sessionCenter)
        _devices = StateObject(wrappedValue: SharedStores.devices)
        _compress = StateObject(wrappedValue: SharedStores.compress)
        _imageCompress = StateObject(wrappedValue: SharedStores.imageCompress)
        _shelf = StateObject(wrappedValue: SharedStores.shelf)
        _vault = StateObject(wrappedValue: SharedStores.vault)
        _clipboard = StateObject(wrappedValue: SharedStores.clipboard)
        _commands = StateObject(wrappedValue: SharedStores.commands)
        _keepAwake = StateObject(wrappedValue: SharedStores.keepAwake)
        Self.startE2EShotsIfRequested()
        Self.startE2EHoverIfRequested(notifications: SharedStores.notifications)
        Self.startE2EExpandIfRequested(notifications: SharedStores.notifications)
        Self.startE2EVaultIfRequested(notifications: SharedStores.notifications)
        Self.startSettingsIfRequested(notifications: SharedStores.notifications)
    }

    var body: some Scene {
        let status = IslandMenuBarStatus(
            isListening: notifications.isListening,
            isPaused: notifications.isPaused,
            pendingRequestCount: sessionCenter.pendingRequests.count
        )
        MenuBarExtra {
            PulauMenuContent(
                notifications: notifications,
                sessionCenter: sessionCenter,
                keepAwake: keepAwake
            )
        } label: {
            Image(systemName: status.symbolName)
                .accessibilityLabel(status.accessibilityLabel)
        }
    }

    /// Test hook: `--e2e-shots <dir>` renders every visible app window to that
    /// directory, so E2E can verify UI without Screen Recording permission.
    @MainActor
    private static func startE2EShotsIfRequested() {
        let arguments = ProcessInfo.processInfo.arguments
        guard let index = arguments.firstIndex(of: "--e2e-shots"), arguments.indices.contains(index + 1) else { return }
        let directory = URL(fileURLWithPath: arguments[index + 1], isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        Timer.scheduledTimer(withTimeInterval: 1.2, repeats: true) { _ in
            MainActor.assumeIsolated {
                let cgWindows = (CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as NSArray?) as? [[CFString: Any]] ?? []
                for (number, window) in NSApplication.shared.windows.enumerated() where window.isVisible {
                    guard let view = window.contentView else { continue }
                    let bounds = view.bounds
                    guard bounds.width > 1, bounds.height > 1 else { continue }
                    let kind = window is NSPanel ? "panel" : "window"
                    if let rep = view.bitmapImageRepForCachingDisplay(in: bounds) {
                        view.cacheDisplay(in: bounds, to: rep)
                        if let data = rep.representation(using: .png, properties: [:]) {
                            try? data.write(to: directory.appendingPathComponent("\(number)-\(kind).png"))
                        }
                    }
                    // Capture the status-level island panel.
                    let panelEntry = cgWindows.compactMap { entry -> (area: Double, number: NSNumber)? in
                        guard (entry[kCGWindowOwnerName as CFString] as? String) == "Pulau",
                              let layer = (entry[kCGWindowLayer as CFString] as? NSNumber)?.intValue,
                              layer > 0,
                              let b = (entry[kCGWindowBounds as CFString] as? NSDictionary) as? [String: NSNumber] else { return nil }
                        let area = (b["Width"]?.doubleValue ?? 0) * (b["Height"]?.doubleValue ?? 0)
                        guard area > 100_000 else { return nil }
                        guard let n = entry[kCGWindowNumber as CFString] as? NSNumber else { return nil }
                        return (area, n)
                    }.max { $0.area < $1.area }
                    try? "\(cgWindows.count) cg \(panelEntry?.area ?? -1)".write(to: directory.appendingPathComponent("live-debug.txt"), atomically: true, encoding: .utf8)
                    if let windowNumber = panelEntry?.number {
                        Task { [number, directory] in
                            await Self.writeLiveCapture(windowNumber: CGWindowID(windowNumber.uint32Value),
                                                        index: number, directory: directory)
                        }
                    }
                }
            }
        }
    }

    /// ScreenCaptureKit replacement for CGWindowListCreateImage (unavailable on macOS 26+ targets).
    private static func writeLiveCapture(windowNumber: CGWindowID, index: Int, directory: URL) async {
        guard let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true),
              let scWindow = content.windows.first(where: { $0.windowID == windowNumber }) else { return }
        let filter = SCContentFilter(desktopIndependentWindow: scWindow)
        let config = SCStreamConfiguration()
        config.width = max(Int(scWindow.frame.width * 2), 1)
        config.height = max(Int(scWindow.frame.height * 2), 1)
        guard let image = try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config) else { return }
        let rep = NSBitmapImageRep(cgImage: image)
        if let data = rep.representation(using: .png, properties: [:]) {
            try? data.write(to: directory.appendingPathComponent("\(index)-live.png"))
        }
    }

    /// Test hook: `--e2e-hover` expands the island for screenshots.
    @MainActor
    private static func startE2EHoverIfRequested(notifications: NotificationWatcher) {
        guard ProcessInfo.processInfo.arguments.contains("--e2e-hover") else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) {
            notifications.presenter.expandFromView()
        }
    }

    /// Test hook: `--open-settings` opens the settings window after launch.
    @MainActor
    private static func startSettingsIfRequested(notifications: NotificationWatcher) {
        guard ProcessInfo.processInfo.arguments.contains("--open-settings") else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            SettingsWindowController.show(tab: .notifications, watcher: notifications)
        }
    }

    /// Test hook: `--e2e-expand` expands the usage island after launch.
    @MainActor
    private static func startE2EExpandIfRequested(notifications: NotificationWatcher) {
        guard ProcessInfo.processInfo.arguments.contains("--e2e-expand") else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) {
            notifications.presenter.expandFromView()
        }
    }

    /// Test hook: `--e2e-vault` expands the island onto the Bitwarden vault
    /// page after launch (enabled first so the page is reachable).
    @MainActor
    private static func startE2EVaultIfRequested(notifications: NotificationWatcher) {
        guard ProcessInfo.processInfo.arguments.contains("--e2e-vault") else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) {
            notifications.vault.isEnabled = true
            notifications.presenter.expandFromView()
            notifications.presenter.setVaultPageVisible(true)
        }
    }

}

private struct PulauMenuContent: View {
    @ObservedObject var notifications: NotificationWatcher
    @ObservedObject var sessionCenter: PiSessionCenterStore
    @ObservedObject var keepAwake: KeepAwakeStore

    var body: some View {
        Button(sessionsLabel) {
            SessionCenterWindowController.show(store: sessionCenter)
        }
        Divider()
        if notifications.isPaused {
            Text(notifications.pauseStatusText)
            Button("Resume Mirroring") {
                notifications.resumeNotifications()
            }
        } else {
            Button("Pause Mirroring for 1 Hour") {
                notifications.pauseNotifications(.oneHour)
            }
            .disabled(!notifications.isListening)
            Button("Pause Mirroring Until Tomorrow") {
                notifications.pauseNotifications(.untilTomorrow)
            }
            .disabled(!notifications.isListening)
        }
        if keepAwake.isEnabled {
            Divider()
            Menu(keepAwakeMenuLabel) {
                Text(keepAwake.statusDetail(at: Date()))
                    .disabled(true)
                Divider()
                if keepAwake.isManualActive {
                    Button("Turn Off Manual") {
                        keepAwake.deactivateManual()
                    }
                }
                ForEach(KeepAwakeManualDuration.allCases) { duration in
                    Button(manualDurationLabel(for: duration)) {
                        keepAwake.activateManual(duration)
                    }
                }
                Divider()
                Toggle("Auto for Rex & Pi Agents", isOn: $keepAwake.autoAgentEnabled)
            }
        }
        Divider()
        Button("Settings…") {
            SettingsWindowController.show(watcher: notifications)
        }
        .keyboardShortcut(",")
        Divider()
        Button("Quit Pulau") { NSApplication.shared.terminate(nil) }
    }

    private var sessionsLabel: String {
        let count = sessionCenter.pendingRequests.count
        return count > 0 ? "Sessions (\(count) pending)…" : "Sessions…"
    }

    private var keepAwakeMenuLabel: String {
        keepAwake.isAwake ? "Keep Awake (\(keepAwake.statusTitle))" : "Keep Awake"
    }

    private func manualDurationLabel(for duration: KeepAwakeManualDuration) -> String {
        keepAwake.manualDuration == duration
            ? "✓ \(duration.displayName)"
            : duration.displayName
    }
}
