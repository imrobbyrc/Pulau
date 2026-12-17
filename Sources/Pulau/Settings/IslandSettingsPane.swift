import SwiftUI

/// Island appearance and hover behavior, presented in the app's Dynamic-Notch
/// style card layout.
struct IslandSettingsPane: View {
    @ObservedObject var watcher: NotificationWatcher

    var body: some View {
        SettingsPage {
            SettingsCard(title: "Look") {
                Picker("Island look", selection: $watcher.look) {
                    ForEach(IslandLook.allCases, id: \.self) { look in
                        Text(look.label).tag(look)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()

                Text(lookDescription)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            SettingsCard(title: "Expansion") {
                Picker("Expand on hover", selection: $watcher.expandPreference) {
                    ForEach(ExpandPreference.allCases, id: \.self) { preference in
                        Text(preference.label).tag(preference)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()

                Text(expandDescription)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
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
        case .default: "Hover opens the full usage panel."
        case .minimal: "Hover shows the compact Codex/GLM strip."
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
