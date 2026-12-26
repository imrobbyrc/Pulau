import SwiftUI

/// Native macOS battery indicator (the menu-bar battery, via SF Symbols'
/// `battery.*` glyphs) instead of a custom-drawn shape. The symbol bucket
/// tracks the level, the fill color follows the classic status logic, and a
/// small bolt / plug overlays the body while charging or plugged in.
struct BatteryGlyphView: View {
    var level: Int
    var isCharging = false
    var isPluggedIn = false
    var width: CGFloat = 26

    /// Nearest SF Symbol bucket for the current level.
    private var levelSymbol: String {
        switch level {
        case ..<8: "battery.0percent"
        case ..<32: "battery.25percent"
        case ..<58: "battery.50percent"
        case ..<85: "battery.75percent"
        default: "battery.100"
        }
    }

    /// Classic menu-bar status color: green while charging / plugged / full,
    /// red while low on battery power, standard white otherwise.
    private var statusColor: Color {
        if level <= 20 && !isCharging && !isPluggedIn {
            return .red
        }
        if isCharging || isPluggedIn || level == 100 {
            return .green
        }
        return .white
    }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Image(systemName: levelSymbol)
            .font(.system(size: width))
            .symbolRenderingMode(.monochrome)
            .foregroundStyle(statusColor)
            .contentTransition(.symbolEffect(.replace))
            .overlay {
                if isCharging {
                    Image(systemName: "bolt.fill")
                        .font(.system(size: width * 0.38, weight: .black))
                        .foregroundStyle(statusColor == .white ? Color(nsColor: .controlTextColor) : .white)
                        .offset(x: width * 0.06)
                        .transition(reduceMotion ? .opacity : .scale(scale: 0.6).combined(with: .opacity))
                } else if isPluggedIn {
                    Image(systemName: "powerplug.fill")
                        .font(.system(size: width * 0.34, weight: .bold))
                        .foregroundStyle(statusColor == .white ? Color(nsColor: .controlTextColor) : .white)
                        .offset(x: width * 0.06)
                        .transition(reduceMotion ? .opacity : .scale(scale: 0.6).combined(with: .opacity))
                }
            }
            .animation(Motion.value, value: statusColor)
            .animation(Motion.value, value: levelSymbol)
            .animation(Motion.micro, value: isCharging)
            .animation(Motion.micro, value: isPluggedIn)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(
                "\(level) percent battery"
                    + (isCharging ? ", charging" : isPluggedIn ? ", plugged in" : "")
            )
    }
}
