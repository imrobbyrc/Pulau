import Foundation
import XCTest
@testable import Pulau

final class IslandPreferencesTests: XCTestCase {
    func testObsoleteGeometryKeysAreRemoved() throws {
        let suite = "PulauTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let obsoleteKeys = [
            "islandExpandedHeight",
            "islandExpandedHorizontalPadding",
            "islandExpandedVerticalPadding",
            "islandBottomCornerRadius",
            "islandCollapsedHeight",
            "islandCollapsedBottomCornerRadius",
        ]
        for (index, key) in obsoleteKeys.enumerated() {
            defaults.set(index, forKey: key)
        }

        _ = IslandPreferences(defaults: defaults)

        for key in obsoleteKeys {
            XCTAssertNil(defaults.object(forKey: key))
        }
    }

    func testLegacyDefaultsMigrateAndObsoleteKeysDoNotTouchOtherPreferences() throws {
        let suite = "PulauTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(34, forKey: "islandBottomCornerRadius")
        defaults.set(20, forKey: "islandExpandedHorizontalPadding")
        defaults.set(16, forKey: "islandExpandedVerticalPadding")
        defaults.set(33, forKey: "islandCollapsedHeight")
        defaults.set(198, forKey: "islandExpandedHeight")
        defaults.set(IslandLook.solid.rawValue, forKey: "islandLook")
        defaults.set(true, forKey: "notificationsEnabled")

        let preferences = IslandPreferences(defaults: defaults)

        XCTAssertEqual(preferences.look, .solid)
        XCTAssertTrue(preferences.notificationsEnabled)
        XCTAssertNil(defaults.object(forKey: "islandExpandedHeight"))
        XCTAssertNil(defaults.object(forKey: "islandExpandedHorizontalPadding"))
        XCTAssertNil(defaults.object(forKey: "islandExpandedVerticalPadding"))
        XCTAssertNil(defaults.object(forKey: "islandBottomCornerRadius"))
        XCTAssertNil(defaults.object(forKey: "islandCollapsedHeight"))
    }

    func testSettingsPersistAcrossInstances() throws {
        let suite = "PulauTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = IslandPreferences(defaults: defaults)
        XCTAssertFalse(preferences.notificationsEnabled)
        XCTAssertEqual(preferences.look, .glassy)
        XCTAssertEqual(preferences.expandPreference, .default)
        XCTAssertNil(defaults.object(forKey: "islandExpandedHeight"))
        XCTAssertNil(defaults.object(forKey: "islandExpandedHorizontalPadding"))
        XCTAssertNil(defaults.object(forKey: "islandExpandedVerticalPadding"))

        preferences.expandPreference = .minimal
        preferences.notificationsEnabled = true
        preferences.look = .solid
        let reloaded = IslandPreferences(defaults: defaults)
        XCTAssertTrue(reloaded.notificationsEnabled)
        XCTAssertEqual(reloaded.look, .solid)
        XCTAssertEqual(reloaded.expandPreference, .minimal)
        XCTAssertNil(defaults.object(forKey: "islandExpandedHeight"))
        XCTAssertNil(defaults.object(forKey: "islandExpandedHorizontalPadding"))
        XCTAssertNil(defaults.object(forKey: "islandExpandedVerticalPadding"))

        reloaded.notificationsEnabled = false
        reloaded.look = .systemExperimental
        XCTAssertEqual(preferences.look, .systemExperimental)
        reloaded.look = .glassy
        XCTAssertFalse(preferences.notificationsEnabled)
        XCTAssertEqual(preferences.look, .glassy)
    }
}
