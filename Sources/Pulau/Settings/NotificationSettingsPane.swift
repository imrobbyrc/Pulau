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

                Picker("Capture source", selection: captureModeBinding) {
                    ForEach(NotificationCaptureMode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                Text(watcher.captureMode.detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)

                LabeledContent("Status") {
                    Text(watcher.status)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }

            NativeBannerStatusSection(suppressor: watcher.suppressor, captureMode: watcher.captureMode)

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

    private var captureModeBinding: Binding<NotificationCaptureMode> {
        Binding(
            get: { watcher.captureMode },
            set: { watcher.setCaptureMode($0) }
        )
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
    let captureMode: NotificationCaptureMode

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
                    title: "Native banner observer is active.",
                    detail: "Currently hiding \(suppressor.parkedCount) native banner window(s). \(suppressor.lastScanSummary). Muted apps keep native banners; if a shared window contains a muted, ambiguous, or unreadable app, Pulau leaves the whole window visible. Hidden banners are restored when capture stops or Pulau quits."
                )
            case .needsPermission:
                VStack(alignment: .leading, spacing: 8) {
                    Label(
                        captureMode == .accessibility
                            ? "Accessibility permission needed to read notification banners."
                            : "Accessibility permission needed to hide native banners.",
                        systemImage: "exclamationmark.triangle"
                    )
                    .foregroundStyle(.orange)
                    Text(captureMode == .accessibility
                        ? "Pulau cannot mirror banners in Accessibility mode until access is granted; native banners remain visible."
                        : "Without it, an app's native banner and Pulau's banner both appear. Native banners stay untouched until access is granted.")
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
                    detail: "Suppression retries automatically after verification or Notification Center recovers; native banners stay visible while suppression is unavailable."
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
