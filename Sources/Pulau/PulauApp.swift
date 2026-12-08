import AppKit
import ScreenCaptureKit
import SwiftUI

@main
struct PulauApp: App {
    @StateObject private var notifications: NotificationWatcher
    @StateObject private var glm: GLMUsageStore
    @StateObject private var codex: CodexUsageStore
    @StateObject private var sessionCenter: PiSessionCenterStore

    /// SwiftUI can construct the App struct more than once; shared stores keep a
    /// single NotificationWatcher (and a single island panel) alive.
    @MainActor
    enum SharedStores {
        static let glm = GLMUsageStore()
        static let codex = CodexUsageStore()
        static let sessionCenter = PiSessionCenterStore()
        static let geometryPreview = IslandGeometryPreviewStore()
        static let notifications = NotificationWatcher(glm: glm, codex: codex, sessionCenter: sessionCenter, geometryPreview: geometryPreview)
    }

    init() {
        _notifications = StateObject(wrappedValue: SharedStores.notifications)
        _glm = StateObject(wrappedValue: SharedStores.glm)
        _codex = StateObject(wrappedValue: SharedStores.codex)
        _sessionCenter = StateObject(wrappedValue: SharedStores.sessionCenter)
        Self.startE2EShotsIfRequested()
        Self.startE2EHoverIfRequested(notifications: SharedStores.notifications)
        Self.startE2EExpandIfRequested(notifications: SharedStores.notifications)
        Self.startE2EGeometryPreviewIfRequested(
            preview: SharedStores.geometryPreview,
            notifications: SharedStores.notifications
        )
    }

    var body: some Scene {
        MenuBarExtra("Pulau", systemImage: "bell.badge") {
            PulauMenuContent()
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
                    // Capture the status-level island panel, not the larger tuner window.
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

    /// Test hook: `--e2e-expand` expands the usage island after launch.
    @MainActor
    private static func startE2EExpandIfRequested(notifications: NotificationWatcher) {
        guard ProcessInfo.processInfo.arguments.contains("--e2e-expand") else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) {
            notifications.presenter.expandFromView()
        }
    }

    /// Test hook: `--e2e-geometry-preview` opens the tuner and starts its notch sample.
    @MainActor
    private static func startE2EGeometryPreviewIfRequested(
        preview: IslandGeometryPreviewStore,
        notifications: NotificationWatcher
    ) {
        guard ProcessInfo.processInfo.arguments.contains("--e2e-geometry-preview") else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
            IslandGeometryTunerWindowController.show(preview: preview, watcher: notifications)
        }
    }

}

private struct PulauMenuContent: View {
    var body: some View {
        Button("Sessions…") {
            SessionCenterWindowController.show(store: PulauApp.SharedStores.sessionCenter)
        }
        Button("Tune Island Geometry…") {
            IslandGeometryTunerWindowController.show(
                preview: PulauApp.SharedStores.geometryPreview,
                watcher: PulauApp.SharedStores.notifications
            )
        }
        Button("Settings…") {
            SettingsWindowController.show(tab: .notifications, watcher: PulauApp.SharedStores.notifications)
        }
        .keyboardShortcut(",")
        Divider()
        Button("Quit Pulau") { NSApplication.shared.terminate(nil) }
    }
}
