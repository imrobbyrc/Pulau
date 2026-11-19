import Foundation

/// Click-to-open target for a mirrored banner, resolved strictly by bundle
/// ID — the identity both SQLite and Accessibility capture pin to a
/// notification before it is accepted for mirroring. There is no
/// display-name fallback: an unresolvable identity must never open a
/// guessed app.
enum NotificationAppTarget: Equatable {
    /// The source app's on-disk URL, ready to launch/activate.
    case openable(URL)
    /// No app claims this bundle ID; the banner must keep its normal lifecycle.
    case unresolvable

    static func resolve(bundleID: String, urlForBundleID: (String) -> URL?) -> NotificationAppTarget {
        urlForBundleID(bundleID).map(Self.openable) ?? .unresolvable
    }
}
