// Content descriptor/registry model adapted from DynamicNotch
// (https://github.com/jackson-storm/DynamicNotch), GPL-3.0.
// See THIRD_PARTY_NOTICES.md.
import Foundation

/// Every kind of surface Pulau can place on the island. Content is described
/// by metadata (identity, stack grouping, priority, capabilities) rather than
/// by hard-coded presenter branches, so new activities can join the same
/// scheduler and presentation rules.
enum IslandContentKind: String, CaseIterable, Equatable, Hashable, Sendable {
    case agentRequest
    case quotaAlert
    case compressProgress
    case batteryCharging
    case batteryLow
    case batteryFull
    case deviceConnected
    case alertNotification
    case reminderNotification
    case usage
}

struct IslandContentDescriptor: Hashable, Sendable {
    let id: String
    let stackID: String
    let priority: IslandContentPriority
    let isExpandable: Bool
    let isRestorable: Bool
    let expandsOnTap: Bool
    let allowsPressScale: Bool
    let supportsMinimalPresentation: Bool
    let usesContentResizeEffect: Bool
}

enum IslandContentRegistry {
    static let agentRequest = IslandContentDescriptor(
        id: "agent.request",
        stackID: "agent.request",
        priority: .agentRequest,
        isExpandable: true,
        isRestorable: true,
        expandsOnTap: true,
        allowsPressScale: true,
        supportsMinimalPresentation: true,
        usesContentResizeEffect: true
    )

    static let quotaAlert = IslandContentDescriptor(
        id: "quota.alert",
        stackID: "quota.alert",
        priority: .quotaAlert,
        isExpandable: true,
        isRestorable: false,
        expandsOnTap: true,
        allowsPressScale: true,
        supportsMinimalPresentation: false,
        usesContentResizeEffect: true
    )

    static let compressProgress = IslandContentDescriptor(
        id: "compress.progress",
        stackID: "compress.progress",
        priority: .compressProgress,
        isExpandable: true,
        isRestorable: false,
        expandsOnTap: false,
        allowsPressScale: true,
        supportsMinimalPresentation: false,
        usesContentResizeEffect: true
    )

    static let batteryCharging = IslandContentDescriptor(
        id: "battery.charging",
        stackID: "battery.alert",
        priority: .batteryAlert,
        isExpandable: false,
        isRestorable: false,
        expandsOnTap: false,
        allowsPressScale: false,
        supportsMinimalPresentation: true,
        usesContentResizeEffect: true
    )

    static let batteryLow = IslandContentDescriptor(
        id: "battery.low",
        stackID: "battery.alert",
        priority: .batteryAlert,
        isExpandable: true,
        isRestorable: false,
        expandsOnTap: true,
        allowsPressScale: true,
        supportsMinimalPresentation: false,
        usesContentResizeEffect: true
    )

    static let batteryFull = IslandContentDescriptor(
        id: "battery.full",
        stackID: "battery.alert",
        priority: .batteryAlert,
        isExpandable: true,
        isRestorable: false,
        expandsOnTap: true,
        allowsPressScale: true,
        supportsMinimalPresentation: false,
        usesContentResizeEffect: true
    )

    static let deviceConnected = IslandContentDescriptor(
        id: "device.connected",
        stackID: "device.connect",
        priority: .batteryAlert,
        isExpandable: true,
        isRestorable: false,
        expandsOnTap: false,
        allowsPressScale: true,
        supportsMinimalPresentation: false,
        usesContentResizeEffect: true
    )

    static let alertNotification = IslandContentDescriptor(
        id: "notification.alert",
        stackID: "notification",
        priority: .alertNotification,
        isExpandable: true,
        isRestorable: false,
        expandsOnTap: true,
        allowsPressScale: true,
        supportsMinimalPresentation: false,
        usesContentResizeEffect: true
    )

    static let reminderNotification = IslandContentDescriptor(
        id: "notification.reminder",
        stackID: "notification",
        priority: .reminderNotification,
        isExpandable: true,
        isRestorable: false,
        expandsOnTap: true,
        allowsPressScale: true,
        supportsMinimalPresentation: false,
        usesContentResizeEffect: true
    )

    static let usage = IslandContentDescriptor(
        id: "usage",
        stackID: "usage",
        priority: .usage,
        isExpandable: true,
        isRestorable: false,
        expandsOnTap: true,
        allowsPressScale: false,
        supportsMinimalPresentation: true,
        usesContentResizeEffect: true
    )

    static func descriptor(for kind: IslandContentKind) -> IslandContentDescriptor {
        switch kind {
        case .agentRequest: agentRequest
        case .quotaAlert: quotaAlert
        case .compressProgress: compressProgress
        case .batteryCharging: batteryCharging
        case .batteryLow: batteryLow
        case .batteryFull: batteryFull
        case .deviceConnected: deviceConnected
        case .alertNotification: alertNotification
        case .reminderNotification: reminderNotification
        case .usage: usage
        }
    }

    static let all: [IslandContentDescriptor] = [
        agentRequest,
        quotaAlert,
        compressProgress,
        batteryCharging,
        batteryLow,
        batteryFull,
        deviceConnected,
        alertNotification,
        reminderNotification,
        usage,
    ]
}

/// A live activity can join the island without teaching the presenter about
/// its concrete data model.
protocol IslandActivity: Identifiable {
    var id: String { get }
    var descriptor: IslandContentDescriptor { get }
    var title: String { get }
    var accessibilityLabel: String { get }
}

extension IslandContentDescriptor {
    /// Descriptors sharing a stack ID replace or fold into one another instead
    /// of stacking up as separate content.
    func replacesContent(with other: IslandContentDescriptor) -> Bool {
        stackID == other.stackID
    }
}
