import AppKit
import SwiftUI

/// Notification capture settings in the Dynamic-Notch-style card layout.
struct NotificationSettingsPane: View {
    @ObservedObject var watcher: NotificationWatcher

    var body: some View {
        SettingsPage {
            captureCard
            nativeBannerCard
            sourceAppsCard
        }
    }

    private var captureCard: some View {
        SettingsCard(title: "Capture", spacing: 14) {
            SettingsIconToggleRow(
                title: "Capture notifications",
                subtitle: "Watch connected apps and surface their banners on the island.",
                systemImage: "bell.badge.fill",
                tint: .blue,
                isOn: enabledBinding
            )

            divider

            SettingsIconDetailRow(
                title: "Capture source",
                subtitle: watcher.captureMode.detail,
                systemImage: "antenna.radiowaves.left.and.right",
                tint: .teal
            ) {
                HStack(spacing: 0) {
                    Picker("Capture source", selection: captureModeBinding) {
                        ForEach(NotificationCaptureMode.allCases) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(maxWidth: 260, alignment: .leading)

                    Spacer(minLength: 0)
                }
            }

            SettingsIconRow(
                title: "Status",
                subtitle: watcher.status,
                systemImage: "waveform.path",
                tint: .indigo
            ) {
                EmptyView()
            }
        }
    }

    private var nativeBannerCard: some View {
        SettingsCard(title: "Native Banners") {
            NativeBannerStatusContent(suppressor: watcher.suppressor, captureMode: watcher.captureMode)
        }
    }

    private var sourceAppsCard: some View {
        SettingsCard(title: "Source Apps", spacing: 0, padding: 0) {
            if watcher.sourceApps.isEmpty {
                Text("No source apps yet. Apps appear here after they send a notification.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 10)
            } else {
                VStack(spacing: 0) {
                    ForEach(watcher.sourceApps, id: \.self) { bundleID in
                        SourceAppToggleRow(
                            name: watcher.displayName(for: bundleID),
                            bundleID: bundleID,
                            isEnabled: enabledBinding(for: bundleID)
                        )

                        if bundleID != watcher.sourceApps.last {
                            divider
                        }
                    }
                }
                .disabled(!watcher.isListening)
            }
        }
    }

    private var divider: some View {
        Divider()
            .opacity(0.6)
    }

    private var enabledBinding: Binding<Bool> {
        Binding(
            get: { watcher.isListening },
            set: { $0 ? watcher.start() : watcher.stop() }
        )
    }

    private var captureModeBinding: Binding<NotificationCaptureMode> {
        Binding(
            get: { watcher.captureMode },
            set: { watcher.setCaptureMode($0) }
        )
    }

    private func enabledBinding(for bundleID: String) -> Binding<Bool> {
        Binding(
            get: { watcher.isNotificationAppEnabled(bundleID) },
            set: { watcher.setNotificationAppEnabled($0, for: bundleID) }
        )
    }
}

private struct SourceAppToggleRow: View {
    let name: String
    let bundleID: String
    @Binding var isEnabled: Bool

    var body: some View {
        Toggle(isOn: $isEnabled) {
            HStack(alignment: .center, spacing: 12) {
                appIcon
                    .frame(width: 30, height: 30)
                    .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.08), lineWidth: 0.5)
                    }

                VStack(alignment: .leading, spacing: 2) {
                    Text(name)
                    if bundleID != name {
                        Text(bundleID)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                }
                Spacer(minLength: 0)
            }
        }
        .toggleStyle(.switch)
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .accessibilityElement(children: .combine)
    }

    private var appIcon: some View {
        Group {
            if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                    .resizable()
                    .scaledToFit()
            } else {
                Image(systemName: "iphone")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(.white.opacity(0.85))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color.blue.gradient)
            }
        }
    }
}

/// Native-banner suppression status, rendered in the shared settings-card
/// rhythm. Suppression is fail-open: without permission the native banners
/// keep showing (duplicates, but nothing is ever lost).
private struct NativeBannerStatusContent: View {
    @ObservedObject var suppressor: BannerSuppressor
    let captureMode: NotificationCaptureMode

    var body: some View {
        switch suppressor.status {
        case .off:
            statusRow(
                icon: "bell",
                tint: .gray,
                title: "Native banners show normally.",
                detail: "Pulau only hides macOS banners while capture is listening."
            )

        case .active:
            statusRow(
                icon: "eye.slash",
                tint: .green,
                title: "Native banner observer is active.",
                detail: "Currently hiding \(suppressor.parkedCount) native banner window(s). Muted apps keep native banners; a shared window with a muted, ambiguous, or unreadable app stays visible. Hidden banners are restored when capture stops or Pulau quits.",
                diagnostic: suppressor.lastScanSummary
            )

        case .needsPermission:
            VStack(alignment: .leading, spacing: 12) {
                SettingsIconRow(
                    title: "Accessibility permission needed",
                    subtitle: captureMode == .accessibility
                        ? "Pulau cannot mirror banners in Accessibility mode until access is granted; native banners remain visible."
                        : "Without it, an app's native banner and Pulau's banner both appear. Native banners stay untouched until access is granted.",
                    systemImage: "exclamationmark.triangle.fill",
                    tint: .orange
                ) {
                    EmptyView()
                }

                HStack {
                    Button("Grant Access…") {
                        BannerSuppressor.promptForAccessibilityPermission()
                    }
                    Button("Open Settings") {
                        BannerSuppressor.openAccessibilitySettings()
                    }
                }
            }

        case .unavailable(let reason):
            statusRow(
                icon: "exclamationmark.triangle",
                tint: .orange,
                title: "Native banners show normally — \(reason).",
                detail: "Suppression retries automatically after verification or Notification Center recovers; native banners stay visible while suppression is unavailable."
            )
        }
    }

    private func statusRow(
        icon: String,
        tint: Color,
        title: String,
        detail: String,
        diagnostic: String? = nil
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 12) {
                SettingsSectionIconBadge(
                    systemImage: icon,
                    tint: tint,
                    size: 30,
                    iconSize: 14,
                    cornerRadius: 9
                )
                Text(title)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }

            Text(detail)
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.leading, 42)
                .fixedSize(horizontal: false, vertical: true)

            if let diagnostic, !diagnostic.isEmpty {
                Text(diagnostic)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .textSelection(.enabled)
                    .padding(.leading, 42)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel("Last scan details: \(diagnostic)")
            }
        }
    }
}
