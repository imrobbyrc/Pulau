import AppKit
import ApplicationServices
import SwiftUI

/// Permissions and bridge status in the Dynamic-Notch-style card layout.
struct PermissionsSettingsPane: View {
    @ObservedObject var watcher: NotificationWatcher
    @ObservedObject var sessionCenter: PiSessionCenterStore
    @State private var accessibilityGranted = AXIsProcessTrusted()
    @State private var fullDiskGranted = Self.checkFullDiskAccess()
    @State private var refreshDate = Date.now

    var body: some View {
        SettingsPage {
            accessibilityCard
            fullDiskCard
            bridgeCard
        }
        .onAppear(perform: refresh)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refresh()
        }
    }

    private var accessibilityCard: some View {
        SettingsCard(title: "Accessibility") {
            SettingsIconRow(
                title: accessibilityGranted ? "Access granted" : "Access required",
                subtitle: accessibilityDetail,
                systemImage: accessibilityGranted ? "checkmark.seal.fill" : "exclamationmark.triangle.fill",
                tint: accessibilityGranted ? .green : .orange
            ) {
                EmptyView()
            }

            if !accessibilityGranted {
                HStack {
                    Button("Grant Access…") {
                        BannerSuppressor.promptForAccessibilityPermission()
                        refresh()
                    }
                    Button("Open Settings") {
                        BannerSuppressor.openAccessibilitySettings()
                    }
                }
                .buttonStyle(.bordered)
            }
        }
    }

    private var fullDiskCard: some View {
        SettingsCard(title: "Full Disk Access") {
            SettingsIconRow(
                title: fullDiskGranted ? "Access granted" : "Access not detected",
                subtitle: fullDiskDetail,
                systemImage: fullDiskGranted ? "checkmark.seal.fill" : "externaldrive.badge.exclamationmark",
                tint: fullDiskGranted ? .green : .orange
            ) {
                EmptyView()
            }

            HStack {
                Button("Refresh") { refresh() }
                Button("Open Settings") { openFullDiskSettings() }
            }
            .buttonStyle(.bordered)
        }
    }

    private var bridgeCard: some View {
        SettingsCard(title: "Pi Bridge", spacing: 14) {
            SettingsIconRow(
                title: bridgeTitle,
                subtitle: bridgeDetail,
                systemImage: "terminal",
                tint: bridgeColor
            ) {
                EmptyView()
            }

            if let command = sessionCenter.launchCommand {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Opt in from a Pi terminal:")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    HStack {
                        Text(command)
                            .font(.system(.caption, design: .monospaced))
                            .lineLimit(2)
                            .textSelection(.enabled)
                        Button("Copy") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(command, forType: .string)
                        }
                        .buttonStyle(.bordered)
                    }
                }
            }
        }
    }

    private func refresh() {
        refreshDate = .now
        accessibilityGranted = AXIsProcessTrusted()
        fullDiskGranted = Self.checkFullDiskAccess()
    }

    private var accessibilityDetail: String {
        accessibilityGranted
            ? "Pulau can read visible banners and hide their native counterparts."
            : "Required for Accessibility capture and native-banner suppression."
    }

    private var fullDiskDetail: String {
        fullDiskGranted
            ? "Pulau can read Notification Center's SQLite database."
            : "Required only for SQLite capture. Accessibility capture does not need it."
    }

    private var bridgeTitle: String {
        switch sessionCenter.bridgeState {
        case .starting: "Starting bridge"
        case .listening: "Waiting for Pi"
        case .connected: "Pi bridge connected"
        case .failed: "Bridge unavailable"
        case .stopped: "Bridge stopped"
        }
    }

    private var bridgeDetail: String {
        switch sessionCenter.bridgeState {
        case .starting: "Preparing the local socket…"
        case .listening: "Run the bundled extension command in a Pi terminal to opt in."
        case .connected: "Requests, approvals, and session status can surface on the island."
        case .failed(let message): message
        case .stopped: "The local bridge is stopped for this launch."
        }
    }

    private var bridgeColor: Color {
        switch sessionCenter.bridgeState {
        case .connected: .green
        case .failed: .red
        case .starting, .listening: .orange
        case .stopped: .gray
        }
    }

    private func openFullDiskSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") {
            NSWorkspace.shared.open(url)
        }
    }

    /// Apple does not expose FDA status directly. Reading a protected
    /// Notification Center database is the same practical check Pulau needs.
    private static func checkFullDiskAccess() -> Bool {
        let path = NSString(string: "~/Library/Group Containers/group.com.apple.usernoted/db2/db").expandingTildeInPath
        return FileManager.default.isReadableFile(atPath: path)
    }
}
