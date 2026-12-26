import Foundation
import Testing
@testable import Pulau

private final class TestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var current: Date

    init(_ start: Date = Date(timeIntervalSince1970: 1_750_000_000)) {
        self.current = start
    }

    var now: Date {
        lock.withLock { current }
    }

    func advance(by seconds: TimeInterval) {
        lock.withLock {
            current = current.addingTimeInterval(seconds)
        }
    }
}

private final class TestRexSource: @unchecked Sendable {
    private let lock = NSLock()
    private var snapshot: RexActivitySnapshot

    init(_ snapshot: RexActivitySnapshot = .unavailable) {
        self.snapshot = snapshot
    }

    func set(_ snapshot: RexActivitySnapshot) {
        lock.withLock { self.snapshot = snapshot }
    }

    func current() -> RexActivitySnapshot {
        lock.withLock { snapshot }
    }
}

@MainActor
private final class MockPowerAssertionDriver: PowerAssertionDriver {
    struct AcquireCall: Equatable {
        let mode: KeepAwakeAssertionMode
        let reason: String
    }

    var acquireShouldSucceed = true
    private(set) var acquireCalls: [AcquireCall] = []
    private(set) var releaseCount = 0
    private(set) var isHeld = false
    private(set) var currentMode: KeepAwakeAssertionMode?

    func acquire(mode: KeepAwakeAssertionMode, reason: String) -> Bool {
        acquireCalls.append(AcquireCall(mode: mode, reason: reason))
        guard acquireShouldSucceed else { return false }
        isHeld = true
        currentMode = mode
        return true
    }

    func release() {
        releaseCount += 1
        isHeld = false
        currentMode = nil
    }
}

@Suite("KeepAwakeTests")
struct KeepAwakeTests {
    private static func freshDefaults() -> UserDefaults {
        let suite = "pulau.tests.keepawake.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return defaults
    }

    // MARK: - KeepAwakeEvaluator

    @Test func evaluatorManualIndefiniteAndTimedExpiry() {
        let t0 = Date(timeIntervalSince1970: 1_750_000_000)

        let indefinite = KeepAwakeEvaluator.evaluate(
            isEnabled: true,
            manualExpiresAt: nil,
            isManualActive: true,
            autoAgentEnabled: true,
            countBlockedAsActive: false,
            idleTimeout: .fiveMinutes,
            agents: [],
            lastAgentActiveAt: nil,
            lastActiveAgentNames: [],
            pauseOnLowBattery: true,
            lowBatteryThreshold: 20,
            batteryPercent: 80,
            isCharging: false,
            now: t0
        )
        #expect(indefinite.shouldHoldAssertion == true)
        #expect(indefinite.reason == .manual(until: nil))
        #expect(indefinite.nextDeadline == nil)

        let expiresAt = t0.addingTimeInterval(30 * 60)
        let timedBeforeExpiry = KeepAwakeEvaluator.evaluate(
            isEnabled: true,
            manualExpiresAt: expiresAt,
            isManualActive: true,
            autoAgentEnabled: true,
            countBlockedAsActive: false,
            idleTimeout: .fiveMinutes,
            agents: [],
            lastAgentActiveAt: nil,
            lastActiveAgentNames: [],
            pauseOnLowBattery: true,
            lowBatteryThreshold: 20,
            batteryPercent: 80,
            isCharging: false,
            now: t0.addingTimeInterval(15 * 60)
        )
        #expect(timedBeforeExpiry.shouldHoldAssertion == true)
        #expect(timedBeforeExpiry.reason == .manual(until: expiresAt))
        #expect(timedBeforeExpiry.nextDeadline == expiresAt)

        let timedAtExpiry = KeepAwakeEvaluator.evaluate(
            isEnabled: true,
            manualExpiresAt: expiresAt,
            isManualActive: true,
            autoAgentEnabled: true,
            countBlockedAsActive: false,
            idleTimeout: .fiveMinutes,
            agents: [],
            lastAgentActiveAt: nil,
            lastActiveAgentNames: [],
            pauseOnLowBattery: true,
            lowBatteryThreshold: 20,
            batteryPercent: 80,
            isCharging: false,
            now: expiresAt
        )
        #expect(timedAtExpiry.shouldHoldAssertion == false)
        #expect(timedAtExpiry.reason == .off)
        #expect(timedAtExpiry.nextDeadline == nil)
    }

    @Test func evaluatorWorkingAgentTransitionsThroughIdleGraceThenReleases() {
        let t0 = Date(timeIntervalSince1970: 1_750_000_000)
        let workingAgents = [
            KeepAwakeAgentRecord(id: "s1:b1", name: "omp", source: .rex, state: .working),
            KeepAwakeAgentRecord(id: "s1:b2", name: "omp", source: .rex, state: .working),
            KeepAwakeAgentRecord(id: "s2:b1", name: "claude", source: .rex, state: .working),
        ]

        let whileWorking = KeepAwakeEvaluator.evaluate(
            isEnabled: true,
            manualExpiresAt: nil,
            isManualActive: false,
            autoAgentEnabled: true,
            countBlockedAsActive: false,
            idleTimeout: .fiveMinutes,
            agents: workingAgents,
            lastAgentActiveAt: nil,
            lastActiveAgentNames: [],
            pauseOnLowBattery: true,
            lowBatteryThreshold: 20,
            batteryPercent: 90,
            isCharging: false,
            now: t0
        )
        #expect(whileWorking.shouldHoldAssertion == true)
        #expect(whileWorking.reason == .activeAgents(names: ["omp", "claude"]))
        #expect(whileWorking.nextDeadline == nil)
        #expect(whileWorking.updatedLastAgentActiveAt == t0)
        #expect(whileWorking.updatedLastActiveAgentNames == ["omp", "claude"])

        // Agents finish; idle grace holds for 5 minutes from t0.
        let tGrace = t0.addingTimeInterval(120)
        let doneAgents = [
            KeepAwakeAgentRecord(id: "s1:b1", name: "omp", source: .rex, state: .done),
            KeepAwakeAgentRecord(id: "s2:b1", name: "claude", source: .rex, state: .idle),
        ]
        let expectedGraceUntil = t0.addingTimeInterval(5 * 60)

        let duringGrace = KeepAwakeEvaluator.evaluate(
            isEnabled: true,
            manualExpiresAt: nil,
            isManualActive: false,
            autoAgentEnabled: true,
            countBlockedAsActive: false,
            idleTimeout: .fiveMinutes,
            agents: doneAgents,
            lastAgentActiveAt: whileWorking.updatedLastAgentActiveAt,
            lastActiveAgentNames: whileWorking.updatedLastActiveAgentNames,
            pauseOnLowBattery: true,
            lowBatteryThreshold: 20,
            batteryPercent: 90,
            isCharging: false,
            now: tGrace
        )
        #expect(duringGrace.shouldHoldAssertion == true)
        #expect(duringGrace.reason == .agentIdleGrace(until: expectedGraceUntil, lastActiveNames: ["omp", "claude"]))
        #expect(duringGrace.nextDeadline == expectedGraceUntil)
        #expect(duringGrace.updatedLastAgentActiveAt == t0)

        // At grace deadline, assertion releases and grace metadata clears so Mac can sleep.
        let afterGrace = KeepAwakeEvaluator.evaluate(
            isEnabled: true,
            manualExpiresAt: nil,
            isManualActive: false,
            autoAgentEnabled: true,
            countBlockedAsActive: false,
            idleTimeout: .fiveMinutes,
            agents: doneAgents,
            lastAgentActiveAt: duringGrace.updatedLastAgentActiveAt,
            lastActiveAgentNames: duringGrace.updatedLastActiveAgentNames,
            pauseOnLowBattery: true,
            lowBatteryThreshold: 20,
            batteryPercent: 90,
            isCharging: false,
            now: expectedGraceUntil
        )
        #expect(afterGrace.shouldHoldAssertion == false)
        #expect(afterGrace.reason == .off)
        #expect(afterGrace.nextDeadline == nil)
        #expect(afterGrace.updatedLastAgentActiveAt == nil)
        #expect(afterGrace.updatedLastActiveAgentNames.isEmpty)
    }

    @Test func evaluatorCountBlockedAsActiveToggle() {
        let t0 = Date(timeIntervalSince1970: 1_750_000_000)
        let blockedAgent = [
            KeepAwakeAgentRecord(id: "pi:1", name: "Pulau", source: .piBridge, state: .blocked)
        ]

        let blockedIgnored = KeepAwakeEvaluator.evaluate(
            isEnabled: true,
            manualExpiresAt: nil,
            isManualActive: false,
            autoAgentEnabled: true,
            countBlockedAsActive: false,
            idleTimeout: .fiveMinutes,
            agents: blockedAgent,
            lastAgentActiveAt: nil,
            lastActiveAgentNames: [],
            pauseOnLowBattery: true,
            lowBatteryThreshold: 20,
            batteryPercent: 80,
            isCharging: false,
            now: t0
        )
        #expect(blockedIgnored.shouldHoldAssertion == false)
        #expect(blockedIgnored.reason == .off)

        // When a previously working agent transitions to blocked with countBlockedAsActive=false, grace starts.
        let blockedStartsGrace = KeepAwakeEvaluator.evaluate(
            isEnabled: true,
            manualExpiresAt: nil,
            isManualActive: false,
            autoAgentEnabled: true,
            countBlockedAsActive: false,
            idleTimeout: .twoMinutes,
            agents: blockedAgent,
            lastAgentActiveAt: t0,
            lastActiveAgentNames: ["Pulau"],
            pauseOnLowBattery: true,
            lowBatteryThreshold: 20,
            batteryPercent: 80,
            isCharging: false,
            now: t0.addingTimeInterval(30)
        )
        #expect(blockedStartsGrace.shouldHoldAssertion == true)
        #expect(blockedStartsGrace.reason == .agentIdleGrace(
            until: t0.addingTimeInterval(120),
            lastActiveNames: ["Pulau"]
        ))

        let blockedCounted = KeepAwakeEvaluator.evaluate(
            isEnabled: true,
            manualExpiresAt: nil,
            isManualActive: false,
            autoAgentEnabled: true,
            countBlockedAsActive: true,
            idleTimeout: .fiveMinutes,
            agents: blockedAgent,
            lastAgentActiveAt: nil,
            lastActiveAgentNames: [],
            pauseOnLowBattery: true,
            lowBatteryThreshold: 20,
            batteryPercent: 80,
            isCharging: false,
            now: t0
        )
        #expect(blockedCounted.shouldHoldAssertion == true)
        #expect(blockedCounted.reason == .activeAgents(names: ["Pulau"]))
    }

    @Test func evaluatorLowBatterySafeguardUnpluggedVsCharging() {
        let t0 = Date(timeIntervalSince1970: 1_750_000_000)
        let working = [KeepAwakeAgentRecord(id: "s1:b1", name: "omp", source: .rex, state: .working)]

        // Manual paused at 20% unplugged.
        let manualPaused = KeepAwakeEvaluator.evaluate(
            isEnabled: true,
            manualExpiresAt: nil,
            isManualActive: true,
            autoAgentEnabled: true,
            countBlockedAsActive: false,
            idleTimeout: .fiveMinutes,
            agents: [],
            lastAgentActiveAt: nil,
            lastActiveAgentNames: [],
            pauseOnLowBattery: true,
            lowBatteryThreshold: 20,
            batteryPercent: 20,
            isCharging: false,
            now: t0
        )
        #expect(manualPaused.shouldHoldAssertion == false)
        #expect(manualPaused.reason == .pausedLowBattery(percent: 20))
        #expect(manualPaused.nextDeadline == nil)

        // Auto agent paused at 15% unplugged.
        let autoPaused = KeepAwakeEvaluator.evaluate(
            isEnabled: true,
            manualExpiresAt: nil,
            isManualActive: false,
            autoAgentEnabled: true,
            countBlockedAsActive: false,
            idleTimeout: .fiveMinutes,
            agents: working,
            lastAgentActiveAt: nil,
            lastActiveAgentNames: [],
            pauseOnLowBattery: true,
            lowBatteryThreshold: 20,
            batteryPercent: 15,
            isCharging: false,
            now: t0
        )
        #expect(autoPaused.shouldHoldAssertion == false)
        #expect(autoPaused.reason == .pausedLowBattery(percent: 15))
        #expect(autoPaused.nextDeadline == nil)

        // Low battery but nothing wants to stay awake -> .off (not .pausedLowBattery).
        let idleOnLowBattery = KeepAwakeEvaluator.evaluate(
            isEnabled: true,
            manualExpiresAt: nil,
            isManualActive: false,
            autoAgentEnabled: true,
            countBlockedAsActive: false,
            idleTimeout: .fiveMinutes,
            agents: [],
            lastAgentActiveAt: nil,
            lastActiveAgentNames: [],
            pauseOnLowBattery: true,
            lowBatteryThreshold: 20,
            batteryPercent: 12,
            isCharging: false,
            now: t0
        )
        #expect(idleOnLowBattery.shouldHoldAssertion == false)
        #expect(idleOnLowBattery.reason == .off)

        // Plugged in / charging at 15% stays awake!
        let chargingStaysAwake = KeepAwakeEvaluator.evaluate(
            isEnabled: true,
            manualExpiresAt: nil,
            isManualActive: false,
            autoAgentEnabled: true,
            countBlockedAsActive: false,
            idleTimeout: .fiveMinutes,
            agents: working,
            lastAgentActiveAt: nil,
            lastActiveAgentNames: [],
            pauseOnLowBattery: true,
            lowBatteryThreshold: 20,
            batteryPercent: 15,
            isCharging: true,
            now: t0
        )
        #expect(chargingStaysAwake.shouldHoldAssertion == true)
        #expect(chargingStaysAwake.reason == .activeAgents(names: ["omp"]))
    }

    @Test func evaluatorDisabledReleasesAssertionAndClearsGrace() {
        let t0 = Date(timeIntervalSince1970: 1_750_000_000)
        let result = KeepAwakeEvaluator.evaluate(
            isEnabled: false,
            manualExpiresAt: nil,
            isManualActive: true,
            autoAgentEnabled: true,
            countBlockedAsActive: true,
            idleTimeout: .fiveMinutes,
            agents: [KeepAwakeAgentRecord(id: "s1:b1", name: "omp", source: .rex, state: .working)],
            lastAgentActiveAt: t0,
            lastActiveAgentNames: ["omp"],
            pauseOnLowBattery: false,
            lowBatteryThreshold: 20,
            batteryPercent: 100,
            isCharging: true,
            now: t0
        )
        #expect(result.shouldHoldAssertion == false)
        #expect(result.reason == .off)
        #expect(result.nextDeadline == nil)
        #expect(result.updatedLastAgentActiveAt == nil)
        #expect(result.updatedLastActiveAgentNames.isEmpty)
    }

    @Test func formattingRemainingTime() {
        #expect(KeepAwakeFormatting.remainingTime(-5) == "0s")
        #expect(KeepAwakeFormatting.remainingTime(0) == "0s")
        #expect(KeepAwakeFormatting.remainingTime(42) == "42s")
        #expect(KeepAwakeFormatting.remainingTime(60) == "1m")
        #expect(KeepAwakeFormatting.remainingTime(252) == "4m 12s")
        #expect(KeepAwakeFormatting.remainingTime(3600) == "1h")
        #expect(KeepAwakeFormatting.remainingTime(5400) == "1h 30m")
    }

    // MARK: - RexActivityMonitor Parsers

    @Test func rexParseSessionIDs() {
        let json = """
        {
          "sessions": [
            { "session_id": "sess-1" },
            { "session_id": "sess-2" },
            { "session_id": "sess-1" },
            { "session_id": "" }
          ]
        }
        """
        let ids = RexActivityMonitor.parseSessionIDs(from: Data(json.utf8))
        #expect(ids == ["sess-1", "sess-2"])
    }

    @Test func rexParseTerminalBlockIDsFiltersNonTerminalBlocks() {
        let json = """
        {
          "blocks": [
            { "block_id": "blk-term-1", "creator_name": "com.superlogical.terminal" },
            { "block_id": "blk-browser", "creator_name": "com.superlogical.browser" },
            { "block_id": "blk-term-2", "creator_name": "com.superlogical.terminal" },
            { "block_id": "blk-notes", "creator_name": "com.superlogical.notes" }
          ]
        }
        """
        let ids = RexActivityMonitor.parseTerminalBlockIDs(from: Data(json.utf8))
        #expect(ids == ["blk-term-1", "blk-term-2"])
    }

    @Test func rexParseProgramStatusSingleMultipleFractionalAndEmpty() {
        let singleDoneJSON = """
        {
          "records": [
            {
              "state": "done",
              "app": "omp",
              "effective_app": "omp",
              "updated_at": "2026-12-26T13:37:59.456Z",
              "owner": { "pid": 4242, "name": "node" }
            }
          ]
        }
        """
        let single = RexActivityMonitor.parseProgramStatus(
            from: Data(singleDoneJSON.utf8),
            sessionID: "sess-1",
            blockID: "blk-1"
        )
        #expect(single != nil)
        #expect(single?.id == "sess-1:blk-1")
        #expect(single?.name == "omp")
        #expect(single?.source == .rex)
        #expect(single?.state == .done)
        #expect(single?.updatedAt != nil)

        // Multiple records in one block: picks working over idle/done.
        let multipleJSON = """
        {
          "records": [
            {
              "state": "idle",
              "app": "zsh",
              "updated_at": "2026-12-26T13:38:00Z",
              "owner": { "pid": 100, "name": "zsh" }
            },
            {
              "state": "working",
              "app": "node",
              "effective_app": "claude",
              "updated_at": "2026-12-26T13:37:59.123456Z",
              "owner": { "pid": 200, "name": "node" }
            },
            {
              "state": "done",
              "app": "git",
              "updated_at": "2026-12-26T13:37:50Z"
            }
          ]
        }
        """
        let multi = RexActivityMonitor.parseProgramStatus(
            from: Data(multipleJSON.utf8),
            sessionID: "sess-2",
            blockID: "blk-9"
        )
        #expect(multi?.state == .working)
        #expect(multi?.name == "claude")
        #expect(multi?.updatedAt != nil)

        // Empty records returns nil.
        let emptyJSON = #"{"records":[]}"#
        let empty = RexActivityMonitor.parseProgramStatus(
            from: Data(emptyJSON.utf8),
            sessionID: "sess-1",
            blockID: "blk-1"
        )
        #expect(empty == nil)
    }

    // MARK: - KeepAwakeStore

    @Test @MainActor func storePreferencesPersistAcrossInstances() {
        let defaults = Self.freshDefaults()
        let driver = MockPowerAssertionDriver()
        let store = KeepAwakeStore(
            defaults: defaults,
            driver: driver,
            rexFetcher: { .unavailable },
            autoStart: false
        )

        #expect(store.isEnabled == true)
        #expect(store.autoAgentEnabled == true)
        #expect(store.rexIntegrationEnabled == true)
        #expect(store.idleTimeout == .fiveMinutes)
        #expect(store.allowDisplaySleep == true)
        #expect(store.countBlockedAsActive == false)
        #expect(store.pauseOnLowBattery == true)

        store.isEnabled = false
        store.autoAgentEnabled = false
        store.rexIntegrationEnabled = false
        store.idleTimeout = .fifteenMinutes
        store.allowDisplaySleep = false
        store.countBlockedAsActive = true
        store.pauseOnLowBattery = false
        store.stop()

        let reloaded = KeepAwakeStore(
            defaults: defaults,
            driver: MockPowerAssertionDriver(),
            rexFetcher: { .unavailable },
            autoStart: false
        )
        #expect(reloaded.isEnabled == false)
        #expect(reloaded.autoAgentEnabled == false)
        #expect(reloaded.rexIntegrationEnabled == false)
        #expect(reloaded.idleTimeout == .fifteenMinutes)
        #expect(reloaded.allowDisplaySleep == false)
        #expect(reloaded.countBlockedAsActive == true)
        #expect(reloaded.pauseOnLowBattery == false)
        reloaded.stop()
    }

    @Test @MainActor func storeManualActivateModeSwitchAndDeactivate() {
        let defaults = Self.freshDefaults()
        let clock = TestClock()
        let driver = MockPowerAssertionDriver()
        let store = KeepAwakeStore(
            defaults: defaults,
            driver: driver,
            rexFetcher: { .unavailable },
            now: { clock.now },
            autoStart: false
        )

        #expect(store.isAwake == false)
        #expect(driver.acquireCalls.isEmpty)

        // Default allowDisplaySleep == true -> .systemOnly
        store.activateManual(.thirtyMinutes)
        #expect(store.isAwake == true)
        #expect(store.isManualActive == true)
        #expect(store.hasCountdown == true)
        #expect(store.statusTitle == "Awake")
        #expect(store.statusDetail(at: clock.now) == "Manual · 30m left")
        #expect(driver.isHeld == true)
        #expect(driver.currentMode == .systemOnly)
        #expect(driver.acquireCalls.count == 1)

        // Toggling allowDisplaySleep to false upgrades to .systemAndDisplay.
        store.allowDisplaySleep = false
        #expect(driver.isHeld == true)
        #expect(driver.currentMode == .systemAndDisplay)
        #expect(driver.acquireCalls.count == 2)

        // Deactivating releases driver.
        store.deactivateManual()
        #expect(store.isAwake == false)
        #expect(store.isManualActive == false)
        #expect(store.reason == .off)
        #expect(driver.isHeld == false)
        #expect(driver.releaseCount == 1)

        store.stop()
    }

    @Test @MainActor func storeRexAgentLifecycleGraceAndExpiryReleasesAssertion() async {
        let defaults = Self.freshDefaults()
        let clock = TestClock()
        let driver = MockPowerAssertionDriver()
        let rexSource = TestRexSource(RexActivitySnapshot(
            isReachable: true,
            records: [
                KeepAwakeAgentRecord(id: "s1:b1", name: "omp", source: .rex, state: .working, updatedAt: clock.now)
            ]
        ))

        let store = KeepAwakeStore(
            defaults: defaults,
            driver: driver,
            rexFetcher: { rexSource.current() },
            now: { clock.now },
            autoStart: false
        )
        store.idleTimeout = .fiveMinutes

        // Poll Rex while agent is working -> acquires assertion.
        store.refreshNow()
        await waitUntil { store.lastRexCheckAt != nil }

        #expect(store.rexReachable == true)
        #expect(store.isAwake == true)
        #expect(store.reason == .activeAgents(names: ["omp"]))
        #expect(store.activeAgents.count == 1)
        #expect(store.statusDetail(at: clock.now) == "omp working")
        #expect(driver.isHeld == true)
        #expect(driver.currentMode == .systemOnly)

        // Agent finishes -> enters 5m idle grace, assertion remains held.
        clock.advance(by: 60)
        let workingEndedAt = clock.now.addingTimeInterval(-60)
        let firstCheck = store.lastRexCheckAt
        rexSource.set(RexActivitySnapshot(
            isReachable: true,
            records: [
                KeepAwakeAgentRecord(id: "s1:b1", name: "omp", source: .rex, state: .done, updatedAt: clock.now)
            ]
        ))
        store.refreshNow()
        await waitUntil { store.lastRexCheckAt != firstCheck }

        #expect(store.isAwake == true)
        #expect(store.hasCountdown == true)
        #expect(store.statusTitle == "Idle grace")
        #expect(store.reason == .agentIdleGrace(
            until: workingEndedAt.addingTimeInterval(5 * 60),
            lastActiveNames: ["omp"]
        ))
        #expect(driver.isHeld == true)
        #expect(driver.releaseCount == 0)

        // Advance clock past idleTimeout -> evaluateNow releases assertion!
        clock.advance(by: 5 * 60)
        store.evaluateNow()

        #expect(store.isAwake == false)
        #expect(store.reason == .off)
        #expect(store.hasCountdown == false)
        #expect(driver.isHeld == false)
        #expect(driver.releaseCount == 1)

        store.stop()
    }

    @Test @MainActor func storeStopCleanlyReleasesHeldAssertion() {
        let defaults = Self.freshDefaults()
        let driver = MockPowerAssertionDriver()
        let store = KeepAwakeStore(
            defaults: defaults,
            driver: driver,
            rexFetcher: { .unavailable },
            autoStart: false
        )

        store.toggleManualIndefinite()
        #expect(store.isAwake == true)
        #expect(store.reason == .manual(until: nil))
        #expect(driver.isHeld == true)
        #expect(driver.releaseCount == 0)

        store.stop()
        #expect(store.isAwake == false)
        #expect(store.reason == .off)
        #expect(driver.isHeld == false)
        #expect(driver.releaseCount == 1)

        // Calling stop() again is idempotent and does not double-release.
        store.stop()
        #expect(driver.releaseCount == 1)
    }

    @MainActor
    private func waitUntil(
        timeoutIterations: Int = 200,
        condition: @MainActor () -> Bool
    ) async {
        for _ in 0..<timeoutIterations {
            if condition() { return }
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(5))
        }
    }
}
