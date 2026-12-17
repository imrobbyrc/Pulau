import AppKit
import SwiftUI

/// Island appearance and hover behavior, presented in the app's Dynamic-Notch
/// style card layout.
struct IslandSettingsPane: View {
    @ObservedObject var watcher: NotificationWatcher
    @StateObject private var launchAtLogin = LaunchAtLoginController()

    var body: some View {
        SettingsPage {
            SettingsCard(title: "Look") {
                Picker("Island look", selection: $watcher.look) {
                    ForEach(IslandLook.allCases, id: \.self) { look in
                        Text(look.label).tag(look)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()

                Text(lookDescription)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            SettingsCard(title: "Expansion") {
                Picker("Expand on hover", selection: $watcher.expandPreference) {
                    ForEach(ExpandPreference.allCases, id: \.self) { preference in
                        Text(preference.label).tag(preference)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()

                Text(expandDescription)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            SettingsCard(title: "Display", spacing: 14) {
                SettingsIconDetailRow(
                    title: "Show island on",
                    subtitle: displayDescription,
                    systemImage: "display",
                    tint: .blue
                ) {
                    VStack(alignment: .leading, spacing: 8) {
                        Picker("Show island on", selection: $watcher.displayLocation) {
                            ForEach(IslandDisplayLocation.allCases) { location in
                                Text(location.title).tag(location)
                            }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .frame(maxWidth: 320, alignment: .leading)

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
                            .frame(maxWidth: 320, alignment: .leading)
                        }
                    }
                }

                divider

                SettingsIconToggleRow(
                    title: "Follow main display",
                    subtitle: "If the selected display disconnects, temporarily use the main display until it returns.",
                    systemImage: "arrow.triangle.2.circlepath.display",
                    tint: .teal,
                    isOn: $watcher.autoSwitchDisplay
                )

                divider

                SettingsIconToggleRow(
                    title: "Hide in fullscreen",
                    subtitle: "Keep the island offscreen while another app fills the selected display.",
                    systemImage: "rectangle.inset.filled",
                    tint: .purple,
                    isOn: $watcher.hideInFullscreen
                )

                Text("Notchless displays show a floating capsule just below the menu bar.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            SettingsCard(title: "Battery") {
                SettingsIconToggleRow(
                    title: "Battery alerts",
                    subtitle: "Show charging, low battery (20%), and full charge (100%) alerts on the island.",
                    systemImage: "battery.75percent.charge",
                    tint: .green,
                    isOn: $watcher.batteryAlertsEnabled
                )
            }

            systemCard
        }
        .onAppear { launchAtLogin.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            launchAtLogin.refresh()
        }
    }

    private var systemCard: some View {
        SettingsCard(title: "System", spacing: 14) {
            SettingsIconToggleRow(
                title: "Launch at Login",
                subtitle: launchAtLogin.subtitle,
                systemImage: "power",
                tint: .orange,
                isOn: Binding(
                    get: { launchAtLogin.isEnabled },
                    set: { launchAtLogin.setEnabled($0) }
                )
            )

            if launchAtLogin.requiresApproval {
                Button("Open Login Items…") {
                    launchAtLogin.openLoginItemsSettings()
                }
                .buttonStyle(.bordered)
            }

            divider

            SettingsIconToggleRow(
                title: "Global shortcuts",
                subtitle: "Toggle the island or open Session Center from anywhere.",
                systemImage: "keyboard",
                tint: .indigo,
                isOn: $watcher.globalShortcutsEnabled
            )

            VStack(alignment: .leading, spacing: 6) {
                ForEach(GlobalShortcut.allCases, id: \.self) { shortcut in
                    HStack {
                        Text(shortcut.displayName)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer(minLength: 12)
                        Text(shortcut.shortcutLabel)
                            .font(.system(.caption, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .padding(.horizontal, 42)
            .opacity(watcher.globalShortcutsEnabled ? 1 : 0.45)
        }
    }

    private var divider: some View {
        Divider().opacity(0.6)
    }

    private var displayDescription: String {
        switch watcher.displayLocation {
        case .builtIn:
            "Prefer the built-in display; falls back to another display when unavailable."
        case .main:
            "Use whichever display macOS currently treats as the main display."
        case .specific:
            "Pin the island to a specific display. The choice is remembered by display ID."
        }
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
