import AppKit
import SwiftUI

/// Notification capture settings, laid out like Atoll's panes: grouped `Form`
/// sections with plain rows and descriptive footers.
struct NotificationSettingsPane: View {
    @ObservedObject var watcher: NotificationWatcher
    @State private var appSearch = ""

    var body: some View {
        Form {
            captureSection
            nativeBannerSection
            sourceAppsSection
        }
        .formStyle(.grouped)
    }

    // MARK: - Sections

    private var captureSection: some View {
        Section {
            Toggle(isOn: enabledBinding) {
                SettingsRowLabel(
                    "Capture notifications",
                    "Watch connected apps and surface their banners on the island."
                )
            }

            Picker("Capture source", selection: captureModeBinding) {
                ForEach(NotificationCaptureMode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            .pickerStyle(.segmented)

            LabeledContent("Status") {
                Text(watcher.status)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }

            HStack {
                Button("Send Test Banner") {
                    watcher.showTestBanner()
                }
                Spacer(minLength: 0)
            }
        } header: {
            Text("Capture")
        } footer: {
            Text("SQLite reads stored notifications and requires Full Disk Access. Accessibility reads only currently visible native banners and requires Accessibility permission.")
        }
    }

    private var nativeBannerSection: some View {
        Section {
            NativeBannerStatusContent(suppressor: watcher.suppressor, captureMode: watcher.captureMode)
        } header: {
            Text("Native Banners")
        } footer: {
            Text("Suppression is fail-open: without permission, unreadable banners, or an unhealthy capture, native banners stay visible (or are restored) so notifications are never lost.")
        }
    }

    private var sourceAppsSection: some View {
        Section {
            if watcher.sourceApps.isEmpty {
                Text("No source apps yet. Apps appear here after they send a notification.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else {
                if watcher.sourceApps.count > 4 {
                    HStack(spacing: 8) {
                        TextField("Filter apps", text: $appSearch)
                            .textFieldStyle(.roundedBorder)

                        Button("Mute All") {
                            for bundleID in watcher.sourceApps {
                                watcher.setNotificationAppEnabled(false, for: bundleID)
                            }
                        }
                        .disabled(allSourceAppsMuted)

                        Button("Unmute All") {
                            for bundleID in watcher.sourceApps {
                                watcher.setNotificationAppEnabled(true, for: bundleID)
                            }
                        }
                        .disabled(allSourceAppsEnabled)
                    }
                }

                if filteredSourceApps.isEmpty {
                    Text("No apps match “\(trimmedSearch)”.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(filteredSourceApps, id: \.self) { bundleID in
                        SourceAppToggleRow(
                            name: watcher.displayName(for: bundleID),
                            bundleID: bundleID,
                            isEnabled: enabledBinding(for: bundleID)
                        )
                    }
                }
            }
        } header: {
            Text("Source Apps")
        } footer: {
            Text("Muted apps keep their native macOS banners and stop mirroring to the island. Toggles apply while capture is listening.")
        }
    }

    // MARK: - Helpers

    private var trimmedSearch: String {
        appSearch.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var filteredSourceApps: [String] {
        guard watcher.sourceApps.count > 4, !trimmedSearch.isEmpty else {
            return watcher.sourceApps
        }
        return watcher.sourceApps.filter { bundleID in
            watcher.displayName(for: bundleID).localizedCaseInsensitiveContains(trimmedSearch)
                || bundleID.localizedCaseInsensitiveContains(trimmedSearch)
        }
    }

    private var allSourceAppsMuted: Bool {
        watcher.sourceApps.allSatisfy { !watcher.isNotificationAppEnabled($0) }
    }

    private var allSourceAppsEnabled: Bool {
        watcher.sourceApps.allSatisfy { watcher.isNotificationAppEnabled($0) }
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
                    .frame(width: 28, height: 28)
                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))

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
        .accessibilityElement(children: .combine)
    }

    private var appIcon: some View {
        Group {
            if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
                Image(nsImage: AppIconCache.icon(for: url))
                    .resizable()
                    .scaledToFit()
            } else {
                Image(systemName: "iphone")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.white.opacity(0.9))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color.blue.gradient)
            }
        }
    }
}

/// Native-banner suppression status. Suppression is fail-open: without
/// permission the native banners keep showing (duplicates, but nothing is
/// ever lost).
private struct NativeBannerStatusContent: View {
    @ObservedObject var suppressor: BannerSuppressor
    let captureMode: NotificationCaptureMode
    @State private var showDiagnostics = false

    var body: some View {
        switch suppressor.status {
        case .off:
            VStack(alignment: .leading, spacing: 4) {
                Text("Native banners show normally.")
                Text("Pulau only hides macOS banners while capture is listening.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

        case .active:
            VStack(alignment: .leading, spacing: 6) {
                Text("Native banner observer is active.")
                Text("Currently hiding \(suppressor.parkedCount) native banner window(s). Muted apps keep native banners; a shared window with a muted, ambiguous, or unreadable app stays visible. Hidden banners are restored when capture stops or Pulau quits.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if !suppressor.lastScanSummary.isEmpty {
                    DisclosureGroup("Diagnostics", isExpanded: $showDiagnostics) {
                        Text(suppressor.lastScanSummary)
                            .font(.system(.caption2, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.top, 2)
                            .accessibilityLabel("Last scan details: \(suppressor.lastScanSummary)")
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
            }

        case .needsPermission:
            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Accessibility permission needed")
                    Text(captureMode == .accessibility
                        ? "Pulau cannot mirror banners in Accessibility mode until access is granted; native banners remain visible."
                        : "Without it, an app's native banner and Pulau's banner both appear. Native banners stay untouched until access is granted.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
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
            VStack(alignment: .leading, spacing: 4) {
                Text("Native banners show normally — \(reason).")
                Text("Suppression retries automatically after verification or Notification Center recovers; native banners stay visible while suppression is unavailable.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}
