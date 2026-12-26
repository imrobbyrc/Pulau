import SwiftUI

/// Keep Awake settings: manual timers, automatic sleep prevention for Pi and
/// Rex coding agents, and display/battery power safeguards.
struct KeepAwakeSettingsPane: View {
    @ObservedObject var keepAwake: KeepAwakeStore

    var body: some View {
        Form {
            keepAwakeSection
            agentAutomationSection
            powerAndDisplaySection
        }
        .formStyle(.grouped)
    }

    // MARK: - Sections

    private var keepAwakeSection: some View {
        Section {
            Toggle(isOn: $keepAwake.isEnabled) {
                SettingsRowLabel(
                    "Keep Awake",
                    "Prevent your Mac from sleeping manually or automatically while coding agents are running."
                )
            }

            TimelineView(.periodic(from: .now, by: keepAwake.hasCountdown ? 1 : 15)) { context in
                HStack(alignment: .center, spacing: 10) {
                    Circle()
                        .fill(statusDotColor)
                        .frame(width: 8, height: 8)
                        .accessibilityHidden(true)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(keepAwake.statusTitle)
                            .font(.body.weight(.medium))
                        Text(keepAwake.statusDetail(at: context.date))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                    Spacer(minLength: 8)
                }
                .accessibilityElement(children: .combine)
            }

            LabeledContent("Manual timer") {
                HStack(spacing: 4) {
                    manualPresetButton(
                        title: "Off",
                        isSelected: !keepAwake.isManualActive,
                        helpText: "Turn off manual keep awake"
                    ) {
                        keepAwake.deactivateManual()
                    }

                    ForEach(KeepAwakeManualDuration.allCases) { duration in
                        manualPresetButton(
                            title: duration.shortLabel,
                            isSelected: keepAwake.isManualActive && keepAwake.manualDuration == duration,
                            helpText: duration.displayName
                        ) {
                            keepAwake.activateManual(duration)
                        }
                    }
                }
            }
            .disabled(!keepAwake.isEnabled)
        } header: {
            Text("Keep Awake")
        }
    }

    private var agentAutomationSection: some View {
        Section {
            Toggle(isOn: $keepAwake.autoAgentEnabled) {
                SettingsRowLabel(
                    "Auto keep awake while agents work",
                    "Keep your Mac awake whenever a Pulau Pi session or Rex terminal agent is working."
                )
            }

            Toggle(isOn: $keepAwake.rexIntegrationEnabled) {
                SettingsRowLabel(
                    "Monitor Rex terminal agents",
                    "Reads OSC 7501 program_status from running Rex sessions (omp, pi, claude, codex) without auto-starting Rex."
                )
            }
            .disabled(!keepAwake.autoAgentEnabled)

            LabeledContent("Rex server") {
                HStack(spacing: 10) {
                    SettingsStatusIndicator(
                        text: keepAwake.rexReachable ? "Connected" : "Not running",
                        color: keepAwake.rexReachable ? .green : .secondary
                    )
                    Button("Check Now") {
                        keepAwake.refreshNow()
                    }
                    .controlSize(.small)
                }
            }

            Picker("Allow sleep after idle", selection: $keepAwake.idleTimeout) {
                ForEach(KeepAwakeIdleTimeout.allCases) { timeout in
                    Text(timeout.displayName).tag(timeout)
                }
            }
            .disabled(!keepAwake.autoAgentEnabled)

            Toggle(isOn: $keepAwake.countBlockedAsActive) {
                SettingsRowLabel(
                    "Keep awake while waiting for approval",
                    "Off by default so unattended prompts still allow your Mac to sleep after the idle timeout."
                )
            }
            .disabled(!keepAwake.autoAgentEnabled)
        } header: {
            Text("Agent Automation (Pi & Rex)")
        } footer: {
            Text("Once all agents finish or go idle, Pulau counts down the idle timeout and releases the IOKit power assertion so macOS can sleep normally.")
        }
        .disabled(!keepAwake.isEnabled)
    }

    private var powerAndDisplaySection: some View {
        Section {
            Toggle(isOn: $keepAwake.allowDisplaySleep) {
                SettingsRowLabel(
                    "Allow display to sleep",
                    "Lets the screen dim or turn off while keeping system tasks and agents running."
                )
            }

            Toggle(isOn: $keepAwake.pauseOnLowBattery) {
                SettingsRowLabel(
                    "Pause on low battery (\(KeepAwakeStore.lowBatteryThreshold)%)",
                    "Automatically allow sleep when running on battery at or below \(KeepAwakeStore.lowBatteryThreshold)%."
                )
            }
        } header: {
            Text("Power & Display")
        }
        .disabled(!keepAwake.isEnabled)
    }

    // MARK: - Helpers

    private var statusDotColor: Color {
        guard keepAwake.isEnabled, keepAwake.isAwake else { return .secondary }
        switch keepAwake.reason {
        case .activeAgents:
            return .green
        case .manual, .agentIdleGrace:
            return .orange
        case .off, .pausedLowBattery:
            return .secondary
        }
    }

    @ViewBuilder
    private func manualPresetButton(
        title: String,
        isSelected: Bool,
        helpText: String,
        action: @escaping () -> Void
    ) -> some View {
        if isSelected {
            Button(title, action: action)
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .help(helpText)
        } else {
            Button(title, action: action)
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help(helpText)
        }
    }
}
