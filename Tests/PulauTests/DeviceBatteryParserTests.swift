import XCTest
@testable import Pulau

final class DeviceBatteryParserTests: XCTestCase {
    func testParsesConnectedBluetoothDevicesWithBatteryLevels() throws {
        let json = #"""
        {
          "SPBluetoothDataType": [
            {
              "controller_properties": {"controller_state": "attrib_on"},
              "device_connected": [
                {"Robby's AirPods Pro": {
                  "device_address": "2C:32:6A:F2:90:50",
                  "device_minorType": "Headphones",
                  "device_batteryLevelLeft": "90",
                  "device_batteryLevelRight": "85",
                  "device_batteryLevelCase": "100"
                }},
                {"Magic Mouse": {
                  "device_address": "AA:BB:CC:DD:EE:01",
                  "device_minorType": "Mouse",
                  "device_batteryLevel": "100%"
                }},
                {"Hub Device": {
                  "device_address": "AA:BB:CC:DD:EE:02",
                  "device_minorType": "Keyboard"
                }}
              ],
              "device_not_connected": [
                {"Far AirPods": {"device_address": "AA:BB:CC:DD:EE:03"}}
              ]
            }
          ]
        }
        """#.data(using: .utf8)!

        let devices = DeviceBatteryParser.parseBluetooth(json)

        XCTAssertEqual(devices.count, 3)
        let airPods = try XCTUnwrap(devices.first { $0.name.contains("AirPods") })
        XCTAssertEqual(airPods.kind, .headphones)
        // Weakest working cell, not the case, is the displayed level.
        XCTAssertEqual(airPods.percent, 85)
        XCTAssertEqual(airPods.id, "2C:32:6A:F2:90:50")

        let mouse = try XCTUnwrap(devices.first { $0.name == "Magic Mouse" })
        XCTAssertEqual(mouse.kind, .mouse)
        XCTAssertEqual(mouse.percent, 100)

        let keyboard = try XCTUnwrap(devices.first { $0.name == "Hub Device" })
        XCTAssertEqual(keyboard.kind, .keyboard)
        XCTAssertNil(keyboard.percent)

        XCTAssertFalse(devices.contains { $0.name == "Far AirPods" })
    }

    func testCaseOnlyBatteryFallsBackToCaseLevel() throws {
        let json = #"""
        {"SPBluetoothDataType": [{"device_connected": [
          {"AirPods": {"device_minorType": "Headphones", "device_batteryLevelCase": "42"}}
        ]}]}
        """#.data(using: .utf8)!
        let devices = DeviceBatteryParser.parseBluetooth(json)
        XCTAssertEqual(devices.first?.percent, 42)
    }

    func testClassifiesByMinorTypeThenName() {
        XCTAssertEqual(DeviceBatteryParser.classify(name: "Random", minorType: "Headset"), .headphones)
        XCTAssertEqual(DeviceBatteryParser.classify(name: "iPhone 15", minorType: nil), .phone)
        XCTAssertEqual(DeviceBatteryParser.classify(name: "iPad Pro", minorType: nil), .tablet)
        XCTAssertEqual(DeviceBatteryParser.classify(name: "Desk Trackpad", minorType: nil), .trackpad)
        XCTAssertEqual(DeviceBatteryParser.classify(name: "Speaker", minorType: nil), .other)
    }

    func testParsesConcatenatedAppleDeviceManagementPlists() throws {
        let iPhonePlist = try plistData(for: [
            "BatteryPercent": 76,
            "BatteryIsCharging": true,
            "DeviceName": "Robby's iPhone",
            "SerialNumber": "SN-1",
        ])
        let iPadPlist = try plistData(for: [
            "BatteryPercent": 99,
            "BatteryIsCharging": false,
            "DeviceName": "iPad",
            "SerialNumber": "SN-2",
        ])
        let devices = DeviceBatteryParser.parseAppleDeviceManagement(iPhonePlist + iPadPlist)

        XCTAssertEqual(devices.count, 2)
        let iPhone = try XCTUnwrap(devices.first { $0.name.contains("iPhone") })
        XCTAssertEqual(iPhone.percent, 76)
        XCTAssertEqual(iPhone.isCharging, true)
        XCTAssertEqual(iPhone.kind, .phone)
        let iPad = try XCTUnwrap(devices.first { $0.name == "iPad" })
        XCTAssertEqual(iPad.kind, .tablet)
        XCTAssertEqual(iPad.percent, 99)
    }

    func testAppleDeviceManagementSkipsEntriesWithoutBattery() throws {
        let data = try plistData(for: [
            "DeviceName": "No Battery",
            "BatteryPercent": 120,
        ])
        XCTAssertTrue(DeviceBatteryParser.parseAppleDeviceManagement(data).isEmpty)
    }

    @MainActor
    func testDeviceBatteryStorePollsAndUpdatesMacBattery() async throws {
        let suiteName = "DeviceBatteryStoreTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        final class SnapshotBox: @unchecked Sendable {
            private let lock = NSLock()
            private var value: BatterySnapshot?

            init(_ initial: BatterySnapshot?) {
                self.value = initial
            }

            var current: BatterySnapshot? {
                get { lock.withLock { value } }
                set { lock.withLock { value = newValue } }
            }
        }

        let box = SnapshotBox(
            BatterySnapshot(percentage: 12, isCharging: false, isPluggedIn: false, isPresent: true)
        )
        let store = DeviceBatteryStore(
            defaults: defaults,
            pollInterval: 0.05,
            snapshotProvider: { box.current },
            peripheralFetcher: { [] }
        )

        XCTAssertEqual(store.macBattery?.percent, 12)
        XCTAssertEqual(store.macBattery?.isCharging, false)
        XCTAssertEqual(store.macBattery?.isPluggedIn, false)

        box.current = BatterySnapshot(percentage: 63, isCharging: true, isPluggedIn: true, isPresent: true)

        let deadline = Date().addingTimeInterval(2.0)
        while store.macBattery?.percent != 63 && Date() < deadline {
            try await Task.sleep(for: .milliseconds(25))
        }

        XCTAssertEqual(store.macBattery?.percent, 63)
        XCTAssertEqual(store.macBattery?.isCharging, true)
        XCTAssertEqual(store.macBattery?.isPluggedIn, true)
    }

    @MainActor
    func testDeviceBatteryStoreStopsUpdatingWhenDisabled() async throws {
        let suiteName = "DeviceBatteryStoreTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        final class CounterBox: @unchecked Sendable {
            private let lock = NSLock()
            private var snapshot = BatterySnapshot(
                percentage: 45,
                isCharging: false,
                isPluggedIn: false,
                isPresent: true
            )
            private var reads = 0

            func read() -> BatterySnapshot? {
                lock.withLock {
                    reads += 1
                    return snapshot
                }
            }

            func update(_ next: BatterySnapshot) {
                lock.withLock { snapshot = next }
            }

            var readCount: Int {
                lock.withLock { reads }
            }
        }

        let box = CounterBox()
        let store = DeviceBatteryStore(
            defaults: defaults,
            pollInterval: 0.05,
            snapshotProvider: { box.read() },
            peripheralFetcher: { [] }
        )

        XCTAssertEqual(store.macBattery?.percent, 45)

        store.isEnabled = false
        XCTAssertNil(store.macBattery)
        XCTAssertTrue(store.devices.isEmpty)

        try await Task.sleep(for: .milliseconds(50))
        let readsAfterDisable = box.readCount
        box.update(BatterySnapshot(percentage: 88, isCharging: true, isPluggedIn: true, isPresent: true))

        try await Task.sleep(for: .milliseconds(200))

        XCTAssertNil(store.macBattery)
        XCTAssertEqual(box.readCount, readsAfterDisable)
    }

    @MainActor
    func testRefreshPeripheralsIfStaleThrottlesPeripheralFetchesWhileUpdatingMacBattery() async throws {
        let suiteName = "DeviceBatteryStoreTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        final class StateBox: @unchecked Sendable {
            private let lock = NSLock()
            private var currentDate: Date
            private var snapshot: BatterySnapshot
            private var peripherals: [DeviceBattery]
            private var fetchCount = 0

            init(date: Date, snapshot: BatterySnapshot, peripherals: [DeviceBattery]) {
                self.currentDate = date
                self.snapshot = snapshot
                self.peripherals = peripherals
            }

            var now: Date {
                get { lock.withLock { currentDate } }
                set { lock.withLock { currentDate = newValue } }
            }

            var currentSnapshot: BatterySnapshot {
                get { lock.withLock { snapshot } }
                set { lock.withLock { snapshot = newValue } }
            }

            func setPeripherals(_ next: [DeviceBattery]) {
                lock.withLock { peripherals = next }
            }

            func fetch() -> [DeviceBattery] {
                lock.withLock {
                    fetchCount += 1
                    return peripherals
                }
            }

            var peripheralFetchCount: Int {
                lock.withLock { fetchCount }
            }
        }

        let t0 = Date(timeIntervalSinceReferenceDate: 1_000)
        let airPodsInitial = DeviceBattery(id: "airpods", name: "AirPods Pro", percent: 82, kind: .headphones)
        let airPodsLater = DeviceBattery(id: "airpods", name: "AirPods Pro", percent: 78, kind: .headphones)
        let box = StateBox(
            date: t0,
            snapshot: BatterySnapshot(percentage: 50, isCharging: false, isPluggedIn: false, isPresent: true),
            peripherals: [airPodsInitial]
        )
        let store = DeviceBatteryStore(
            defaults: defaults,
            pollInterval: 300,
            snapshotProvider: { box.currentSnapshot },
            peripheralFetcher: { box.fetch() },
            now: { box.now },
            autoStartPolling: false
        )

        // First call refreshes immediately when no peripheral refresh has occurred yet.
        store.refreshPeripheralsIfStale(minInterval: 15)
        XCTAssertEqual(store.macBattery?.percent, 50)

        let firstDeadline = Date().addingTimeInterval(2.0)
        while store.devices != [airPodsInitial] && Date() < firstDeadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertEqual(store.devices, [airPodsInitial])
        XCTAssertEqual(box.peripheralFetchCount, 1)

        // Within the throttle window, macBattery still updates immediately while
        // spawning peripheral fetches is skipped.
        box.now = t0.addingTimeInterval(10)
        box.currentSnapshot = BatterySnapshot(percentage: 64, isCharging: true, isPluggedIn: true, isPresent: true)
        box.setPeripherals([airPodsLater])

        store.refreshPeripheralsIfStale(minInterval: 15)
        XCTAssertEqual(store.macBattery?.percent, 64)
        XCTAssertEqual(store.macBattery?.isCharging, true)

        try await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(box.peripheralFetchCount, 1)
        XCTAssertEqual(store.devices, [airPodsInitial])

        // Once stale (elapsed >= minInterval), peripheral fetches run again.
        box.now = t0.addingTimeInterval(15)
        store.refreshPeripheralsIfStale(minInterval: 15)

        let secondDeadline = Date().addingTimeInterval(2.0)
        while store.devices != [airPodsLater] && Date() < secondDeadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertEqual(box.peripheralFetchCount, 2)
        XCTAssertEqual(store.devices, [airPodsLater])
    }

    // MARK: - Helpers

    private func plistData(for dictionaries: [[String: Any]]) throws -> Data {
        try PropertyListSerialization.data(
            fromPropertyList: dictionaries,
            format: .xml,
            options: 0
        )
    }

    private func plistData(for dictionary: [String: Any]) throws -> Data {
        try plistData(for: [dictionary])
    }
}
