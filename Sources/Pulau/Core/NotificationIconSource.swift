import AppKit

@MainActor
enum NotificationIconSource: Equatable {
    case application(URL)
    case systemSymbol(String)

    static func resolve(bundleIdentifier: String) -> Self {
        if let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleIdentifier) {
            return .application(appURL)
        }
        // shortcut: unresolved apps get an iPhone glyph; switch to origin metadata if macOS exposes it.
        return .systemSymbol("iphone")
    }
}
