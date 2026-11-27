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

            Section {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Expanded height")
                        Spacer()
                        Text("\(Int(watcher.expandedHeight)) pt").monospacedDigit().foregroundStyle(.secondary)
                    }
                    Slider(value: $watcher.expandedHeight, in: 120...220, step: 2)
                        .accessibilityLabel("Expanded island height")
                }
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Bottom corner radius")
                        Spacer()
                        Text("\(Int(watcher.bottomCornerRadius)) pt").monospacedDigit().foregroundStyle(.secondary)
                    }
                    Slider(value: $watcher.bottomCornerRadius, in: 0...60, step: 1)
                        .accessibilityLabel("Expanded bottom corner radius")
                }
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Compact height")
                        Spacer()
                        Text("\(Int(watcher.collapsedHeight)) pt").monospacedDigit().foregroundStyle(.secondary)
                    }
                    Slider(value: $watcher.collapsedHeight, in: 24...48, step: 1)
                        .accessibilityLabel("Non-expanded island height")
                }
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Compact bottom radius")
                        Spacer()
                        Text("\(Int(watcher.collapsedBottomCornerRadius)) pt").monospacedDigit().foregroundStyle(.secondary)
                    }
                    Slider(value: $watcher.collapsedBottomCornerRadius, in: 0...30, step: 1)
                        .accessibilityLabel("Non-expanded bottom corner radius")
                }
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Expanded horizontal padding")
                        Spacer()
                        Text("\(Int(watcher.expandedHorizontalPadding)) pt").monospacedDigit().foregroundStyle(.secondary)
                    }
                    Slider(value: $watcher.expandedHorizontalPadding, in: 0...48, step: 1)
                        .accessibilityLabel("Expanded content horizontal padding")
                }
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Expanded vertical padding")
                        Spacer()
                        Text("\(Int(watcher.expandedVerticalPadding)) pt").monospacedDigit().foregroundStyle(.secondary)
                    }
                    Slider(value: $watcher.expandedVerticalPadding, in: 0...32, step: 1)
                        .accessibilityLabel("Expanded content vertical padding")
                }
                HStack {
                    Spacer()
                    Button("Reset to Defaults") { watcher.resetIslandGeometry() }
                }
            } header: {
                Text("Prototype geometry")
            } footer: {
                Text("Geometry and expanded-content padding update live and persist after relaunch.")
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
        case .default: "Hover opens the full usage panel."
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
