import Foundation

struct IslandPreferences {
    let defaults: UserDefaults

    init(defaults: UserDefaults) {
        self.defaults = defaults
        Self.migrateLegacyGeometryDefaults(in: defaults)
    }

    private static func migrateLegacyGeometryDefaults(in defaults: UserDefaults) {
        defaults.removeObject(forKey: "islandExpandedHeight")
        defaults.removeObject(forKey: "islandExpandedHorizontalPadding")
        defaults.removeObject(forKey: "islandExpandedVerticalPadding")

        for (key, oldValue, newValue) in [
            ("islandBottomCornerRadius", CGFloat(34), IslandState.expandedDefaultRadius),
            ("islandCollapsedHeight", CGFloat(33), IslandState.collapsedDefaultHeight),
        ] {
            guard let stored = defaults.object(forKey: key) as? NSNumber,
                  stored.doubleValue == Double(oldValue) else { continue }
            defaults.set(Double(newValue), forKey: key)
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

    var bottomCornerRadius: CGFloat {
        get {
            let value = defaults.object(forKey: "islandBottomCornerRadius") as? CGFloat ?? IslandState.expandedDefaultRadius
            return min(60, max(0, value))
        }
        nonmutating set { defaults.set(min(60, max(0, newValue)), forKey: "islandBottomCornerRadius") }
    }

    var collapsedHeight: CGFloat {
        get {
            let value = defaults.object(forKey: "islandCollapsedHeight") as? CGFloat ?? IslandState.collapsedDefaultHeight
            return min(48, max(24, value))
        }
        nonmutating set { defaults.set(min(48, max(24, newValue)), forKey: "islandCollapsedHeight") }
    }

    var collapsedBottomCornerRadius: CGFloat {
        get {
            let value = defaults.object(forKey: "islandCollapsedBottomCornerRadius") as? CGFloat ?? IslandState.collapsedDefaultRadius
            return min(30, max(0, value))
        }
        nonmutating set { defaults.set(min(30, max(0, newValue)), forKey: "islandCollapsedBottomCornerRadius") }
    }

}
