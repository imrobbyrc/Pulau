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

            NativeBannerStatusSection(suppressor: watcher.suppressor)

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

/// Live state of native-banner suppression, including the Accessibility
/// permission cue. Suppression is fail-open: without permission the native
/// banners keep showing (duplicates, but nothing is ever lost).
private struct NativeBannerStatusSection: View {
    @ObservedObject var suppressor: BannerSuppressor

    var body: some View {
        Section("Native Banners") {
            switch suppressor.status {
            case .off:
                statusRow(
                    icon: "bell", color: .secondary,
                    title: "Native banners show normally.",
                    detail: "Pulau only hides macOS banners while capture is listening."
                )
            case .active:
                statusRow(
                    icon: "eye.slash", color: .green,
                    title: "Native banners are hidden for mirrored apps.",
                    detail: "Muted apps keep their native banners. Hidden banners are restored when capture stops or Pulau quits."
                )
            case .needsPermission:
                VStack(alignment: .leading, spacing: 8) {
                    Label("Accessibility permission needed to hide native banners.",
                          systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                    Text("Without it, an app's native banner and Pulau's banner both appear. Native banners stay untouched until access is granted.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    HStack {
                        Button("Grant Access…") { BannerSuppressor.promptForAccessibilityPermission() }
                        Button("Open Accessibility Settings") { BannerSuppressor.openAccessibilitySettings() }
                    }
                }
            case .unavailable(let reason):
                statusRow(
                    icon: "exclamationmark.triangle", color: .orange,
                    title: "Native banners show normally — \(reason).",
                    detail: "Suppression resumes automatically once Notification Center is reachable again."
                )
            }
        }
    }

    private func statusRow(icon: String, color: Color, title: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Label(title, systemImage: icon)
                .foregroundStyle(color)
            Text(detail)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}
