import SwiftUI

/// Notification capture settings: global toggle plus per-source-app muting.
struct NotificationSettingsPane: View {
    @ObservedObject var watcher: NotificationWatcher

    var body: some View {
        Form {
            Section("Notifications") {
                Toggle(isOn: enabledBinding) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Capture notifications")
                        Text("Watch connected apps and surface their banners on the island.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .toggleStyle(.switch)

                LabeledContent("Status") {
                    Text(watcher.status)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }

            Section("Source Apps") {
                if watcher.sourceApps.isEmpty {
                    Text("No source apps yet. Apps appear here after they send a notification.")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(watcher.sourceApps, id: \.self) { bundleID in
                        Toggle(isOn: enabledBinding(for: bundleID)) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(watcher.displayName(for: bundleID))
                                Text(bundleID)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .textSelection(.enabled)
                            }
                        }
                        .toggleStyle(.switch)
                    }
                }
            }
            .disabled(!watcher.isListening)
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .contentMargins(.top, 8, for: .scrollContent)
    }

    private var enabledBinding: Binding<Bool> {
        Binding(
            get: { watcher.isListening },
            set: { $0 ? watcher.start() : watcher.stop() }
        )
    }

    private func enabledBinding(for bundleID: String) -> Binding<Bool> {
        Binding(
            get: { watcher.isNotificationAppEnabled(bundleID) },
            set: { watcher.setNotificationAppEnabled($0, for: bundleID) }
        )
    }
}
