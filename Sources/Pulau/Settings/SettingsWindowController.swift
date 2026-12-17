import AppKit
import SwiftUI

/// Singleton settings window with `.fullSizeContentView` for liquid glass
/// chrome on macOS 26. Owned by callers that hold the shared stores.
@MainActor
final class SettingsWindowController: NSWindowController, NSWindowDelegate {
    private static var shared: SettingsWindowController?

    static func show(tab: SettingsTab? = nil, watcher: NotificationWatcher) {
        if let tab { SettingsNavigation.shared.selectedTab = tab }
        if shared == nil { shared = SettingsWindowController(watcher: watcher, sessionCenter: watcher.sessionCenter) }
        shared?.showWindow(nil)
    }

    private let watcher: NotificationWatcher
    private let sessionCenter: PiSessionCenterStore

    private init(watcher: NotificationWatcher, sessionCenter: PiSessionCenterStore) {
        self.watcher = watcher
        self.sessionCenter = sessionCenter
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: CGSize(width: 760, height: 590)),
            styleMask: [
                .titled,
                .closable,
                .resizable,
                .miniaturizable,
                .fullSizeContentView, // Required for transparent sidebar material
            ],
            backing: .buffered,
            defer: false
        )
        super.init(window: window)
        window.title = "Pulau Settings"
        window.titleVisibility = .visible
        window.toolbarStyle = .unified
        window.isMovableByWindowBackground = true
        window.setFrameAutosaveName("PulauSettingsWindow")
        window.minSize = NSSize(width: 620, height: 460)
        window.center()
        window.delegate = self
        window.contentViewController = NSHostingController(rootView: SettingsView(watcher: watcher, sessionCenter: sessionCenter))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func showWindow(_ sender: Any?) {
        let wasVisible = window?.isVisible == true
        super.showWindow(sender)
        window?.makeKeyAndOrderFront(nil)
        if !wasVisible { AppActivationPolicy.enter() }
    }

    func windowWillClose(_ notification: Notification) {
        AppActivationPolicy.leave()
        Self.shared = nil
    }
}
