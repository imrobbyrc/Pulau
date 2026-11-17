import SwiftUI

/// Agent settings: keep-awake behavior driven by Rex agent activity.
struct AgentsSettingsPane: View {
    let watcher: NotificationWatcher

    var body: some View {
        Form {
            AgentAwakeSection(sleepGuard: watcher.sleepGuard)
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .contentMargins(.top, 8, for: .scrollContent)
    }
}

private struct AgentAwakeSection: View {
    @ObservedObject var sleepGuard: SleepGuard

    var body: some View {
        Section {
            Toggle(isOn: $sleepGuard.isEnabled) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Keep Mac awake while agents work")
                    Text("Holds a power assertion while a Rex agent reports activity, and releases it after the idle delay.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .toggleStyle(.switch)

            Stepper(value: $sleepGuard.idleMinutes, in: 1...5) {
                LabeledContent("Sleep after idle") {
                    Text("\(sleepGuard.idleMinutes) min")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
            }
            .disabled(!sleepGuard.isEnabled)

            LabeledContent("Assertion") {
                Text(sleepGuard.preventingSleep ? "Active — holding Mac awake" : "Idle")
                    .foregroundStyle(sleepGuard.preventingSleep ? .primary : .secondary)
                    .monospacedDigit()
            }
        } header: {
            Text("Keep Awake")
        } footer: {
            Text("Applies to agents reported by Rex, including subagents.")
        }
    }
}
