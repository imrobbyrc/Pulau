import SwiftUI

/// Core Island settings: look, hover expansion, display targeting, and battery.
struct IslandSettingsPane: View {
    @ObservedObject var watcher: NotificationWatcher
    @ObservedObject var devices: DeviceBatteryStore

    var body: some View {
        Form {
            lookSection
            expansionSection
            displaySection
            batterySection
        }
        .formStyle(.grouped)
    }

    // MARK: - Sections

    private var lookSection: some View {
        Section {
            Picker("Island look", selection: $watcher.look) {
                ForEach(IslandLook.allCases, id: \.self) { look in
                    Text(look.label).tag(look)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            caption(lookDescription)
        } header: {
            Text("Look")
        } footer: {
            Text("How the island surface is drawn. Experimental uses private APIs and can break after macOS updates.")
        }
    }

    private var expansionSection: some View {
        Section {
            Picker("Expand on hover", selection: $watcher.expandPreference) {
                ForEach(ExpandPreference.allCases, id: \.self) { preference in
                    Text(preference.label).tag(preference)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            caption(expandDescription)
        } header: {
            Text("Expansion")
        }
    }

    private var displaySection: some View {
        Section {
            Picker("Show island on", selection: $watcher.displayLocation) {
                ForEach(IslandDisplayLocation.allCases) { location in
                    Text(location.title).tag(location)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            if watcher.displayLocation == .specific {
                Picker("Display", selection: specificDisplayBinding) {
                    ForEach(watcher.availableDisplays) { option in
                        Text(displayLabel(option)).tag(option.displayUUID)
                    }
                    if let preferred = watcher.preferredDisplayUUID,
                       !watcher.availableDisplays.contains(where: { $0.displayUUID == preferred }) {
                        Text("Disconnected display").tag(preferred)
                    }
                }
                .labelsHidden()

                Toggle(isOn: $watcher.autoSwitchDisplay) {
                    SettingsRowLabel(
                        "Follow main display",
                        "If the selected display disconnects, temporarily use the main display until it returns."
                    )
                }
            }

            Toggle(isOn: $watcher.hideInFullscreen) {
                SettingsRowLabel(
                    "Hide in fullscreen",
                    "Keep the island offscreen while another app fills the selected display."
                )
            }

            caption("Notchless displays show a floating capsule just below the menu bar.")
        } header: {
            Text("Display")
        }
    }

    private var batterySection: some View {
        Section {
            Toggle(isOn: $watcher.batteryAlertsEnabled) {
                SettingsRowLabel(
                    "Battery alerts",
                    "Show charging, low battery (20%), and full charge (100%) alerts on the island."
                )
            }

            Toggle(isOn: $watcher.deviceConnectAlertsEnabled) {
                SettingsRowLabel(
                    "Bluetooth connect pop-up",
                    "Show a brief iOS-style toast with battery level when AirPods or Bluetooth accessories connect."
                )
            }
            .disabled(!devices.isEnabled)

            Toggle(isOn: $devices.isEnabled) {
                SettingsRowLabel(
                    "Device battery",
                    "Show your Mac and connected AirPods, iPhone, iPad, and Bluetooth battery levels on the Battery page of the island."
                )
            }
        } header: {
            Text("Battery")
        } footer: {
            Text("The device list refreshes every 30 seconds and hides itself when nothing reports a battery.")
        }
    }

    // MARK: - Helpers

    private func caption(_ text: String) -> some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(.secondary)
    }

    private var specificDisplayBinding: Binding<String> {
        Binding(
            get: {
                watcher.preferredDisplayUUID
                    ?? watcher.availableDisplays.first(where: \.isMain)?.displayUUID
                    ?? watcher.availableDisplays.first?.displayUUID
                    ?? ""
            },
            set: { watcher.preferredDisplayUUID = $0 }
        )
    }

    private func displayLabel(_ option: IslandDisplayOption) -> String {
        var parts = [option.name]
        if option.isMain { parts.append("Main") }
        if option.hasNotch { parts.append("Notch") }
        return parts.joined(separator: " · ")
    }

    private var lookDescription: String {
        switch watcher.look {
        case .glassy: "Native Liquid Glass with a dark tint."
        case .solid: "Opaque black island; lowest GPU cost."
        case .systemExperimental: "Private-glass variant (macOS 27+); falls back to solid on macOS 26."
        }
    }

    private var expandDescription: String {
        switch watcher.expandPreference {
        case .default: "Hover opens the full usage panel."
        case .minimal: "Hover shows the compact Codex/GLM strip."
        }
    }
}

private extension IslandLook {
    var label: String {
        switch self {
        case .glassy: "Liquid Glass"
        case .solid: "Solid"
        case .systemExperimental: "Experimental"
        }
    }
}

private extension ExpandPreference {
    var label: String {
        switch self {
        case .default: "Full"
        case .minimal: "Minimal"
        }
    }
}
