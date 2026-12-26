import SwiftUI

/// Compact Keep Awake control strip shown on the expanded Battery page above
/// the device battery list. Displays live manual or automatic agent sleep
/// prevention status and provides one-click timer presets.
struct KeepAwakeStripView: View {
    @ObservedObject var store: KeepAwakeStore

    private let quickPresets: [KeepAwakeManualDuration] = [
        .thirtyMinutes,
        .oneHour,
        .indefinite,
    ]

    private var amber: Color { Color(red: 0.98, green: 0.75, blue: 0.28) }
    private var emerald: Color { Color(red: 0.20, green: 0.83, blue: 0.60) }
    private var cyan: Color { Color(red: 0.45, green: 0.88, blue: 0.96) }

    var body: some View {
        TimelineView(.periodic(from: .now, by: store.hasCountdown ? 1 : 30)) { context in
            let detail = store.statusDetail(at: context.date)
            HStack(spacing: 8) {
                Image(systemName: store.isAwake ? "cup.and.saucer.fill" : "cup.and.saucer")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(iconColor)
                    .frame(width: 20)
                    .animation(Motion.content, value: store.reason)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 1.5) {
                    HStack(spacing: 5) {
                        Text(store.statusTitle)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(store.isAwake ? .white : .white.opacity(0.75))
                            .lineLimit(1)
                            .truncationMode(.tail)

                        if isAutoHeld {
                            Text("AUTO")
                                .font(.mono(7.5, weight: .semibold))
                                .foregroundStyle(autoBadgeColor)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1.5)
                                .background(autoBadgeColor.opacity(0.16), in: Capsule())
                                .overlay(
                                    Capsule()
                                        .strokeBorder(autoBadgeColor.opacity(0.30), lineWidth: 0.5)
                                )
                                .fixedSize()
                                .transition(.opacity)
                        }
                    }

                    Text(detail)
                        .font(.mono(9.5))
                        .foregroundStyle(.white.opacity(0.55))
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .monospacedDigit()
                        .contentTransition(.numericText())
                        .animation(Motion.value, value: detail)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                trailingControls
                    .layoutPriority(1)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(.white.opacity(0.06))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(.white.opacity(store.isAwake ? 0.18 : 0.10), lineWidth: 0.75)
            )
            .animation(Motion.content, value: store.isAwake)
            .animation(Motion.content, value: store.isManualActive)
            .contextMenu {
                ForEach(KeepAwakeManualDuration.allCases) { duration in
                    Button(duration.displayName) {
                        IslandHaptics.trigger(.alignment)
                        store.activateManual(duration)
                    }
                }
                if store.isManualActive {
                    Divider()
                    Button("Turn Off Manual") {
                        IslandHaptics.trigger(.alignment)
                        store.deactivateManual()
                    }
                }
                Divider()
                Button("Refresh Rex & Pi Status") {
                    store.refreshNow()
                }
            }
        }
    }

    // MARK: - Subviews

    @ViewBuilder
    private var trailingControls: some View {
        if store.isManualActive {
            KeepAwakeStopPillButton(tint: amber) {
                IslandHaptics.trigger(.alignment)
                store.deactivateManual()
            }
        } else {
            HStack(spacing: 4) {
                ForEach(quickPresets) { preset in
                    KeepAwakePresetPillButton(
                        label: preset.shortLabel,
                        helpText: "Keep awake for \(preset.displayName)",
                        accessibilityLabel: "Keep awake \(preset.displayName)"
                    ) {
                        IslandHaptics.trigger(.alignment)
                        store.activateManual(preset)
                    }
                }
            }
        }
    }

    // MARK: - Visual State

    private var isAutoHeld: Bool {
        switch store.reason {
        case .activeAgents, .agentIdleGrace:
            true
        case .off, .manual, .pausedLowBattery:
            false
        }
    }

    private var iconColor: Color {
        guard store.isAwake else { return .white.opacity(0.45) }
        switch store.reason {
        case .manual:
            return amber
        case .activeAgents:
            return emerald
        case .agentIdleGrace:
            return cyan
        case .off, .pausedLowBattery:
            return .white.opacity(0.45)
        }
    }

    private var autoBadgeColor: Color {
        switch store.reason {
        case .activeAgents:
            emerald
        case .agentIdleGrace:
            cyan
        case .off, .manual, .pausedLowBattery:
            emerald
        }
    }
}

// MARK: - Pill Controls

private struct KeepAwakePresetPillButton: View {
    let label: String
    let helpText: String
    let accessibilityLabel: String
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Text(label)
                .font(.mono(9.5, weight: .medium))
                .foregroundStyle(.white.opacity(isHovered ? 0.96 : 0.78))
                .padding(.horizontal, 6.5)
                .padding(.vertical, 4)
                .background(
                    Capsule()
                        .fill(.white.opacity(isHovered ? 0.16 : 0.08))
                )
                .overlay(
                    Capsule()
                        .strokeBorder(.white.opacity(isHovered ? 0.24 : 0.12), lineWidth: 0.75)
                )
                .contentShape(Capsule())
        }
        .buttonStyle(IslandMicroPressButtonStyle(pressedScale: 0.92))
        .onHover { isHovered = $0 }
        .animation(Motion.micro, value: isHovered)
        .help(helpText)
        .accessibilityLabel(accessibilityLabel)
    }
}

private struct KeepAwakeStopPillButton: View {
    let tint: Color
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Text("Stop")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.white.opacity(0.95))
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(
                    Capsule()
                        .fill(tint.opacity(isHovered ? 0.28 : 0.18))
                )
                .overlay(
                    Capsule()
                        .strokeBorder(tint.opacity(isHovered ? 0.48 : 0.34), lineWidth: 0.75)
                )
                .contentShape(Capsule())
        }
        .buttonStyle(IslandMicroPressButtonStyle(pressedScale: 0.92))
        .onHover { isHovered = $0 }
        .animation(Motion.micro, value: isHovered)
        .help("Stop manual keep awake")
        .accessibilityLabel("Stop manual keep awake")
    }
}
