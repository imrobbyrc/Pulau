import SwiftUI

/// About details, laid out like Atoll's panes: grouped `Form` sections.
struct AboutSettingsPane: View {
    var body: some View {
        Form {
            Section {
                LabeledContent("Name") {
                    Text("Pulau")
                        .foregroundStyle(.secondary)
                }
                LabeledContent("Version") {
                    Text(AppVersion.displayString.replacingOccurrences(of: "Version ", with: ""))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                LabeledContent("Requires") {
                    Text("macOS 26+")
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text("About")
            } footer: {
                Text("A quiet macOS notification and agent-request island. Designed for MacBook models with a physical notch; notchless displays show a floating capsule.")
            }
        }
        .formStyle(.grouped)
    }
}
