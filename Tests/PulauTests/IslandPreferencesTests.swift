import Foundation
import XCTest
@testable import Pulau

final class IslandPreferencesTests: XCTestCase {
    func testGeometryPreferencesClampAndRemoveObsoleteExpandedLayoutKeys() throws {
        let suite = "PulauTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(999, forKey: "islandExpandedHeight")
        defaults.set(24, forKey: "islandExpandedHorizontalPadding")
        defaults.set(16, forKey: "islandExpandedVerticalPadding")
        defaults.set(-10, forKey: "islandBottomCornerRadius")
        defaults.set(99, forKey: "islandCollapsedHeight")
        defaults.set(-10, forKey: "islandCollapsedBottomCornerRadius")

        let preferences = IslandPreferences(defaults: defaults)

        XCTAssertNil(defaults.object(forKey: "islandExpandedHeight"))
        XCTAssertNil(defaults.object(forKey: "islandExpandedHorizontalPadding"))
        XCTAssertNil(defaults.object(forKey: "islandExpandedVerticalPadding"))
        XCTAssertEqual(preferences.bottomCornerRadius, 0)
        XCTAssertEqual(preferences.collapsedHeight, 48)
        XCTAssertEqual(preferences.collapsedBottomCornerRadius, 0)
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

        XCTAssertEqual(preferences.bottomCornerRadius, 20)
        XCTAssertEqual(preferences.collapsedHeight, 32)
        XCTAssertEqual(preferences.look, .solid)
        XCTAssertTrue(preferences.notificationsEnabled)
        XCTAssertNil(defaults.object(forKey: "islandExpandedHeight"))
        XCTAssertNil(defaults.object(forKey: "islandExpandedHorizontalPadding"))
        XCTAssertNil(defaults.object(forKey: "islandExpandedVerticalPadding"))
    }

    func testSettingsPersistAcrossInstances() throws {
        let suite = "PulauTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = IslandPreferences(defaults: defaults)
        XCTAssertFalse(preferences.notificationsEnabled)
        XCTAssertEqual(preferences.look, .glassy)
        XCTAssertEqual(preferences.expandPreference, .default)
        XCTAssertEqual(preferences.bottomCornerRadius, 20)
        XCTAssertEqual(preferences.collapsedHeight, 32)
        XCTAssertEqual(preferences.collapsedBottomCornerRadius, 18)
        XCTAssertNil(defaults.object(forKey: "islandExpandedHeight"))
        XCTAssertNil(defaults.object(forKey: "islandExpandedHorizontalPadding"))
        XCTAssertNil(defaults.object(forKey: "islandExpandedVerticalPadding"))
        preferences.expandPreference = .minimal
        preferences.notificationsEnabled = true
        preferences.look = .solid
        preferences.bottomCornerRadius = 48
        preferences.collapsedHeight = 40
        preferences.collapsedBottomCornerRadius = 22
        let reloaded = IslandPreferences(defaults: defaults)
        XCTAssertTrue(reloaded.notificationsEnabled)
        XCTAssertEqual(reloaded.look, .solid)
        XCTAssertEqual(reloaded.expandPreference, .minimal)
        XCTAssertEqual(reloaded.bottomCornerRadius, 48)
        XCTAssertEqual(reloaded.collapsedHeight, 40)
        XCTAssertEqual(reloaded.collapsedBottomCornerRadius, 22)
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
