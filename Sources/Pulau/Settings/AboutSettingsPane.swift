import SwiftUI

struct AboutSettingsPane: View {
    var body: some View {
        Form {
            Section("About") {
                LabeledContent("Name") { Text("Pulau") }
                LabeledContent("Version") {
                    Text(AppVersion.displayString.replacingOccurrences(of: "Version ", with: ""))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                LabeledContent("Requires") {
                    Text("macOS 26 or later")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .contentMargins(.top, 8, for: .scrollContent)
    }
}
