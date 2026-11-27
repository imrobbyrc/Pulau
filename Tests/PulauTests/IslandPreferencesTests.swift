import Foundation
import XCTest
@testable import Pulau

final class IslandPreferencesTests: XCTestCase {
    func testGeometryPreferencesClampToSupportedRanges() throws {
        let suite = "PulauTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(999, forKey: "islandExpandedHeight")
        defaults.set(-10, forKey: "islandBottomCornerRadius")
        defaults.set(99, forKey: "islandCollapsedHeight")
        defaults.set(-10, forKey: "islandCollapsedBottomCornerRadius")
        defaults.set(99, forKey: "islandExpandedHorizontalPadding")
        defaults.set(-10, forKey: "islandExpandedVerticalPadding")
        let preferences = IslandPreferences(defaults: defaults)
        XCTAssertEqual(preferences.expandedHeight, 220)
        XCTAssertEqual(preferences.bottomCornerRadius, 0)
        XCTAssertEqual(preferences.collapsedHeight, 48)
        XCTAssertEqual(preferences.collapsedBottomCornerRadius, 0)
        XCTAssertEqual(preferences.expandedHorizontalPadding, 48)
        XCTAssertEqual(preferences.expandedVerticalPadding, 0)
    }

    func testSettingsPersistAcrossInstances() throws {
        let suite = "PulauTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = IslandPreferences(defaults: defaults)
        XCTAssertFalse(preferences.notificationsEnabled)
        XCTAssertEqual(preferences.look, .glassy)
        XCTAssertEqual(preferences.expandPreference, .default)
        XCTAssertEqual(preferences.expandedHeight, 130)
        XCTAssertEqual(preferences.bottomCornerRadius, 34)
        XCTAssertEqual(preferences.collapsedHeight, 33)
        XCTAssertEqual(preferences.collapsedBottomCornerRadius, 18)
        XCTAssertEqual(preferences.expandedHorizontalPadding, 20)
        XCTAssertEqual(preferences.expandedVerticalPadding, 16)
        preferences.expandPreference = .minimal
        preferences.notificationsEnabled = true
        preferences.look = .solid
        preferences.expandedHeight = 198
        preferences.bottomCornerRadius = 48
        preferences.collapsedHeight = 40
        preferences.collapsedBottomCornerRadius = 22
        preferences.expandedHorizontalPadding = 32
        preferences.expandedVerticalPadding = 12
        let reloaded = IslandPreferences(defaults: defaults)
        XCTAssertTrue(reloaded.notificationsEnabled)
        XCTAssertEqual(reloaded.look, .solid)
        XCTAssertEqual(reloaded.expandPreference, .minimal)
        XCTAssertEqual(reloaded.expandedHeight, 198)
        XCTAssertEqual(reloaded.bottomCornerRadius, 48)
        XCTAssertEqual(reloaded.collapsedHeight, 40)
        XCTAssertEqual(reloaded.collapsedBottomCornerRadius, 22)
        XCTAssertEqual(reloaded.expandedHorizontalPadding, 32)
        XCTAssertEqual(reloaded.expandedVerticalPadding, 12)
        reloaded.notificationsEnabled = false
        reloaded.look = .systemExperimental
        XCTAssertEqual(preferences.look, .systemExperimental)
        reloaded.look = .glassy
        XCTAssertFalse(preferences.notificationsEnabled)
        XCTAssertEqual(preferences.look, .glassy)
    }
}
