import AppKit
import SwiftUI

@MainActor
final class IslandGeometryTunerWindowController: NSWindowController, NSWindowDelegate {
    private static var shared: IslandGeometryTunerWindowController?
    private let watcher: NotificationWatcher

    static func show(preview: IslandGeometryPreviewStore, watcher: NotificationWatcher) {
        if shared == nil {
            shared = IslandGeometryTunerWindowController(preview: preview, watcher: watcher)
        }
        shared?.showWindow(nil)
    }

    private init(preview: IslandGeometryPreviewStore, watcher: NotificationWatcher) {
        self.watcher = watcher
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: CGSize(width: 500, height: 540)),
            styleMask: [.titled, .closable, .resizable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        super.init(window: window)
        window.title = "Island Geometry Preview"
        window.isMovableByWindowBackground = true
        window.minSize = NSSize(width: 460, height: 480)
        window.center()
        window.delegate = self
        window.contentViewController = NSHostingController(
            rootView: IslandGeometryTunerView(preview: preview, watcher: watcher)
        )
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func showWindow(_ sender: Any?) {
        let wasVisible = window?.isVisible == true
        super.showWindow(sender)
        window?.makeKeyAndOrderFront(nil)
        if !wasVisible {
            AppActivationPolicy.enter()
            watcher.startGeometryPreview()
        }
    }

    func windowWillClose(_ notification: Notification) {
        watcher.stopGeometryPreview(status: "Preview stopped; Pulau’s normal island is restored.")
        AppActivationPolicy.leave()
        Self.shared = nil
    }
}
