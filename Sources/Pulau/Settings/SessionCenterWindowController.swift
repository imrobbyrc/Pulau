import AppKit
import SwiftUI

@MainActor
final class SessionCenterWindowController: NSWindowController, NSWindowDelegate {
    private static var shared: SessionCenterWindowController?

    static func show(store: PiSessionCenterStore) {
        if shared == nil { shared = SessionCenterWindowController(store: store) }
        shared?.showWindow(nil)
    }

    private init(store: PiSessionCenterStore) {
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: CGSize(width: 860, height: 600)),
            styleMask: [.titled, .closable, .resizable, .miniaturizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        super.init(window: window)
        window.title = "Pulau Sessions"
        window.titleVisibility = .visible
        window.toolbarStyle = .automatic
        window.isMovableByWindowBackground = true
        window.setFrameAutosaveName("PulauSessionsWindow")
        window.minSize = NSSize(width: 720, height: 480)
        window.center()
        window.delegate = self
        window.contentViewController = NSHostingController(rootView: SessionCenterView(store: store))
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
