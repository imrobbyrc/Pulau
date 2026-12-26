import AppKit
import Combine
import Foundation
import IOKit.pwr_mgt

@MainActor
protocol PowerAssertionDriver: AnyObject {
    func acquire(mode: KeepAwakeAssertionMode, reason: String) -> Bool
    func release()
}

@MainActor
final class IOKitPowerAssertionDriver: PowerAssertionDriver {
    private var assertionID: IOPMAssertionID?
    private var activeMode: KeepAwakeAssertionMode?

    func acquire(mode: KeepAwakeAssertionMode, reason: String) -> Bool {
        if assertionID != nil && activeMode == mode {
            return true
        }

        let assertionType: CFString = switch mode {
        case .systemOnly:
            kIOPMAssertionTypePreventUserIdleSystemSleep as CFString
        case .systemAndDisplay:
            kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString
        }

        var newID: IOPMAssertionID = 0
        let result = IOPMAssertionCreateWithName(
            assertionType,
            IOPMAssertionLevel(kIOPMAssertionLevelOn),
            reason as CFString,
            &newID
        )
        guard result == kIOReturnSuccess else {
            return false
        }

        if let previousID = assertionID {
            IOPMAssertionRelease(previousID)
        }
        assertionID = newID
        activeMode = mode
        return true
    }

    func release() {
        guard let id = assertionID else {
            activeMode = nil
            return
        }
        IOPMAssertionRelease(id)
        assertionID = nil
        activeMode = nil
    }

    isolated deinit {
        release()
    }
}

@MainActor
final class KeepAwakeStore: ObservableObject {
    static let lowBatteryThreshold = 20

    static let enabledKey = "keepAwakeEnabled"
    static let autoAgentEnabledKey = "keepAwakeAutoAgentEnabled"
    static let rexIntegrationEnabledKey = "keepAwakeRexIntegrationEnabled"
    static let idleTimeoutMinutesKey = "keepAwakeIdleTimeoutMinutes"
    static let allowDisplaySleepKey = "keepAwakeAllowDisplaySleep"
    static let countBlockedAsActiveKey = "keepAwakeCountBlockedAsActive"
    static let pauseOnLowBatteryKey = "keepAwakePauseOnLowBattery"

    private static let rexPollInterval: TimeInterval = 10

    @Published var isEnabled: Bool {
        didSet {
            defaults.set(isEnabled, forKey: Self.enabledKey)
            if !isEnabled {
                manualDuration = nil
                manualExpiresAt = nil
                lastAgentActiveAt = nil
                lastActiveAgentNames = []
                cancelRexPoll()
            }
            updateRexPollingSchedule()
            evaluateNow()
            if isEnabled && shouldPollRex {
                refreshNow()
            }
        }
    }

    @Published var autoAgentEnabled: Bool {
        didSet {
            defaults.set(autoAgentEnabled, forKey: Self.autoAgentEnabledKey)
            if !autoAgentEnabled {
                lastAgentActiveAt = nil
                lastActiveAgentNames = []
                cancelRexPoll()
            }
            updateRexPollingSchedule()
            evaluateNow()
            if autoAgentEnabled && shouldPollRex {
                refreshNow()
            }
        }
    }

    @Published var rexIntegrationEnabled: Bool {
        didSet {
            defaults.set(rexIntegrationEnabled, forKey: Self.rexIntegrationEnabledKey)
            if !rexIntegrationEnabled {
                cancelRexPoll()
                rexRecords = []
                rexReachable = false
            }
            updateRexPollingSchedule()
            evaluateNow()
            if rexIntegrationEnabled && shouldPollRex {
                refreshNow()
            }
        }
    }

    @Published var idleTimeout: KeepAwakeIdleTimeout {
        didSet {
            defaults.set(idleTimeout.rawValue, forKey: Self.idleTimeoutMinutesKey)
            evaluateNow()
        }
    }

    @Published var allowDisplaySleep: Bool {
        didSet {
            defaults.set(allowDisplaySleep, forKey: Self.allowDisplaySleepKey)
            evaluateNow()
        }
    }

    @Published var countBlockedAsActive: Bool {
        didSet {
            defaults.set(countBlockedAsActive, forKey: Self.countBlockedAsActiveKey)
            evaluateNow()
        }
    }

    @Published var pauseOnLowBattery: Bool {
        didSet {
            defaults.set(pauseOnLowBattery, forKey: Self.pauseOnLowBatteryKey)
            evaluateNow()
        }
    }

    @Published private(set) var isAwake: Bool = false
    @Published private(set) var reason: KeepAwakeReason = .off
    @Published private(set) var manualDuration: KeepAwakeManualDuration? = nil
    @Published private(set) var manualExpiresAt: Date? = nil
    @Published private(set) var activeAgents: [KeepAwakeAgentRecord] = []
    @Published private(set) var rexReachable: Bool = false
    @Published private(set) var lastRexCheckAt: Date? = nil

    var isManualActive: Bool {
        manualDuration != nil
    }

    var statusTitle: String {
        switch reason {
        case .manual, .activeAgents:
            "Awake"
        case .agentIdleGrace:
            "Idle grace"
        case .pausedLowBattery:
            "Paused (low battery)"
        case .off:
            "Mac can sleep"
        }
    }

    func statusDetail(at now: Date) -> String {
        guard isEnabled else { return "Disabled" }
        switch reason {
        case .manual(let until):
            if let until {
                let remaining = KeepAwakeFormatting.remainingTime(until.timeIntervalSince(now))
                return "Manual · \(remaining) left"
            }
            return "Manual · ∞"
        case .activeAgents(let names):
            if names.count == 1, let first = names.first {
                return "\(first) working"
            }
            return "\(names.count) agents working"
        case .agentIdleGrace(let until, _):
            let remaining = KeepAwakeFormatting.remainingTime(until.timeIntervalSince(now))
            return "Sleep in \(remaining)"
        case .pausedLowBattery(let percent):
            return "Battery \(percent)%"
        case .off:
            if autoAgentEnabled {
                return rexIntegrationEnabled ? "Auto · Rex & Pi idle" : "Auto · Pi idle"
            }
            return "Manual off"
        }
    }

    var hasCountdown: Bool {
        switch reason {
        case .manual(let until):
            until != nil
        case .agentIdleGrace:
            true
        case .off, .activeAgents, .pausedLowBattery:
            false
        }
    }

    private let defaults: UserDefaults
    private let driver: PowerAssertionDriver
    private let rexFetcher: @Sendable () async -> RexActivitySnapshot
    private let now: @Sendable () -> Date
    private let autoStart: Bool

    private var latestPiSessions: [PiSession] = []
    private var latestMacBattery: DeviceBattery?
    private var rexRecords: [KeepAwakeAgentRecord] = []
    private var lastAgentActiveAt: Date?
    private var lastActiveAgentNames: [String] = []

    private var isHoldingAssertion = false
    private var heldAssertionMode: KeepAwakeAssertionMode?
    private var isSystemAsleep = false
    private var isStopped = false

    private var pollTimer: Timer?
    private var deadlineTimer: Timer?
    private var rexPollTask: Task<Void, Never>?
    private var cancellables: Set<AnyCancellable> = []
    private var workspaceObservers: [any NSObjectProtocol] = []
    private var terminationObserver: (any NSObjectProtocol)?

    private var shouldPollRex: Bool {
        autoStart && !isStopped && isEnabled && autoAgentEnabled && rexIntegrationEnabled && !isSystemAsleep
    }

    init(
        sessionCenter: PiSessionCenterStore? = nil,
        devices: DeviceBatteryStore? = nil,
        defaults: UserDefaults = .standard,
        driver: PowerAssertionDriver? = nil,
        rexFetcher: (@Sendable () async -> RexActivitySnapshot)? = nil,
        now: @escaping @Sendable () -> Date = Date.init,
        autoStart: Bool = true
    ) {
        self.defaults = defaults
        self.driver = driver ?? IOKitPowerAssertionDriver()
        self.rexFetcher = rexFetcher ?? { await RexActivityMonitor.fetchSnapshot() }
        self.now = now
        self.autoStart = autoStart

        self.isEnabled = defaults.object(forKey: Self.enabledKey) as? Bool ?? true
        self.autoAgentEnabled = defaults.object(forKey: Self.autoAgentEnabledKey) as? Bool ?? true
        self.rexIntegrationEnabled = defaults.object(forKey: Self.rexIntegrationEnabledKey) as? Bool ?? true
        if let rawTimeout = defaults.object(forKey: Self.idleTimeoutMinutesKey) as? Int,
           let parsedTimeout = KeepAwakeIdleTimeout(rawValue: rawTimeout)
        {
            self.idleTimeout = parsedTimeout
        } else {
            self.idleTimeout = .fiveMinutes
        }
        self.allowDisplaySleep = defaults.object(forKey: Self.allowDisplaySleepKey) as? Bool ?? true
        self.countBlockedAsActive = defaults.object(forKey: Self.countBlockedAsActiveKey) as? Bool ?? false
        self.pauseOnLowBattery = defaults.object(forKey: Self.pauseOnLowBatteryKey) as? Bool ?? true

        if let sessionCenter {
            latestPiSessions = sessionCenter.sessions
            sessionCenter.$sessions
                .dropFirst()
                .sink { [weak self] sessions in
                    self?.latestPiSessions = sessions
                    self?.evaluateNow()
                }
                .store(in: &cancellables)
        }

        if let devices {
            latestMacBattery = devices.macBattery
            devices.$macBattery
                .dropFirst()
                .sink { [weak self] battery in
                    self?.latestMacBattery = battery
                    self?.evaluateNow()
                }
                .store(in: &cancellables)
        }

        installSystemObservers()
        evaluateNow()

        if shouldPollRex {
            updateRexPollingSchedule()
            refreshNow()
        }
    }

    isolated deinit {
        stop()
    }

    func activateManual(_ duration: KeepAwakeManualDuration) {
        guard !isStopped else { return }
        manualDuration = duration
        manualExpiresAt = duration.interval.map { now().addingTimeInterval($0) }
        evaluateNow()
    }

    func deactivateManual() {
        manualDuration = nil
        manualExpiresAt = nil
        evaluateNow()
    }

    func toggleManualIndefinite() {
        if isManualActive {
            deactivateManual()
        } else {
            activateManual(.indefinite)
        }
    }

    func refreshNow() {
        guard !isStopped else { return }
        guard isEnabled && autoAgentEnabled && rexIntegrationEnabled && !isSystemAsleep else {
            evaluateNow()
            return
        }
        startRexPollIfIdle()
    }

    func evaluateNow() {
        guard !isStopped else { return }
        let currentNow = now()

        if isManualActive, let expiresAt = manualExpiresAt, currentNow >= expiresAt {
            manualDuration = nil
            manualExpiresAt = nil
        }

        let allAgents = combinedAgentRecords()
        let batteryPercent = latestMacBattery?.percent
        let isCharging = (latestMacBattery?.isCharging == true) || (latestMacBattery?.isPluggedIn == true)

        let evaluation = KeepAwakeEvaluator.evaluate(
            isEnabled: isEnabled,
            manualExpiresAt: manualExpiresAt,
            isManualActive: isManualActive,
            autoAgentEnabled: autoAgentEnabled,
            countBlockedAsActive: countBlockedAsActive,
            idleTimeout: idleTimeout,
            agents: allAgents,
            lastAgentActiveAt: lastAgentActiveAt,
            lastActiveAgentNames: lastActiveAgentNames,
            pauseOnLowBattery: pauseOnLowBattery,
            lowBatteryThreshold: Self.lowBatteryThreshold,
            batteryPercent: batteryPercent,
            isCharging: isCharging,
            now: currentNow
        )

        lastAgentActiveAt = evaluation.updatedLastAgentActiveAt
        lastActiveAgentNames = evaluation.updatedLastActiveAgentNames

        if isEnabled && autoAgentEnabled {
            activeAgents = allAgents.filter {
                $0.state == .working || (countBlockedAsActive && $0.state == .blocked)
            }
        } else {
            activeAgents = []
        }

        syncAssertion(for: evaluation)
        scheduleDeadlineTimer(until: evaluation.nextDeadline, from: currentNow)
    }

    func stop() {
        isStopped = true
        pollTimer?.invalidate()
        pollTimer = nil
        deadlineTimer?.invalidate()
        deadlineTimer = nil
        cancelRexPoll()
        cancellables.removeAll()

        let workspaceCenter = NSWorkspace.shared.notificationCenter
        for observer in workspaceObservers {
            workspaceCenter.removeObserver(observer)
        }
        workspaceObservers.removeAll()

        if let terminationObserver {
            NotificationCenter.default.removeObserver(terminationObserver)
            self.terminationObserver = nil
        }

        if isHoldingAssertion {
            driver.release()
            isHoldingAssertion = false
            heldAssertionMode = nil
        }

        isAwake = false
        reason = .off
        manualDuration = nil
        manualExpiresAt = nil
        activeAgents = []
    }

    private func installSystemObservers() {
        terminationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.stop()
            }
        }

        guard autoStart else { return }

        let workspaceCenter = NSWorkspace.shared.notificationCenter
        let sleepObserver = workspaceCenter.addObserver(
            forName: NSWorkspace.willSleepNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.handleSystemWillSleep()
            }
        }
        let wakeObserver = workspaceCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.handleSystemDidWake()
            }
        }
        workspaceObservers = [sleepObserver, wakeObserver]
    }

    private func handleSystemWillSleep() {
        isSystemAsleep = true
        updateRexPollingSchedule()
        cancelRexPoll()
    }

    private func handleSystemDidWake() {
        isSystemAsleep = false
        updateRexPollingSchedule()
        refreshNow()
    }

    private func updateRexPollingSchedule() {
        pollTimer?.invalidate()
        pollTimer = nil

        guard shouldPollRex else { return }

        let timer = Timer(
            timeInterval: Self.rexPollInterval,
            repeats: true
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.startRexPollIfIdle()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        pollTimer = timer
    }

    private func startRexPollIfIdle() {
        guard !isStopped, rexPollTask == nil else { return }
        let fetcher = rexFetcher
        rexPollTask = Task { @MainActor [weak self] in
            let snapshot = await fetcher()
            guard let self, !Task.isCancelled, !self.isStopped else { return }
            self.rexPollTask = nil
            guard self.isEnabled && self.autoAgentEnabled && self.rexIntegrationEnabled else {
                return
            }
            self.rexReachable = snapshot.isReachable
            self.rexRecords = snapshot.isReachable ? snapshot.records : []
            self.lastRexCheckAt = self.now()
            self.evaluateNow()
        }
    }

    private func cancelRexPoll() {
        rexPollTask?.cancel()
        rexPollTask = nil
    }

    private func syncAssertion(for evaluation: KeepAwakeEvaluation) {
        let desiredMode: KeepAwakeAssertionMode = allowDisplaySleep ? .systemOnly : .systemAndDisplay

        if evaluation.shouldHoldAssertion {
            let needsAcquire = !isHoldingAssertion || heldAssertionMode != desiredMode
            if needsAcquire {
                let description = assertionDescription(for: evaluation.reason)
                if driver.acquire(mode: desiredMode, reason: description) {
                    isHoldingAssertion = true
                    heldAssertionMode = desiredMode
                    isAwake = true
                    reason = evaluation.reason
                } else {
                    isHoldingAssertion = false
                    heldAssertionMode = nil
                    isAwake = false
                    reason = .off
                }
            } else {
                isAwake = true
                reason = evaluation.reason
            }
        } else {
            if isHoldingAssertion {
                driver.release()
                isHoldingAssertion = false
                heldAssertionMode = nil
            }
            isAwake = false
            reason = evaluation.reason
        }
    }

    private func scheduleDeadlineTimer(until deadline: Date?, from currentNow: Date) {
        deadlineTimer?.invalidate()
        deadlineTimer = nil

        guard !isStopped, let deadline else { return }

        let delay = max(0.05, deadline.timeIntervalSince(currentNow))
        let timer = Timer(
            timeInterval: delay,
            repeats: false
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.evaluateNow()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        deadlineTimer = timer
    }

    private func combinedAgentRecords() -> [KeepAwakeAgentRecord] {
        var result: [KeepAwakeAgentRecord] = []
        var piByRexBlockKey: [String: Int] = [:]

        for session in latestPiSessions where session.connected {
            let trimmedName = session.name.trimmingCharacters(in: .whitespacesAndNewlines)
            let name = trimmedName.isEmpty ? "Pi" : trimmedName
            let state = KeepAwakeAgentRecord.State.fromStatusString(session.status)
            let record = KeepAwakeAgentRecord(
                id: "pi:\(session.id)",
                name: name,
                source: .piBridge,
                state: state,
                updatedAt: nil
            )
            if let rexSessionId = session.rexSessionId,
               let rexBlockId = session.rexBlockId,
               !rexSessionId.isEmpty,
               !rexBlockId.isEmpty
            {
                piByRexBlockKey["\(rexSessionId):\(rexBlockId)"] = result.count
            }
            result.append(record)
        }

        if rexIntegrationEnabled {
            for rexRecord in rexRecords {
                if let piIndex = piByRexBlockKey[rexRecord.id] {
                    // Merge duplicate Pi-inside-Rex agent by taking the highest-priority state.
                    let existing = result[piIndex]
                    if rexRecord.state.priorityRank > existing.state.priorityRank {
                        result[piIndex] = KeepAwakeAgentRecord(
                            id: existing.id,
                            name: existing.name,
                            source: existing.source,
                            state: rexRecord.state,
                            updatedAt: rexRecord.updatedAt
                        )
                    }
                } else {
                    result.append(rexRecord)
                }
            }
        }

        return result
    }

    private func assertionDescription(for reason: KeepAwakeReason) -> String {
        switch reason {
        case .manual:
            "Pulau Keep Awake (Manual)"
        case .activeAgents(let names):
            if names.count == 1, let first = names.first {
                "Pulau Keep Awake (\(first) working)"
            } else {
                "Pulau Keep Awake (\(names.count) agents working)"
            }
        case .agentIdleGrace:
            "Pulau Keep Awake (Agent idle grace)"
        case .pausedLowBattery, .off:
            "Pulau Keep Awake"
        }
    }
}
