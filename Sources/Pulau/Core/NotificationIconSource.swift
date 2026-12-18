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

/// App icons are expensive to resolve on every SwiftUI body evaluation; cache
/// them for the lifetime of the process.
@MainActor
enum AppIconCache {
    private static var images: [String: NSImage] = [:]

    static func icon(for appURL: URL) -> NSImage {
        let key = appURL.path
        if let cached = images[key] { return cached }
        let image = NSWorkspace.shared.icon(forFile: key)
        images[key] = image
        return image
    }
}
