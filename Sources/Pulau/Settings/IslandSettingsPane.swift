import AppKit
import SwiftUI

/// Island settings, laid out like Atoll's panes: grouped `Form` sections with
/// plain rows and descriptive footers.
struct IslandSettingsPane: View {
    @ObservedObject var watcher: NotificationWatcher
    @ObservedObject var devices: DeviceBatteryStore
    @ObservedObject var compress: VideoCompressStore
    @ObservedObject var vault: BitwardenVaultStore
    @StateObject private var launchAtLogin = LaunchAtLoginController()

    var body: some View {
        Form {
            lookSection
            expansionSection
            displaySection
            batterySection
            videoSection
            vaultSection
            systemSection
        }
        .formStyle(.grouped)
        .onAppear { launchAtLogin.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            launchAtLogin.refresh()
        }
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
            }

            Toggle(isOn: $watcher.autoSwitchDisplay) {
                rowLabel("Follow main display", "If the selected display disconnects, temporarily use the main display until it returns.")
            }

            Toggle(isOn: $watcher.hideInFullscreen) {
                rowLabel("Hide in fullscreen", "Keep the island offscreen while another app fills the selected display.")
            }

            caption("Notchless displays show a floating capsule just below the menu bar.")
        } header: {
            Text("Display")
        }
    }

    private var batterySection: some View {
        Section {
            Toggle(isOn: $watcher.batteryAlertsEnabled) {
                rowLabel("Battery alerts", "Show charging, low battery (20%), and full charge (100%) alerts on the island.")
            }

            Toggle(isOn: $devices.isEnabled) {
                rowLabel("Device battery", "List connected AirPods, iPhone, iPad, and Bluetooth accessory battery levels under the usage panel.")
            }
        } header: {
            Text("Battery")
        } footer: {
            Text("The device list refreshes every 30 seconds and hides itself when nothing reports a battery.")
        }
    }

    private var videoSection: some View {
        Section {
            Toggle(isOn: $compress.isEnabled) {
                rowLabel("Drop to compress video", "Drag a video onto the island to compress it locally with hardware encoding.")
            }

            Picker("Quality preset", selection: $compress.selectedPreset) {
                ForEach(VideoCompressPreset.allCases) { preset in
                    Text(preset.label).tag(preset)
                }
            }
            .disabled(!compress.isEnabled)

            caption(compress.selectedPreset.summary)
        } header: {
            Text("Video")
        } footer: {
            Text("Output lands next to the source as “name-compressed”. Jobs queue one at a time; agent requests keep priority. Audio is kept and re-encoded to AAC.")
        }
    }

    private var vaultSection: some View {
        Section {
            Toggle(isOn: $vault.isEnabled) {
                rowLabel(
                    "Bitwarden vault",
                    "Swipe left on the expanded island to search logins and copy passwords, usernames, one-time codes, and URLs."
                )
            }

            if vault.isEnabled {
                HStack {
                    Text("CLI status")
                    Spacer(minLength: 12)
                    Text(vaultStatus)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if vault.phase == .cliMissing {
                    HStack {
                        CopyFeedbackButton(text: "brew install bitwarden-cli", title: "Copy install command")
                        caption("Then run bw login once in Terminal.")
                    }
                } else if vault.phase == .loggedOut {
                    HStack {
                        CopyFeedbackButton(text: "bw login", title: "Copy login command")
                        caption("Sign in once in Terminal, then reopen the vault page.")
                    }
                }
            }

            Toggle(isOn: $vault.isTouchIDEnabled) {
                rowLabel(
                    "Touch ID unlock",
                    "Stores the master password in a device-only Keychain item, released only after Touch ID succeeds, so re-locks skip typing."
                )
            }
            .disabled(!vault.isEnabled || !BitwardenBiometry.isAvailable())

            if vault.isTouchIDEnabled && !BitwardenBiometry.isAvailable() {
                caption("Touch ID is not set up on this Mac; unlock will ask for the master password.")
            }

            Picker("Auto-lock", selection: $vault.autoLockMinutes) {
                ForEach(BitwardenVaultStore.autoLockOptions, id: \.self) { minutes in
                    Text(minutes == 0 ? "When Pulau quits" : "\(minutes) minutes").tag(minutes)
                }
            }
            .disabled(!vault.isEnabled)

            Picker("Clear clipboard after", selection: $vault.clipboardClearSeconds) {
                ForEach(BitwardenVaultStore.clipboardClearOptions, id: \.self) { seconds in
                    Text(seconds == 0 ? "Never" : "\(seconds) seconds").tag(seconds)
                }
            }
            .disabled(!vault.isEnabled)

            caption("Passwords are never shown, only copied. The CLI session key lives in your Keychain.")
        } header: {
            Text("Vault")
        } footer: {
            Text("Uses the Bitwarden CLI (bw). The vault page appears when you swipe left on the usage panel; swipe right to return.")
        }
    }

    private var vaultStatus: String {
        switch vault.phase {
        case .disabled: "Off"
        case .checking: "Checking…"
        case .cliMissing: "CLI not installed"
        case .loggedOut: "CLI not signed in"
        case .locked: "Locked"
        case .unlocking: "Unlocking…"
        case .loading: "Loading…"
        case .ready: "Unlocked"
        case .failed(let message): message
        }
    }

    private var systemSection: some View {
        Section {
            Toggle(isOn: Binding(
                get: { launchAtLogin.isEnabled },
                set: { launchAtLogin.setEnabled($0) }
            )) {
                rowLabel("Launch at Login", launchAtLogin.subtitle)
            }

            if launchAtLogin.requiresApproval {
                Button("Open Login Items…") {
                    launchAtLogin.openLoginItemsSettings()
                }
            }

            Toggle(isOn: $watcher.globalShortcutsEnabled) {
                rowLabel("Global shortcuts", "Toggle the island or open Session Center from anywhere.")
            }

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
            .opacity(watcher.globalShortcutsEnabled ? 1 : 0.45)
            .padding(.vertical, 2)
        } header: {
            Text("System")
        }
    }

    // MARK: - Helpers

    private func rowLabel(_ title: String, _ subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
            Text(subtitle)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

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
