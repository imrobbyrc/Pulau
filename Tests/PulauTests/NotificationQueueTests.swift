import Foundation
import Testing
@testable import Pulau

@Test func notificationQueuePrioritizesAlertsAndPreservesFIFO() {
    var queue = PulauNotificationQueue()
    let first = PulauNotification(app: "mail", title: "First", body: "")
    let urgent = PulauNotification(app: "codex", title: "Permission", body: "Allow")
    let second = PulauNotification(app: "mail", title: "Second", body: "")
    let now = Date()

    let addedFirst = queue.enqueue(first, priority: .reminder, at: now)
    let addedUrgent = queue.enqueue(urgent, priority: .alert, at: now.addingTimeInterval(0.1))
    let addedSecond = queue.enqueue(second, priority: .reminder, at: now.addingTimeInterval(0.2))
    #expect(addedFirst && addedUrgent && addedSecond)

    let nextUrgent = queue.dequeue()
    let nextFirst = queue.dequeue()
    let nextSecond = queue.dequeue()
    #expect(nextUrgent?.notification == urgent)
    #expect(nextFirst?.notification == first)
    #expect(nextSecond?.notification == second)
}

@Test func notificationQueueDeduplicatesSamePayloadForFiveSeconds() {
    var queue = PulauNotificationQueue()
    let note = PulauNotification(app: "mail", title: "New message", body: "Hello")
    let now = Date()

    let first = queue.enqueue(note, priority: .reminder, at: now)
    let duplicate = queue.enqueue(note, priority: .reminder, at: now.addingTimeInterval(4.9))
    let afterWindow = queue.enqueue(note, priority: .reminder, at: now.addingTimeInterval(5.1))
    #expect(first && !duplicate && afterWindow)
}

@Test func notificationQueueKeepsDistinctCapturedIDsWithSamePayload() {
    var queue = PulauNotificationQueue()
    let now = Date()
    let first = PulauNotification(app: "mail", title: "Same", body: "Body", id: "record-1")
    let second = PulauNotification(app: "mail", title: "Same", body: "Body", id: "record-2")

    let addedFirst = queue.enqueue(first, priority: .reminder, at: now)
    let addedSecond = queue.enqueue(second, priority: .reminder, at: now.addingTimeInterval(0.1))
    let replay = queue.enqueue(first, priority: .reminder, at: now.addingTimeInterval(0.2))

    #expect(addedFirst && addedSecond && !replay)
    #expect(queue.dequeue()?.notification == first)
    #expect(queue.dequeue()?.notification == second)
}

@Test func notificationQueueCanRemovePendingApp() {
    var queue = PulauNotificationQueue()
    let mail = PulauNotification(app: "mail", title: "Mail", body: "")
    let chat = PulauNotification(app: "chat", title: "Chat", body: "")

    let addedMail = queue.enqueue(mail, priority: .reminder)
    let addedChat = queue.enqueue(chat, priority: .reminder)
    queue.removePending(from: "mail")

    let remaining = queue.dequeue()
    let empty = queue.dequeue()
    #expect(addedMail && addedChat)
    #expect(remaining?.notification == chat)
    #expect(empty == nil)
}

@Test func notificationPresentationTimingAdaptsToBacklog() {
    let presentedAt = Date(timeIntervalSince1970: 100)

    #expect(NotificationPresentationTiming.dwellSeconds(pendingCount: 0) == 6)
    #expect(NotificationPresentationTiming.dwellSeconds(pendingCount: 1) == 2.5)
    #expect(NotificationPresentationTiming.dwellSeconds(pendingCount: 3, isQuotaAlert: true) == 6)
    #expect(NotificationPresentationTiming.burstTimeRemaining(
        presentedAt: presentedAt, now: presentedAt.addingTimeInterval(1), pendingCount: 1
    ) == 1.5)
    #expect(NotificationPresentationTiming.burstTimeRemaining(
        presentedAt: presentedAt, now: presentedAt.addingTimeInterval(3), pendingCount: 1
    ) == 0)
    #expect(NotificationPresentationTiming.burstTimeRemaining(
        presentedAt: presentedAt, now: presentedAt.addingTimeInterval(1), pendingCount: 0
    ) == nil)
}

@Test func notificationAppFilterMutesOnlyPulauCopy() {
    var filter = NotificationAppFilter()
    #expect(filter.isEnabled(for: "mail"))

    filter.setEnabled(false, for: "mail")

    #expect(!filter.isEnabled(for: "mail"))
    #expect(filter.isEnabled(for: "chat"))
}

@Test func notificationQueueRejectsStaleCatchUpByDeliveryTime() {
    var queue = PulauNotificationQueue()
    let deliveredAt = Date(timeIntervalSince1970: 3_000)
    let note = PulauNotification(
        app: "mail",
        title: "Old alert",
        body: "Delivered while asleep",
        id: "stale-note",
        deliveredAt: deliveredAt
    )

    let staleAccepted = queue.enqueue(note, priority: .reminder, at: deliveredAt.addingTimeInterval(121))
    #expect(!staleAccepted)
    #expect(queue.pending.isEmpty)
    let freshAccepted = queue.enqueue(note, priority: .reminder, at: deliveredAt.addingTimeInterval(119))
    #expect(freshAccepted)
    #expect(queue.pending.count == 1)
}

@Test func notificationQueueDiscardsStalePendingEntries() {
    var queue = PulauNotificationQueue()
    let now = Date(timeIntervalSince1970: 4_000)
    let old = PulauNotification(app: "mail", title: "Old", body: "", id: "old")
    let fresh = PulauNotification(app: "chat", title: "Fresh", body: "", id: "fresh")

    let addedOld = queue.enqueue(old, priority: .reminder, at: now)
    let addedFresh = queue.enqueue(fresh, priority: .reminder, at: now.addingTimeInterval(100))
    #expect(addedOld && addedFresh)

    queue.discardStale(at: now.addingTimeInterval(121))

    #expect(queue.pending.map(\.notification) == [fresh])
    #expect(queue.dequeue()?.notification == fresh)
}

@Test func notificationQueueBoundsPendingByDroppingRemindersFirst() {
    var queue = PulauNotificationQueue()
    let now = Date(timeIntervalSince1970: 5_000)
    var allAccepted = true

    for index in 0..<NotificationQueuePolicy.maxPending {
        allAccepted = queue.enqueue(
            PulauNotification(app: "mail", title: "Reminder \(index)", body: ""),
            priority: .reminder,
            at: now.addingTimeInterval(Double(index) * 0.01)
        ) && allAccepted
    }
    for index in 0..<3 {
        allAccepted = queue.enqueue(
            PulauNotification(app: "codex", title: "Alert \(index)", body: ""),
            priority: .alert,
            at: now.addingTimeInterval(1 + Double(index) * 0.01)
        ) && allAccepted
    }

    #expect(allAccepted)
    #expect(queue.pending.count == NotificationQueuePolicy.maxPending)
    let alerts = (0..<3).compactMap { _ in queue.dequeue() }
    #expect(alerts.map(\.priority) == [.alert, .alert, .alert])
    #expect(alerts.map(\.notification.title) == ["Alert 0", "Alert 1", "Alert 2"])
    #expect(queue.dequeue()?.notification.title == "Reminder 3")
}

@Test func notificationGroupingFoldsNewerContentAndCount() {
    let firstDate = Date(timeIntervalSince1970: 6_000)
    let secondDate = firstDate.addingTimeInterval(2)
    let first = PulauNotification(
        app: "mail",
        title: "First",
        body: "One",
        id: "note-1",
        deliveredAt: firstDate
    )
    let second = PulauNotification(
        app: "mail",
        title: "Second",
        body: "Two",
        id: "note-2",
        deliveredAt: secondDate
    )

    let grouped = first.grouped(with: second)

    #expect(grouped.app == "mail")
    #expect(grouped.title == "Second")
    #expect(grouped.body == "Two")
    #expect(grouped.id == "note-2")
    #expect(grouped.groupCount == 2)
    #expect(grouped.deliveredAt == secondDate)
    #expect(grouped.clipboardText == "Second\nTwo")
    #expect(grouped.grouped(with: second).groupCount == 3)
}

@Test func notificationQueueDequeueQuotaAlertExtractsOnlyQuotaAlert() {
    var queue = PulauNotificationQueue()
    let now = Date(timeIntervalSince1970: 7_000)
    let regularAlert = PulauNotification(app: "codex", title: "Permission", body: "Allow")
    let quotaNote = PulauNotification(app: "GLM", title: "5h limit: 20% left", body: "")
    let quota = QuotaAlert(provider: .glm, remaining: 20)
    let reminder = PulauNotification(app: "mail", title: "Mail", body: "Hello")

    let addedAlert = queue.enqueue(regularAlert, priority: .alert, at: now)
    let addedQuota = queue.enqueue(quotaNote, priority: .alert, quotaAlert: quota, at: now.addingTimeInterval(0.1))
    let addedReminder = queue.enqueue(reminder, priority: .reminder, at: now.addingTimeInterval(0.2))
    #expect(addedAlert && addedQuota && addedReminder)

    let extracted = queue.dequeueQuotaAlert()
    #expect(extracted?.quotaAlert == quota)
    #expect(extracted?.notification == quotaNote)
    #expect(queue.dequeueQuotaAlert() == nil)
    #expect(queue.dequeue()?.notification == regularAlert)
    #expect(queue.dequeue()?.notification == reminder)
}
