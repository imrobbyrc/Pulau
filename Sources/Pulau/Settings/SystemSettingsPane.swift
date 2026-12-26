import AppKit
import SwiftUI

/// Startup login item and system-wide keyboard shortcuts.
struct SystemSettingsPane: View {
    @ObservedObject var watcher: NotificationWatcher
    @StateObject private var launchAtLogin = LaunchAtLoginController()

    var body: some View {
        Form {
            startupSection
            shortcutsSection
        }
        .formStyle(.grouped)
        .onAppear { launchAtLogin.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            launchAtLogin.refresh()
        }
    }

    // MARK: - Sections

    private var startupSection: some View {
        Section {
            Toggle(isOn: Binding(
                get: { launchAtLogin.isEnabled },
                set: { launchAtLogin.setEnabled($0) }
            )) {
                SettingsRowLabel("Launch at Login", launchAtLogin.subtitle)
            }

            if launchAtLogin.requiresApproval {
                Button("Open Login Items…") {
                    launchAtLogin.openLoginItemsSettings()
                }
            }
        } header: {
            Text("Startup")
        }
    }

    private var shortcutsSection: some View {
        Section {
            Toggle(isOn: $watcher.globalShortcutsEnabled) {
                SettingsRowLabel("Global shortcuts", "Toggle the island or open Session Center from anywhere.")
            }

            ForEach(GlobalShortcut.allCases, id: \.self) { shortcut in
                LabeledContent(shortcut.displayName) {
                    Text(shortcut.shortcutLabel)
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(.quaternary, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                }
                .opacity(watcher.globalShortcutsEnabled ? 1 : 0.45)
            }
        } header: {
            Text("Global Shortcuts")
        }
    }
}
