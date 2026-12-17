import SwiftUI

/// About details in the Dynamic-Notch-style card layout.
struct AboutSettingsPane: View {
    var body: some View {
        SettingsPage {
            SettingsCard(title: "About") {
                SettingsIconRow(
                    title: "Name",
                    subtitle: "A quiet macOS notification and agent-request island.",
                    systemImage: "notch.right",
                    tint: .gray
                ) {
                    Text("Pulau")
                        .foregroundStyle(.secondary)
                }

                divider

                SettingsIconRow(
                    title: "Version",
                    subtitle: "Current installed build.",
                    systemImage: "number",
                    tint: .blue
                ) {
                    Text(AppVersion.displayString.replacingOccurrences(of: "Version ", with: ""))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }

                divider

                SettingsIconRow(
                    title: "Requires",
                    subtitle: "Designed for MacBook Pro models with a physical notch.",
                    systemImage: "laptopcomputer.and.ipad",
                    tint: .teal
                ) {
                    Text("macOS 26+")
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private var divider: some View {
        Divider()
            .opacity(0.6)
    }
}
