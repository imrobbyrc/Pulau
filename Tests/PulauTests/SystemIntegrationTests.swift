import Foundation
import Testing
@testable import Pulau

@Test func menuBarStatusPrioritizesPendingRequestsThenCaptureState() {
    #expect(IslandMenuBarStatus(isListening: true, isPaused: false, pendingRequestCount: 0) == .listening)
    #expect(IslandMenuBarStatus(isListening: true, isPaused: true, pendingRequestCount: 0) == .paused)
    #expect(IslandMenuBarStatus(isListening: false, isPaused: false, pendingRequestCount: 0) == .off)
    #expect(IslandMenuBarStatus(isListening: false, isPaused: true, pendingRequestCount: 0) == .off)
    #expect(IslandMenuBarStatus(isListening: true, isPaused: true, pendingRequestCount: 2) == .pendingRequest(2))
    #expect(IslandMenuBarStatus(isListening: false, isPaused: false, pendingRequestCount: 1) == .pendingRequest(1))

    #expect(IslandMenuBarStatus.listening.symbolName == "bell.badge")
    #expect(IslandMenuBarStatus.paused.symbolName == "bell.slash.fill")
    #expect(IslandMenuBarStatus.off.symbolName == "bell")
    #expect(IslandMenuBarStatus.pendingRequest(3).symbolName == "exclamationmark.bubble.fill")
    #expect(IslandMenuBarStatus.pendingRequest(1).accessibilityLabel == "Pulau, 1 pending Pi request")
    #expect(IslandMenuBarStatus.pendingRequest(3).accessibilityLabel == "Pulau, 3 pending Pi requests")
}

@Test func pauseOptionsResolveOneHourAndTomorrowMorning() throws {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = try #require(TimeZone(identifier: "UTC"))
    let now = try #require(calendar.date(from: DateComponents(
        year: 2026, month: 12, day: 17, hour: 22, minute: 30
    )))

    let oneHour = NotificationPauseOption.oneHour.deadline(from: now, calendar: calendar)
    let tomorrow = NotificationPauseOption.untilTomorrow.deadline(from: now, calendar: calendar)
    let expectedTomorrow = try #require(calendar.date(from: DateComponents(
        year: 2026, month: 12, day: 18, hour: 8
    )))

    #expect(oneHour == now.addingTimeInterval(3600))
    #expect(tomorrow == expectedTomorrow)

    let sameDay = NotificationPauseStatus.text(until: now.addingTimeInterval(3600), now: now, calendar: calendar)
    let nextDay = NotificationPauseStatus.text(until: expectedTomorrow, now: now, calendar: calendar)
    #expect(sameDay.hasPrefix("Paused until "))
    #expect(!sameDay.hasPrefix("Paused until tomorrow"))
    #expect(nextDay.hasPrefix("Paused until tomorrow at "))
}

@Test func fullscreenKeepsImportantContentVisible() {
    #expect(!IslandVisibilityPolicy.shouldShow(
        hasDisplay: true, isLocked: false, isSleeping: false,
        isFullscreen: true, hideInFullscreen: true
    ))
    #expect(IslandVisibilityPolicy.shouldShow(
        hasDisplay: true, isLocked: false, isSleeping: false,
        isFullscreen: true, hideInFullscreen: true, hasImportantContent: true
    ))
    #expect(!IslandVisibilityPolicy.shouldShow(
        hasDisplay: true, isLocked: true, isSleeping: false,
        isFullscreen: false, hideInFullscreen: true, hasImportantContent: true
    ))
}

@Test func pausingDropsQueuedNotificationsButKeepsQuotaAlerts() {
    var queue = PulauNotificationQueue()
    let note = PulauNotification(app: "mail", title: "Mail", body: "")
    let quota = QuotaAlert(provider: .codex, remaining: 12)

    let addedNote = queue.enqueue(note, priority: .reminder)
    let addedQuota = queue.enqueue(
        PulauNotification(app: "Codex", title: "Quota", body: ""),
        priority: .alert,
        quotaAlert: quota
    )
    #expect(addedNote && addedQuota)
    queue.removePendingNotifications()

    let remaining = queue.dequeue()
    #expect(remaining?.quotaAlert == quota)
    #expect(queue.dequeue() == nil)
}

@MainActor
@Test func globalShortcutTogglesIdleIslandAndLeavesTransientContentAlone() {
    let presenter = BannerPresenter()
    presenter.toggleExpanded()
    #expect(presenter.state == .full)
    presenter.toggleExpanded()
    #expect(presenter.state == .collapsed)

    presenter.present(PulauNotification(app: "mail", title: "Mail", body: ""))
    presenter.toggleExpanded()
    #expect(presenter.state == .collapsed)
}

@Test func globalShortcutLabelsCoverBothActions() {
    #expect(GlobalShortcut.allCases == [.toggleIsland, .openSessionCenter])
    #expect(GlobalShortcut.toggleIsland.shortcutLabel == "⌃⌥I")
    #expect(GlobalShortcut.openSessionCenter.shortcutLabel == "⌃⌥S")
}

@Test func systemPreferencesPersistShortcutsAndPauseDeadline() throws {
    let suite = "PulauTests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let preferences = IslandPreferences(defaults: defaults)
    #expect(preferences.globalShortcutsEnabled)
    #expect(preferences.notificationPauseUntil == nil)

    let deadline = Date(timeIntervalSince1970: 1_800_000_000)
    preferences.globalShortcutsEnabled = false
    preferences.notificationPauseUntil = deadline

    let reloaded = IslandPreferences(defaults: defaults)
    #expect(!reloaded.globalShortcutsEnabled)
    #expect(reloaded.notificationPauseUntil == deadline)

    reloaded.notificationPauseUntil = nil
    #expect(defaults.object(forKey: "notificationPauseUntil") == nil)
}

@Test func settingsNavigationHistorySupportsBackForwardAndTruncation() {
    var history = SettingsNavigationHistory()
    #expect(history.current == nil)
    #expect(!history.canGoBack)
    #expect(!history.canGoForward)
    #expect(history.goBack() == nil)
    #expect(history.goForward() == nil)

    history.record(.notifications)
    history.record(.island)
    history.record(.island)
    #expect(history.tabs == [.notifications, .island])
    #expect(history.current == .island)
    #expect(history.canGoBack)
    #expect(!history.canGoForward)

    #expect(history.goBack() == .notifications)
    #expect(history.current == .notifications)
    #expect(!history.canGoBack)
    #expect(history.canGoForward)

    history.record(.permissions)
    #expect(history.tabs == [.notifications, .permissions])
    #expect(history.current == .permissions)
    #expect(!history.canGoForward)

    history.record(.about)
    #expect(history.goBack() == .permissions)
    #expect(history.goForward() == .about)
    #expect(history.goForward() == nil)
}
