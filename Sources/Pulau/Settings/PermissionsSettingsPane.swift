import AppKit
import ApplicationServices
import SwiftUI

/// Permissions and bridge status, laid out like Atoll's panes: grouped `Form`
/// sections with plain rows and descriptive footers.
struct PermissionsSettingsPane: View {
    @ObservedObject var watcher: NotificationWatcher
    @ObservedObject var sessionCenter: PiSessionCenterStore
    @State private var accessibilityGranted = AXIsProcessTrusted()
    @State private var fullDiskGranted = Self.checkFullDiskAccess()

    var body: some View {
        Form {
            accessibilitySection
            fullDiskSection
            bridgeSection
        }
        .formStyle(.grouped)
        .onAppear(perform: refresh)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refresh()
        }
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1.5))
                guard !Task.isCancelled else { break }
                refresh()
            }
        }
    }

    private var accessibilitySection: some View {
        Section {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(accessibilityGranted ? "Access granted" : "Access required")
                    Text(accessibilityDetail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 12)
                SettingsStatusPill(
                    text: accessibilityGranted ? "Granted" : "Required",
                    color: accessibilityGranted ? .green : .orange
                )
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
            }
        } header: {
            Text("Accessibility")
        } footer: {
            Text("Needed for Accessibility capture and native-banner suppression.")
        }
    }

    private var fullDiskSection: some View {
        Section {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(fullDiskGranted ? "Access granted" : "Access not detected")
                    Text(fullDiskDetail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 12)
                SettingsStatusPill(
                    text: fullDiskGranted ? "Granted" : "Not Detected",
                    color: fullDiskGranted ? .green : .orange
                )
            }

            HStack {
                Button("Refresh") { refresh() }
                Button("Open Settings") { openFullDiskSettings() }
            }
        } header: {
            Text("Full Disk Access")
        } footer: {
            Text("Only the SQLite capture source reads the Notification Center database. Accessibility capture does not need this.")
        }
    }

    private var bridgeSection: some View {
        Section {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(bridgeTitle)
                    Text(bridgeDetail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 12)
                SettingsStatusPill(text: bridgePillText, color: bridgePillColor)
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
                        CopyFeedbackButton(text: command)
                    }
                }
            }
        } header: {
            Text("Pi Bridge")
        } footer: {
            Text("Pi sessions that opt in can surface agent questions, approvals, and stop controls on the island.")
        }
    }

    private func refresh() {
        let accessibility = AXIsProcessTrusted()
        if accessibility != accessibilityGranted {
            accessibilityGranted = accessibility
        }
        let fullDisk = Self.checkFullDiskAccess()
        if fullDisk != fullDiskGranted {
            fullDiskGranted = fullDisk
        }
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

    private var bridgePillText: String {
        switch sessionCenter.bridgeState {
        case .starting, .listening: "Listening"
        case .connected: "Connected"
        case .failed: "Unavailable"
        case .stopped: "Stopped"
        }
    }

    private var bridgePillColor: Color {
        switch sessionCenter.bridgeState {
        case .starting, .listening: .orange
        case .connected: .green
        case .failed: .red
        case .stopped: .secondary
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
