import SwiftUI

/// File Shelf drop tray toggle, parked file count, and quick clear action.
struct ShelfSettingsPane: View {
    @ObservedObject var shelf: FileShelfStore

    var body: some View {
        Form {
            shelfSection
        }
        .formStyle(.grouped)
    }

    private var shelfSection: some View {
        Section {
            Toggle(isOn: $shelf.isEnabled) {
                SettingsRowLabel(
                    "File shelf",
                    "Park up to \(FileShelfStore.maxItems) files temporarily in the island and drag them into any app."
                )
            }

            LabeledContent("Parked files") {
                Text("\(shelf.items.count) of \(FileShelfStore.maxItems)")
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            .opacity(shelf.isEnabled ? 1 : 0.5)

            HStack {
                Button("Clear Shelf", role: .destructive) {
                    shelf.clearAll()
                }
                .disabled(shelf.items.isEmpty)
            }
        } header: {
            Text("File Shelf")
        } footer: {
            Text("Drag files onto the island to park them on the Shelf, then swipe to the Shelf page to drag them back out into another app or window.")
        }
    }
}
