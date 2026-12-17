// Battery alert model adapted from DynamicNotch's power notifications
// (https://github.com/jackson-storm/DynamicNotch), GPL-3.0.
// See THIRD_PARTY_NOTICES.md.
import Foundation

struct BatterySnapshot: Equatable, Sendable {
    let percentage: Int
    let isCharging: Bool
    let isPluggedIn: Bool
    let isPresent: Bool
}

struct BatteryAlert: Equatable, Identifiable, IslandActivity {
    enum Kind: String, Equatable, Sendable {
        case charging
        case low
        case full
    }

    let kind: Kind
    let percentage: Int

    var id: String { "battery.\(kind.rawValue)" }

    var contentKind: IslandContentKind {
        switch kind {
        case .charging: .batteryCharging
        case .low: .batteryLow
        case .full: .batteryFull
        }
    }

    var descriptor: IslandContentDescriptor {
        IslandContentRegistry.descriptor(for: contentKind)
    }

    /// Charging stays as a small green bolt with the current level in the
    /// compact island instead of expanding into the full battery card.
    var isMinimalOnly: Bool { kind == .charging }

    var minimalSymbolName: String { "bolt.fill" }

    var title: String {
        switch kind {
        case .charging: "Charging"
        case .low: "Low Battery"
        case .full: "Fully Charged"
        }
    }

    var subtitle: String {
        switch kind {
        case .charging: "\(percentage)% — power connected"
        case .low: "\(percentage)% — connect a charger"
        case .full: "\(percentage)% — ready to unplug"
        }
    }

    var symbolName: String {
        switch kind {
        case .charging: "battery.75percent.bolt"
        case .low: "battery.25percent"
        case .full: "battery.100percent"
        }
    }

    var accessibilityLabel: String {
        "\(title), \(percentage) percent"
    }
}

/// Pure transition detector for battery alerts. The first snapshot only
/// establishes a baseline so launching Pulau or plugging in a charger does not
/// replay an old state. Low and full alerts latch with hysteresis.
struct BatteryAlertTracker {
    private(set) var previous: BatterySnapshot?
    private var lowNotified = false
    private var fullNotified = false

    init(initial: BatterySnapshot? = nil) {
        if let initial {
            applyBaseline(initial)
        }
    }

    private mutating func applyBaseline(_ snapshot: BatterySnapshot) {
        previous = snapshot
        lowNotified = snapshot.isPluggedIn ? false : snapshot.percentage <= 20
        fullNotified = snapshot.isPluggedIn && snapshot.percentage >= 100
    }

    mutating func update(_ snapshot: BatterySnapshot) -> BatteryAlert? {
        guard snapshot.isPresent, (0...100).contains(snapshot.percentage) else {
            return nil
        }

        defer {
            previous = snapshot
            if snapshot.isPluggedIn || snapshot.percentage > 25 {
                lowNotified = false
            }
            if !snapshot.isPluggedIn || snapshot.percentage < 99 {
                fullNotified = false
            }
        }

        guard let previous else {
            applyBaseline(snapshot)
            return nil
        }

        // Charger connected: report charging, or fully charged when already at 100%.
        if snapshot.isPluggedIn && !previous.isPluggedIn {
            if snapshot.percentage >= 100 {
                guard !fullNotified else { return nil }
                fullNotified = true
                return BatteryAlert(kind: .full, percentage: snapshot.percentage)
            }
            return BatteryAlert(kind: .charging, percentage: snapshot.percentage)
        }

        // Low battery while running on battery power.
        if !snapshot.isPluggedIn && snapshot.percentage <= 20 && !lowNotified {
            lowNotified = true
            return BatteryAlert(kind: .low, percentage: snapshot.percentage)
        }

        // Reached full charge while connected.
        if snapshot.isPluggedIn && snapshot.percentage >= 100 && !fullNotified {
            fullNotified = true
            return BatteryAlert(kind: .full, percentage: snapshot.percentage)
        }

        return nil
    }
}
