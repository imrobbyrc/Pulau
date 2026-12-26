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

    var displayLocation: IslandDisplayLocation {
        get {
            defaults.string(forKey: "islandDisplayLocation")
                .flatMap(IslandDisplayLocation.init(rawValue:)) ?? .builtIn
        }
        nonmutating set { defaults.set(newValue.rawValue, forKey: "islandDisplayLocation") }
    }

    var preferredDisplayUUID: String? {
        get { defaults.string(forKey: "islandPreferredDisplayUUID") }
        nonmutating set {
            if let newValue, !newValue.isEmpty {
                defaults.set(newValue, forKey: "islandPreferredDisplayUUID")
            } else {
                defaults.removeObject(forKey: "islandPreferredDisplayUUID")
            }
        }
    }

    var autoSwitchDisplay: Bool {
        get {
            guard defaults.object(forKey: "islandAutoSwitchDisplay") != nil else { return true }
            return defaults.bool(forKey: "islandAutoSwitchDisplay")
        }
        nonmutating set { defaults.set(newValue, forKey: "islandAutoSwitchDisplay") }
    }

    var hideInFullscreen: Bool {
        get {
            guard defaults.object(forKey: "islandHideInFullscreen") != nil else { return true }
            return defaults.bool(forKey: "islandHideInFullscreen")
        }
        nonmutating set { defaults.set(newValue, forKey: "islandHideInFullscreen") }
    }

    var batteryAlertsEnabled: Bool {
        get {
            guard defaults.object(forKey: "islandBatteryAlertsEnabled") != nil else { return true }
            return defaults.bool(forKey: "islandBatteryAlertsEnabled")
        }
        nonmutating set { defaults.set(newValue, forKey: "islandBatteryAlertsEnabled") }
    }

    var deviceConnectAlertsEnabled: Bool {
        get {
            guard defaults.object(forKey: "islandDeviceConnectAlertsEnabled") != nil else { return true }
            return defaults.bool(forKey: "islandDeviceConnectAlertsEnabled")
        }
        nonmutating set { defaults.set(newValue, forKey: "islandDeviceConnectAlertsEnabled") }
    }

    var globalShortcutsEnabled: Bool {
        get {
            guard defaults.object(forKey: "islandGlobalShortcutsEnabled") != nil else { return true }
            return defaults.bool(forKey: "islandGlobalShortcutsEnabled")
        }
        nonmutating set { defaults.set(newValue, forKey: "islandGlobalShortcutsEnabled") }
    }

    var notificationPauseUntil: Date? {
        get { defaults.object(forKey: "notificationPauseUntil") as? Date }
        nonmutating set {
            if let newValue {
                defaults.set(newValue, forKey: "notificationPauseUntil")
            } else {
                defaults.removeObject(forKey: "notificationPauseUntil")
            }
        }
    }
}
