import Foundation

/// Canonical priority for content competing for the notch surface. Lower
/// ranks are shown only when no higher-ranked content is active.
enum IslandContentPriority: Int, Comparable, Sendable {
    case agentRequest = 400
    case quotaAlert = 300
    case alertNotification = 200
    case batteryAlert = 150
    case reminderNotification = 100
    case usage = 0

    static func < (lhs: Self, rhs: Self) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

struct IslandContentCandidate<Content: Identifiable> {
    let priority: IslandContentPriority
    let content: Content
    let date: Date

    static func top(_ candidates: [Self]) -> Content? {
        candidates
            .max { lhs, rhs in
                if lhs.priority != rhs.priority { return lhs.priority < rhs.priority }
                // Newest breaks ties within a priority.
                return lhs.date < rhs.date
            }?
            .content
    }
}

/// Pure rules used by the notch presenter and notification queue so UI and
/// tests agree on what may preempt what.
enum IslandContentScheduler {
    /// An incoming transient can interrupt the visible surface only when it
    /// outranks it. Equal priority does not preempt; it waits in its queue.
    static func canInterrupt(current: IslandContentPriority?, incoming: IslandContentPriority) -> Bool {
        guard let current else { return true }
        return incoming.rawValue > current.rawValue
    }

    /// Pi requests are never silently replaced by notifications. They remain
    /// pending in Session Center until answered, deferred, or withdrawn.
    static func shouldDelayNotification(agentRequestActive: Bool, incoming: IslandContentPriority) -> Bool {
        agentRequestActive && incoming <= .quotaAlert
    }
}
