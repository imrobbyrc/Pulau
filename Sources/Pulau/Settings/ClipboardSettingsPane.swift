import SwiftUI

/// Clipboard history toggle, saved clip status, and privacy disclosures.
struct ClipboardSettingsPane: View {
    @ObservedObject var clipboard: ClipboardHistoryStore

    var body: some View {
        Form {
            historySection
            privacySection
        }
        .formStyle(.grouped)
    }

    // MARK: - Sections

    private var historySection: some View {
        Section {
            Toggle(isOn: $clipboard.isEnabled) {
                SettingsRowLabel(
                    "Clipboard history",
                    "Save up to \(ClipboardHistoryStore.maxItems) recent text clips with the icon of the app they were copied from."
                )
            }

            LabeledContent("Saved clips") {
                Text("\(clipboard.items.count) of \(ClipboardHistoryStore.maxItems)")
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            .opacity(clipboard.isEnabled ? 1 : 0.5)

            if clipboard.isEnabled {
                HStack {
                    Button("Clear History", role: .destructive) {
                        clipboard.clearAll()
                    }
                    .disabled(clipboard.items.isEmpty)
                }
            }
        } header: {
            Text("Clipboard History")
        } footer: {
            Text("Swipe to the Clipboard page on the expanded island to view and re-copy recent items.")
        }
    }

    private var privacySection: some View {
        Section {
            SettingsRowLabel(
                "Concealed entries skipped",
                "Password-manager and concealed entries (including copies from Pulau's Bitwarden vault) are automatically skipped."
            )

            SettingsRowLabel(
                "In-memory only",
                "Clips are kept only in memory and cleared immediately when you turn Clipboard history off or quit Pulau."
            )
        } header: {
            Text("Privacy")
        } footer: {
            Text("Clipboard clips are never written to disk or synced.")
        }
    }
}
