import Foundation

struct IslandPreferences {
    let defaults: UserDefaults

    init(defaults: UserDefaults) {
        self.defaults = defaults
        Self.removeObsoleteGeometryDefaults(in: defaults)
    }

    /// Geometry controls were removed; island geometry is fixed in code.
    private static func removeObsoleteGeometryDefaults(in defaults: UserDefaults) {
        for key in [
            "islandExpandedHeight",
            "islandExpandedHorizontalPadding",
            "islandExpandedVerticalPadding",
            "islandBottomCornerRadius",
            "islandCollapsedHeight",
            "islandCollapsedBottomCornerRadius",
        ] {
            defaults.removeObject(forKey: key)
        }
    }

    var notificationsEnabled: Bool {
        get { defaults.bool(forKey: "notificationsEnabled") }
        nonmutating set { defaults.set(newValue, forKey: "notificationsEnabled") }
    }

    var expandPreference: ExpandPreference {
        get { defaults.string(forKey: "expandPreference").flatMap(ExpandPreference.init(rawValue:)) ?? .default }
        nonmutating set { defaults.set(newValue.rawValue, forKey: "expandPreference") }
    }

    var look: IslandLook {
        get { defaults.string(forKey: "islandLook").flatMap(IslandLook.init(rawValue:)) ?? .glassy }
        nonmutating set { defaults.set(newValue.rawValue, forKey: "islandLook") }
    }
}
