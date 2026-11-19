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

@Test func notificationQueueCanRequeuePreemptedBanner() {
    var queue = PulauNotificationQueue()
    let note = PulauNotification(app: "mail", title: "New message", body: "Hello")
    let added = queue.enqueue(note, priority: .reminder)
    let current = queue.dequeue()
    guard let current else {
        Issue.record("Expected an enqueued reminder")
        return
    }

    queue.requeue(current)

    #expect(added)
    #expect(queue.dequeue() == current)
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
