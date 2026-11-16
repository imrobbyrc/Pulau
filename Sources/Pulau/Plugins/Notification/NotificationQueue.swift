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
}

struct PulauNotificationQueue {
    private struct Fingerprint: Hashable {
        let app: String
        let title: String
        let body: String
    }

    private(set) var pending: [QueuedPulauNotification] = []
    private var recentlySeen: [Fingerprint: Date] = [:]
    // shortcut: identical repeats in 5s may collapse; use stable notification IDs if macOS exposes them.
    private let deduplicationWindow: TimeInterval = 5

    @discardableResult
    mutating func enqueue(
        _ notification: PulauNotification,
        priority: PulauNotificationPriority,
        quotaAlert: QuotaAlert? = nil,
        at date: Date = .now
    ) -> Bool {
        recentlySeen = recentlySeen.filter { date.timeIntervalSince($0.value) >= 0 && date.timeIntervalSince($0.value) < deduplicationWindow }
        let fingerprint = Fingerprint(app: notification.app, title: notification.title, body: notification.body)
        if let lastSeen = recentlySeen[fingerprint], date.timeIntervalSince(lastSeen) < deduplicationWindow {
            return false
        }
        recentlySeen[fingerprint] = date

        insert(QueuedPulauNotification(notification: notification, priority: priority, quotaAlert: quotaAlert))
        return true
    }

    mutating func requeue(_ item: QueuedPulauNotification) {
        insert(item)
    }

    mutating func dequeue() -> QueuedPulauNotification? {
        pending.isEmpty ? nil : pending.removeFirst()
    }

    mutating func removePending(from bundleID: String) {
        pending.removeAll { $0.notification.app == bundleID }
    }

    private mutating func insert(_ item: QueuedPulauNotification) {
        if let index = pending.firstIndex(where: { $0.priority < item.priority }) {
            pending.insert(item, at: index)
        } else {
            pending.append(item)
        }
    }
}
