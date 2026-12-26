import Foundation

enum KeepAwakeManualDuration: Int, CaseIterable, Identifiable, Sendable {
    case fifteenMinutes = 15
    case thirtyMinutes = 30
    case oneHour = 60
    case twoHours = 120
    case indefinite = 0

    var id: Int { rawValue }

    var shortLabel: String {
        switch self {
        case .fifteenMinutes: "15m"
        case .thirtyMinutes: "30m"
        case .oneHour: "1h"
        case .twoHours: "2h"
        case .indefinite: "∞"
        }
    }

    var displayName: String {
        switch self {
        case .fifteenMinutes: "15 minutes"
        case .thirtyMinutes: "30 minutes"
        case .oneHour: "1 hour"
        case .twoHours: "2 hours"
        case .indefinite: "Indefinitely"
        }
    }

    var interval: TimeInterval? {
        switch self {
        case .indefinite: nil
        default: TimeInterval(rawValue * 60)
        }
    }
}

enum KeepAwakeIdleTimeout: Int, CaseIterable, Identifiable, Sendable {
    case twoMinutes = 2
    case fiveMinutes = 5
    case tenMinutes = 10
    case fifteenMinutes = 15
    case thirtyMinutes = 30

    var id: Int { rawValue }

    var shortLabel: String {
        "\(rawValue)m"
    }

    var displayName: String {
        "\(rawValue) minutes"
    }

    var seconds: TimeInterval {
        TimeInterval(rawValue * 60)
    }
}

struct KeepAwakeAgentRecord: Equatable, Identifiable, Sendable {
    enum Source: String, Equatable, Sendable {
        case piBridge
        case rex
    }

    enum State: String, Equatable, Sendable {
        case working
        case blocked
        case done
        case idle
        case error

        var priorityRank: Int {
            switch self {
            case .working: 4
            case .blocked: 3
            case .error: 2
            case .done: 1
            case .idle: 0
            }
        }

        static func fromStatusString(_ raw: String?) -> State {
            switch raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
            case "working": .working
            case "blocked": .blocked
            case "done": .done
            case "error": .error
            default: .idle
            }
        }
    }

    let id: String
    let name: String
    let source: Source
    let state: State
    let updatedAt: Date?

    init(
        id: String,
        name: String,
        source: Source,
        state: State,
        updatedAt: Date? = nil
    ) {
        self.id = id
        self.name = name
        self.source = source
        self.state = state
        self.updatedAt = updatedAt
    }
}

enum KeepAwakeAssertionMode: Equatable, Sendable {
    case systemOnly
    case systemAndDisplay
}

enum KeepAwakeReason: Equatable, Sendable {
    case off
    case manual(until: Date?)
    case activeAgents(names: [String])
    case agentIdleGrace(until: Date, lastActiveNames: [String])
    case pausedLowBattery(percent: Int)
}

struct KeepAwakeEvaluation: Equatable, Sendable {
    let shouldHoldAssertion: Bool
    let reason: KeepAwakeReason
    let nextDeadline: Date?
    let updatedLastAgentActiveAt: Date?
    let updatedLastActiveAgentNames: [String]
}

enum KeepAwakeEvaluator {
    static func evaluate(
        isEnabled: Bool,
        manualExpiresAt: Date?,
        isManualActive: Bool,
        autoAgentEnabled: Bool,
        countBlockedAsActive: Bool,
        idleTimeout: KeepAwakeIdleTimeout,
        agents: [KeepAwakeAgentRecord],
        lastAgentActiveAt: Date?,
        lastActiveAgentNames: [String],
        pauseOnLowBattery: Bool,
        lowBatteryThreshold: Int,
        batteryPercent: Int?,
        isCharging: Bool,
        now: Date
    ) -> KeepAwakeEvaluation {
        guard isEnabled else {
            return KeepAwakeEvaluation(
                shouldHoldAssertion: false,
                reason: .off,
                nextDeadline: nil,
                updatedLastAgentActiveAt: nil,
                updatedLastActiveAgentNames: []
            )
        }

        // Compute deduplicated active agent display names in stable order.
        var activeNames: [String] = []
        if autoAgentEnabled {
            var seenNames = Set<String>()
            for agent in agents {
                let isActive = agent.state == .working || (countBlockedAsActive && agent.state == .blocked)
                guard isActive else { continue }
                let trimmed = agent.name.trimmingCharacters(in: .whitespacesAndNewlines)
                let displayName = trimmed.isEmpty ? agent.source.rawValue : trimmed
                if seenNames.insert(displayName).inserted {
                    activeNames.append(displayName)
                }
            }
        }

        // Track or expire the post-agent idle grace window.
        let effectiveLastActiveAt: Date?
        let effectiveLastActiveNames: [String]
        let activeGraceUntil: Date?

        if !autoAgentEnabled {
            effectiveLastActiveAt = nil
            effectiveLastActiveNames = []
            activeGraceUntil = nil
        } else if !activeNames.isEmpty {
            effectiveLastActiveAt = now
            effectiveLastActiveNames = activeNames
            activeGraceUntil = nil
        } else if let lastActive = lastAgentActiveAt {
            let graceUntil = lastActive.addingTimeInterval(idleTimeout.seconds)
            if now < graceUntil {
                effectiveLastActiveAt = lastActive
                effectiveLastActiveNames = lastActiveAgentNames
                activeGraceUntil = graceUntil
            } else {
                effectiveLastActiveAt = nil
                effectiveLastActiveNames = []
                activeGraceUntil = nil
            }
        } else {
            effectiveLastActiveAt = nil
            effectiveLastActiveNames = []
            activeGraceUntil = nil
        }

        let manualStillActive = isManualActive && (manualExpiresAt == nil || now < manualExpiresAt!)
        let wouldKeepAwake = manualStillActive
            || (autoAgentEnabled && (!activeNames.isEmpty || activeGraceUntil != nil))

        // Low-battery safeguard pauses any active keep-awake source when unplugged.
        if pauseOnLowBattery,
           !isCharging,
           let percent = batteryPercent,
           percent <= lowBatteryThreshold
        {
            if wouldKeepAwake {
                return KeepAwakeEvaluation(
                    shouldHoldAssertion: false,
                    reason: .pausedLowBattery(percent: percent),
                    nextDeadline: nil,
                    updatedLastAgentActiveAt: effectiveLastActiveAt,
                    updatedLastActiveAgentNames: effectiveLastActiveNames
                )
            }
            return KeepAwakeEvaluation(
                shouldHoldAssertion: false,
                reason: .off,
                nextDeadline: nil,
                updatedLastAgentActiveAt: nil,
                updatedLastActiveAgentNames: []
            )
        }

        if manualStillActive {
            return KeepAwakeEvaluation(
                shouldHoldAssertion: true,
                reason: .manual(until: manualExpiresAt),
                nextDeadline: manualExpiresAt,
                updatedLastAgentActiveAt: effectiveLastActiveAt,
                updatedLastActiveAgentNames: effectiveLastActiveNames
            )
        }

        if autoAgentEnabled {
            if !activeNames.isEmpty {
                return KeepAwakeEvaluation(
                    shouldHoldAssertion: true,
                    reason: .activeAgents(names: activeNames),
                    nextDeadline: nil,
                    updatedLastAgentActiveAt: effectiveLastActiveAt,
                    updatedLastActiveAgentNames: effectiveLastActiveNames
                )
            }
            if let graceUntil = activeGraceUntil {
                return KeepAwakeEvaluation(
                    shouldHoldAssertion: true,
                    reason: .agentIdleGrace(until: graceUntil, lastActiveNames: effectiveLastActiveNames),
                    nextDeadline: graceUntil,
                    updatedLastAgentActiveAt: effectiveLastActiveAt,
                    updatedLastActiveAgentNames: effectiveLastActiveNames
                )
            }
        }

        return KeepAwakeEvaluation(
            shouldHoldAssertion: false,
            reason: .off,
            nextDeadline: nil,
            updatedLastAgentActiveAt: nil,
            updatedLastActiveAgentNames: []
        )
    }
}

enum KeepAwakeFormatting {
    static func remainingTime(_ interval: TimeInterval) -> String {
        guard interval.isFinite, interval > 0 else { return "0s" }
        let totalSeconds = Int(min(ceil(interval), Double(Int.max / 2)))
        if totalSeconds < 60 {
            return "\(totalSeconds)s"
        }
        if totalSeconds < 3600 {
            let minutes = totalSeconds / 60
            let seconds = totalSeconds % 60
            return seconds == 0 ? "\(minutes)m" : "\(minutes)m \(seconds)s"
        }
        let hours = totalSeconds / 3600
        let minutes = (totalSeconds % 3600) / 60
        return minutes == 0 ? "\(hours)h" : "\(hours)h \(minutes)m"
    }
}
