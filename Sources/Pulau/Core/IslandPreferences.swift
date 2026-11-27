import Foundation

struct IslandPreferences {
    let defaults: UserDefaults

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

    var expandedHeight: CGFloat {
        get {
            let value = defaults.object(forKey: "islandExpandedHeight") as? CGFloat ?? IslandState.expandedDefaultHeight
            return min(220, max(120, value))
        }
        nonmutating set { defaults.set(min(220, max(120, newValue)), forKey: "islandExpandedHeight") }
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

    var expandedHorizontalPadding: CGFloat {
        get {
            let value = defaults.object(forKey: "islandExpandedHorizontalPadding") as? CGFloat ?? IslandState.expandedDefaultHorizontalPadding
            return min(48, max(0, value))
        }
        nonmutating set { defaults.set(min(48, max(0, newValue)), forKey: "islandExpandedHorizontalPadding") }
    }

    var expandedVerticalPadding: CGFloat {
        get {
            let value = defaults.object(forKey: "islandExpandedVerticalPadding") as? CGFloat ?? IslandState.expandedDefaultVerticalPadding
            return min(32, max(0, value))
        }
        nonmutating set { defaults.set(min(32, max(0, newValue)), forKey: "islandExpandedVerticalPadding") }
    }
}
