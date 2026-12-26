import Foundation

struct NotificationAppFilter: Equatable {
    private(set) var mutedBundleIDs: Set<String>

    init(mutedBundleIDs: Set<String> = []) {
        self.mutedBundleIDs = mutedBundleIDs
    }

    func isEnabled(for bundleID: String) -> Bool {
        !mutedBundleIDs.contains(bundleID)
    }

    mutating func setEnabled(_ enabled: Bool, for bundleID: String) {
        if enabled { mutedBundleIDs.remove(bundleID) }
        else { mutedBundleIDs.insert(bundleID) }
    }
}

enum PulauNotificationPriority: Int, Comparable {
    case reminder
    case alert

    static func < (lhs: Self, rhs: Self) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

struct QueuedPulauNotification: Equatable {
    let notification: PulauNotification
    let priority: PulauNotificationPriority
    let quotaAlert: QuotaAlert?
    let enqueuedAt: Date
}

enum NotificationQueuePolicy {
    /// Keeps memory and catch-up bursts bounded; alerts survive longer than
    /// reminders when the limit is reached.
    static let maxPending = 20
    /// Notifications older than this are stale and skipped instead of being
    /// replayed after sleep, lock, or a long backlog.
    static let staleAfter: TimeInterval = 120
}

extension PulauNotification {
    /// Delivery time is only known for persisted captures; live Accessibility
    /// observations are accepted as they appear.
    func isStale(at date: Date = .now, maxAge: TimeInterval = NotificationQueuePolicy.staleAfter) -> Bool {
        guard let deliveredAt else { return false }
        return date.timeIntervalSince(deliveredAt) > maxAge
    }
}

enum NotificationPresentationTiming {
    static let soloDwellSeconds: TimeInterval = 6
    static let burstDwellSeconds: TimeInterval = 2.5

    static func dwellSeconds(pendingCount: Int, isQuotaAlert: Bool = false) -> TimeInterval {
        isQuotaAlert || pendingCount == 0 ? soloDwellSeconds : burstDwellSeconds
    }

    static func burstTimeRemaining(presentedAt: Date, now: Date, pendingCount: Int) -> TimeInterval? {
        guard pendingCount > 0 else { return nil }
        return max(0, burstDwellSeconds - now.timeIntervalSince(presentedAt))
    }
}

struct PulauNotificationQueue {
    private struct Fingerprint: Hashable {
        let app: String
        let title: String
        let body: String
    }

    private enum DeduplicationKey: Hashable {
        case id(String)
        case fingerprint(Fingerprint)
    }

    private(set) var pending: [QueuedPulauNotification] = []
    private var recentlySeen: [DeduplicationKey: Date] = [:]
    // Synthetic notifications lack stable IDs, so payload fingerprint is fallback.
    private let deduplicationWindow: TimeInterval = 5

    @discardableResult
    mutating func enqueue(
        _ notification: PulauNotification,
        priority: PulauNotificationPriority,
        quotaAlert: QuotaAlert? = nil,
        at date: Date = .now,
        deduplicate: Bool = true
    ) -> Bool {
        guard !notification.isStale(at: date) else { return false }
        guard accepts(notification, at: date, ignoringDeduplication: !deduplicate) else { return false }
        discardStale(at: date)
        insert(QueuedPulauNotification(
            notification: notification,
            priority: priority,
            quotaAlert: quotaAlert,
            enqueuedAt: date
        ))
        trimToMaximum()
        return true
    }

    /// Records deduplication state and returns whether this notification is
    /// new enough to mirror. Used both by `enqueue` and by the watcher when a
    /// live notification groups into the banner already on screen.
    mutating func accepts(
        _ notification: PulauNotification,
        at date: Date = .now,
        ignoringDeduplication: Bool = false
    ) -> Bool {
        recentlySeen = recentlySeen.filter { date.timeIntervalSince($0.value) >= 0 && date.timeIntervalSince($0.value) < deduplicationWindow }
        let key = notification.id.map(DeduplicationKey.id) ?? .fingerprint(
            Fingerprint(app: notification.app, title: notification.title, body: notification.body)
        )
        if !ignoringDeduplication,
           let lastSeen = recentlySeen[key],
           date.timeIntervalSince(lastSeen) < deduplicationWindow {
            return false
        }
        recentlySeen[key] = date
        return true
    }

    /// Drops pending entries past the stale window. Quota alerts are normally
    /// presented immediately, so they are subject to the same age limit.
    mutating func discardStale(at date: Date = .now, maxAge: TimeInterval = NotificationQueuePolicy.staleAfter) {
        pending.removeAll { date.timeIntervalSince($0.enqueuedAt) > maxAge }
    }

    mutating func dequeue() -> QueuedPulauNotification? {
        pending.isEmpty ? nil : pending.removeFirst()
    }

    mutating func dequeueQuotaAlert() -> QueuedPulauNotification? {
        guard let index = pending.firstIndex(where: { $0.quotaAlert != nil }) else { return nil }
        return pending.remove(at: index)
    }

    mutating func removePending(from bundleID: String) {
        pending.removeAll { $0.notification.app == bundleID }
    }

    /// Drops mirrored notifications while keeping Pulau's own quota alerts.
    mutating func removePendingNotifications() {
        pending.removeAll { $0.quotaAlert == nil }
    }

    private mutating func insert(_ item: QueuedPulauNotification) {
        if let index = pending.firstIndex(where: { $0.priority < item.priority }) {
            pending.insert(item, at: index)
        } else {
            pending.append(item)
        }
    }

    private mutating func trimToMaximum() {
        while pending.count > NotificationQueuePolicy.maxPending {
            if let index = pending.firstIndex(where: { $0.priority == .reminder && $0.quotaAlert == nil }) {
                pending.remove(at: index)
            } else if let index = pending.firstIndex(where: { $0.priority == .reminder }) {
                pending.remove(at: index)
            } else {
                pending.removeFirst()
            }
        }
    }
}
