import Foundation
import Testing
@testable import Pulau

@Test func accessibilityParserReadsBannerFieldsAndStableIdentifier() {
    let notification = AccessibilityNotificationParser.parse(
        description: "Slack, Project update, New comment",
        identifiedText: ["title": "Project update", "subtitle": "New comment", "body": "Open the thread"],
        staticText: [],
        identifier: "banner-42"
    )

    #expect(notification?.app == "Slack")
    #expect(notification?.title == "Project update")
    #expect(notification?.body == "New comment\nOpen the thread")
    #expect(notification?.id == "ax:banner-42")
}

@Test func accessibilityParserFallsBackToStaticTextOrder() {
    let notification = AccessibilityNotificationParser.parse(
        description: "Mail, Password reset",
        identifiedText: [:],
        staticText: ["Password reset", "Reset your password"],
        identifier: nil
    )

    #expect(notification?.app == "Mail")
    #expect(notification?.title == "Password reset")
    #expect(notification?.body == "Reset your password")
    #expect(notification?.id == nil)
}

@Test func accessibilityParserRejectsUnreadableOrEmptyBanner() {
    #expect(AccessibilityNotificationParser.parse(
        description: "", identifiedText: [:], staticText: [], identifier: "empty"
    ) == nil)
    #expect(AccessibilityNotificationParser.parse(
        description: "Mail, ", identifiedText: [:], staticText: [], identifier: nil
    ) == nil)
}

@Test func accessibilityAppNameMapsToUniqueBundleIDAndFallsBackWhenAmbiguous() {
    #expect(AccessibilityNotificationParser.canonicalAppKey(
        forDisplayName: "Slack",
        runningApps: [(localizedName: "Slack", bundleIdentifier: "com.tinyspeck.slackmacgap")]
    ) == "com.tinyspeck.slackmacgap")
    #expect(AccessibilityNotificationParser.canonicalAppKey(
        forDisplayName: "Slack",
        runningApps: [
            (localizedName: "Slack", bundleIdentifier: "com.tinyspeck.slackmacgap"),
            (localizedName: "Slack", bundleIdentifier: "com.example.slack")
        ]
    ) == "Slack")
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
