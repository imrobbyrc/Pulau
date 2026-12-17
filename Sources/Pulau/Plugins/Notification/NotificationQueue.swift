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
        at date: Date = .now
    ) -> Bool {
        recentlySeen = recentlySeen.filter { date.timeIntervalSince($0.value) >= 0 && date.timeIntervalSince($0.value) < deduplicationWindow }
        let key = notification.id.map(DeduplicationKey.id) ?? .fingerprint(
            Fingerprint(app: notification.app, title: notification.title, body: notification.body)
        )
        if let lastSeen = recentlySeen[key], date.timeIntervalSince(lastSeen) < deduplicationWindow {
            return false
        }
        recentlySeen[key] = date

        insert(QueuedPulauNotification(notification: notification, priority: priority, quotaAlert: quotaAlert))
        return true
    }

    mutating func dequeue() -> QueuedPulauNotification? {
        pending.isEmpty ? nil : pending.removeFirst()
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
}
