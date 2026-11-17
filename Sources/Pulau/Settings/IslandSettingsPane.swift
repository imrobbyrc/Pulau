import SwiftUI

/// Island appearance: look preset and hover-expand preference.
struct IslandSettingsPane: View {
    @ObservedObject var watcher: NotificationWatcher

    var body: some View {
        Form {
            Section {
                Picker("Island look", selection: $watcher.look) {
                    ForEach(IslandLook.allCases, id: \.self) { look in
                        Text(look.label).tag(look)
                    }
                }
                .pickerStyle(.segmented)

                Text(lookDescription)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } header: {
                Text("Look")
            } footer: {
                Text("Liquid Glass uses the native macOS 26 glass effect; Experimental replicates the iOS 27 private-glass style and may change between macOS updates.")
            }

            Section {
                Picker("Expand on hover", selection: $watcher.expandPreference) {
                    ForEach(ExpandPreference.allCases, id: \.self) { pref in
                        Text(pref.label).tag(pref)
                    }
                }
                .pickerStyle(.segmented)

                Text(expandDescription)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } header: {
                Text("Expansion")
            } footer: {
                Text("Applies when the pointer hovers the island; notifications always expand fully.")
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .contentMargins(.top, 8, for: .scrollContent)
    }

    private var lookDescription: String {
        switch watcher.look {
        case .glassy: "Native Liquid Glass with a dark tint."
        case .solid: "Opaque black island; lowest GPU cost."
        case .systemExperimental: "Private-glass variant (macOS 27+); falls back to solid on macOS 26."
        }
    }

    private var expandDescription: String {
        switch watcher.expandPreference {
        case .default: "Hover opens the full island with tabs."
        case .minimal: "Hover keeps the island compact."
        }
    }
}

private extension IslandLook {
    var label: String {
        switch self {
        case .glassy: "Liquid Glass"
        case .solid: "Solid"
        case .systemExperimental: "Experimental"
        }
    }
}

private extension ExpandPreference {
    var label: String {
        switch self {
        case .default: "Full"
        case .minimal: "Minimal"
        }
    }
}
