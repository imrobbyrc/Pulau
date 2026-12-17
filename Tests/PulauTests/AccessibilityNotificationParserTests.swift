import Foundation
import Testing
@testable import Pulau

@Test func accessibilityParserReadsBannerFieldsAndStableIdentifier() {
    let notification = AccessibilityNotificationParser.parse(
        description: "Slack, Project update, New comment",
        identifiedText: ["title": "Project update", "subtitle": "New comment", "body": "Open the thread"],
        staticText: [],
        identifier: "banner-42",
        elementHash: 7
    )

    #expect(notification?.app == "Slack")
    #expect(notification?.title == "Project update")
    #expect(notification?.body == "New comment\nOpen the thread")
    #expect(notification?.id == "ax:banner-42#7")
    // The same banner element across sweeps keeps one queue id.
    #expect(AccessibilityNotificationParser.notificationID(identifier: "banner-42", elementHash: 7)
        == AccessibilityNotificationParser.notificationID(identifier: "banner-42", elementHash: 7))
}

@Test func accessibilityParserFallsBackToStaticTextOrder() {
    let notification = AccessibilityNotificationParser.parse(
        description: "Mail, Password reset",
        identifiedText: [:],
        staticText: ["Password reset", "Reset your password"],
        identifier: nil,
        elementHash: 5
    )

    #expect(notification?.app == "Mail")
    #expect(notification?.title == "Password reset")
    #expect(notification?.body == "Reset your password")
    #expect(notification?.id == "ax:5")
}

@Test func accessibilityParserGivesIdentifierlessConcurrentBannersDistinctQueueIDs() throws {
    // Two distinct simultaneous banners with identical content and no
    // AX identifier: each parses to a stable, element-based queue id rather
    // than nil, so the queue cannot collapse them onto the payload
    // fingerprint (dropping the second banner while acceptance still claims
    // it was mirrored and its native host gets parked).
    let first = try #require(AccessibilityNotificationParser.parse(
        description: "Mail, Password reset",
        identifiedText: [:],
        staticText: ["Password reset", "Reset your password"],
        identifier: nil,
        elementHash: 5
    ))
    let second = try #require(AccessibilityNotificationParser.parse(
        description: "Mail, Password reset",
        identifiedText: [:],
        staticText: ["Password reset", "Reset your password"],
        identifier: nil,
        elementHash: 9
    ))
    #expect(first.id == "ax:5")
    #expect(second.id == "ax:9")

    var queue = PulauNotificationQueue()
    let now = Date()
    let addedFirst = queue.enqueue(first, priority: .reminder, at: now)
    let addedSecond = queue.enqueue(second, priority: .reminder, at: now.addingTimeInterval(0.1))
    // Repeated observations of the same banner element stay deduplicated.
    let replay = queue.enqueue(first, priority: .reminder, at: now.addingTimeInterval(0.2))
    #expect(addedFirst && addedSecond && !replay)
    let firstOut = queue.dequeue()
    let secondOut = queue.dequeue()
    #expect(firstOut?.notification == first)
    #expect(secondOut?.notification == second)
}

@Test func accessibilityParserRejectsUnreadableOrEmptyBanner() {
    #expect(AccessibilityNotificationParser.parse(
        description: "", identifiedText: [:], staticText: [], identifier: "empty", elementHash: 1
    ) == nil)
    #expect(AccessibilityNotificationParser.parse(
        description: "Mail, ", identifiedText: [:], staticText: [], identifier: nil, elementHash: 1
    ) == nil)
}

@Test func accessibilityAppIdentityResolvesRunningAppsThenPersistedApps() {
    let knownApps: [(bundleID: String, displayName: String)] = [
        (bundleID: "com.tinyspeck.slackmacgap", displayName: "Slack"),
    ]
    // A unique running app resolves directly.
    #expect(AccessibilityNotificationParser.resolveAppIdentity(
        forDisplayName: "Slack",
        runningApps: [(localizedName: "Slack", bundleIdentifier: "com.tinyspeck.slackmacgap")],
        knownApps: []
    ) == .bundleID("com.tinyspeck.slackmacgap"))
    // Not running, but a persisted (previously seen) source app resolves the
    // identity, so a mute recorded under its bundle ID applies.
    #expect(AccessibilityNotificationParser.resolveAppIdentity(
        forDisplayName: "slack",
        runningApps: [(localizedName: "Finder", bundleIdentifier: "com.apple.finder")],
        knownApps: knownApps
    ) == .bundleID("com.tinyspeck.slackmacgap"))
    // A mute recorded under the bundle ID then holds for the not-running app.
    guard case .bundleID(let bundleID) = AccessibilityNotificationParser.resolveAppIdentity(
        forDisplayName: "Slack", runningApps: [], knownApps: knownApps
    ) else {
        Issue.record("expected a resolved bundle ID for a known not-running app")
        return
    }
    let filter = NotificationAppFilter(mutedBundleIDs: ["com.tinyspeck.slackmacgap"])
    #expect(!filter.isEnabled(for: bundleID))
}

@Test func accessibilityAppIdentityFailsVisibleWhenUnknownOrAmbiguous() {
    // Unknown app: no running or persisted identity matches.
    #expect(AccessibilityNotificationParser.resolveAppIdentity(
        forDisplayName: "Mystery App",
        runningApps: [(localizedName: "Finder", bundleIdentifier: "com.apple.finder")],
        knownApps: [(bundleID: "com.apple.mail", displayName: "Mail")]
    ) == .unresolved)
    // Ambiguous: two running apps share the display name.
    #expect(AccessibilityNotificationParser.resolveAppIdentity(
        forDisplayName: "Slack",
        runningApps: [
            (localizedName: "Slack", bundleIdentifier: "com.tinyspeck.slackmacgap"),
            (localizedName: "Slack", bundleIdentifier: "com.example.slack"),
        ],
        knownApps: []
    ) == .ambiguous)
    // Ambiguous: not running, and two persisted identities share the name.
    #expect(AccessibilityNotificationParser.resolveAppIdentity(
        forDisplayName: "Slack",
        runningApps: [],
        knownApps: [
            (bundleID: "com.tinyspeck.slackmacgap", displayName: "Slack"),
            (bundleID: "com.example.slack", displayName: "Slack"),
        ]
    ) == .ambiguous)
    // A running app with an unreadable bundle ID never resolves to a
    // display-name alias; it fails visible instead.
    #expect(AccessibilityNotificationParser.resolveAppIdentity(
        forDisplayName: "Weird",
        runningApps: [(localizedName: "Weird", bundleIdentifier: nil)],
        knownApps: []
    ) == .unresolved)
    // Empty names never resolve.
    #expect(AccessibilityNotificationParser.resolveAppIdentity(
        forDisplayName: " ", runningApps: [], knownApps: []
    ) == .unresolved)
}

@Test func accessibilityUnresolvedAppUsesDisplayNameOnlyIdentity() {
    // An iPhone Mirroring notification exposes the iPhone app's display name,
    // not a Mac bundle ID. With no conflicting Mac app identity it mirrors
    // under that cleaned display name, so its native banner can be suppressed.
    let identity = AccessibilityNotificationParser.resolveAppIdentity(
        forDisplayName: "\u{200E}Instagram\u{200E}",
        runningApps: [(localizedName: "Finder", bundleIdentifier: "com.apple.finder")],
        knownApps: [(bundleID: "com.apple.mail", displayName: "Mail")]
    )
    #expect(identity == .unresolved)
    let key = AccessibilityNotificationParser.sourceAppKey(
        forDisplayName: "\u{200E}Instagram\u{200E}", identity: identity
    )
    #expect(key == "Instagram")
    #expect(AccessibilityNotificationParser.sourceAppKey(forDisplayName: " ", identity: .unresolved) == nil)
    // A resolved Mac app keeps its stable bundle ID.
    #expect(AccessibilityNotificationParser.sourceAppKey(
        forDisplayName: "Slack", identity: .bundleID("com.tinyspeck.slackmacgap")
    ) == "com.tinyspeck.slackmacgap")
    // Ambiguous identities still fail visible.
    #expect(AccessibilityNotificationParser.sourceAppKey(forDisplayName: "Slack", identity: .ambiguous) == nil)
}

@Test func accessibilityAppIdentityAmbiguousWhenKnownAppConflictsWithRunningOne() {
    // One unique running app matches, but a persisted identity recorded under
    // the same display name carries a different bundle ID: the banner cannot
    // be pinned to one app. Resolving to the running app would bypass a mute
    // recorded under the known bundle ID, so the name must fail visible.
    #expect(AccessibilityNotificationParser.resolveAppIdentity(
        forDisplayName: "Slack",
        runningApps: [(localizedName: "Slack", bundleIdentifier: "com.tinyspeck.slackmacgap")],
        knownApps: [(bundleID: "com.example.slack", displayName: "Slack")]
    ) == .ambiguous)
    // Duplicate records for the same bundle ID collapse to one candidate and
    // stay unique, whether from running + persisted or persisted twice.
    #expect(AccessibilityNotificationParser.resolveAppIdentity(
        forDisplayName: "Slack",
        runningApps: [(localizedName: "Slack", bundleIdentifier: "com.tinyspeck.slackmacgap")],
        knownApps: [(bundleID: "com.tinyspeck.slackmacgap", displayName: "Slack")]
    ) == .bundleID("com.tinyspeck.slackmacgap"))
    #expect(AccessibilityNotificationParser.resolveAppIdentity(
        forDisplayName: "Slack",
        runningApps: [],
        knownApps: [
            (bundleID: "com.tinyspeck.slackmacgap", displayName: "Slack"),
            (bundleID: "com.tinyspeck.slackmacgap", displayName: "slack"),
        ]
    ) == .bundleID("com.tinyspeck.slackmacgap"))
}

@Test func concurrentBannersSharingIdentifierProduceDistinctQueueableIDs() {
    // Two concurrent banners share an AXIdentifier but are distinct elements.
    let first = AccessibilityNotificationParser.parse(
        description: "Mail, Password reset",
        identifiedText: [:],
        staticText: ["Password reset", "Reset your password"],
        identifier: "banner-42",
        elementHash: 7
    )
    let second = AccessibilityNotificationParser.parse(
        description: "Mail, New message",
        identifiedText: [:],
        staticText: ["New message", "You have mail"],
        identifier: "banner-42",
        elementHash: 9
    )

    #expect(first?.id != second?.id)
    var queue = PulauNotificationQueue()
    let now = Date()
    let firstAccepted = queue.enqueue(first!, priority: .reminder, at: now)
    let secondAccepted = queue.enqueue(second!, priority: .reminder, at: now)
    #expect(firstAccepted)
    #expect(secondAccepted)
    #expect(queue.pending.count == 2)
    // Repeated observation of the same banner element keeps one id and stays
    // deduplicated.
    let repeatAccepted = queue.enqueue(first!, priority: .reminder, at: now)
    #expect(!repeatAccepted)
}

@Test func bannerIdentityIsStablePerBannerAndDistinctAcrossBanners() {
    // Same identifier + element: stable across sweeps, including after the
    // queue's five-second deduplication window would have lapsed.
    #expect(AccessibilityNotificationParser.bannerIdentity(identifier: "banner-42", elementHash: 7)
        == AccessibilityNotificationParser.bannerIdentity(identifier: "banner-42", elementHash: 7))
    // Concurrent banners sharing an identifier stay distinct via element hash.
    #expect(AccessibilityNotificationParser.bannerIdentity(identifier: "banner-42", elementHash: 7)
        != AccessibilityNotificationParser.bannerIdentity(identifier: "banner-42", elementHash: 9))
    // No usable identifier: the observed element alone identifies the banner.
    #expect(AccessibilityNotificationParser.bannerIdentity(identifier: nil, elementHash: 5) == "ax-element:5")
    #expect(AccessibilityNotificationParser.bannerIdentity(identifier: " \u{200E}", elementHash: 5).hasPrefix("ax-element:"))
}

@Test func accessibilityModePersistsAndDefaultsToSQLite() {
    let suiteName = "PulauNotificationModeTests-\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suiteName)!
    defer { defaults.removePersistentDomain(forName: suiteName) }

    #expect(NotificationCaptureMode.load(from: defaults) == .sqlite)
    #expect(NotificationCaptureMode.sqlite.usesSQLitePolling)
    #expect(!NotificationCaptureMode.sqlite.requiresAccessibilityPermission)
    #expect(!NotificationCaptureMode.accessibility.usesSQLitePolling)
    #expect(NotificationCaptureMode.accessibility.requiresAccessibilityPermission)
    NotificationCaptureMode.accessibility.save(to: defaults)
    #expect(NotificationCaptureMode.load(from: defaults) == .accessibility)
}
