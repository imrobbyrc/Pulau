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
