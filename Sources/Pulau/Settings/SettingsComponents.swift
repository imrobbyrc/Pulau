import AppKit
import SwiftUI

/// Sidebar/detail icon used by the Dynamic-Notch-style settings chrome:
/// a compact rounded gradient badge with a small white symbol.
struct SettingsSectionIconBadge: View {
    let systemImage: String
    let tint: Color
    var size: CGFloat = 22
    var iconSize: CGFloat = 10
    var cornerRadius: CGFloat = 6
    var iconColor: Color = .white

    var body: some View {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .fill(tint.gradient)
            .frame(width: size, height: size)
            .overlay {
                Image(systemName: systemImage)
                    .font(.system(size: iconSize, weight: .semibold))
                    .foregroundStyle(iconColor)
            }
    }
}

/// A rounded settings card with a headline outside the filled content area.
struct SettingsCard<Content: View>: View {
    let title: String
    var spacing: CGFloat = 10
    var padding: CGFloat = 8
    @ViewBuilder let content: () -> Content

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: spacing) {
                content()
            }
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
        } label: {
            Text(title)
                .font(.headline)
                .padding(.bottom, 5)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 10)
        .groupBoxStyle(SettingsCardGroupBoxStyle(colorScheme: colorScheme))
    }
}

private struct SettingsCardGroupBoxStyle: GroupBoxStyle {
    let colorScheme: ColorScheme

    func makeBody(configuration: Configuration) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            configuration.label
                .padding(.leading, 15)
            configuration.content
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background {
                    RoundedRectangle(cornerRadius: 15, style: .continuous)
                        .fill(colorScheme == .dark ? Color.white.opacity(0.055) : Color.white.opacity(0.5))
                        .overlay {
                            RoundedRectangle(cornerRadius: 15, style: .continuous)
                                .strokeBorder(
                                    colorScheme == .dark
                                        ? Color.white.opacity(0.05)
                                        : Color.black.opacity(0.07),
                                    lineWidth: 0.5
                                )
                        }
                }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A sidebar row whose icon matches the card/detail badge language.
struct SettingsSidebarItemRow: View {
    let title: String
    let subtitle: String
    let systemImage: String
    let tint: Color
    let isSelected: Bool

    var body: some View {
        HStack(spacing: 8) {
            SettingsSectionIconBadge(
                systemImage: systemImage,
                tint: tint,
                size: 22,
                iconSize: 10,
                cornerRadius: 6
            )
            Text(title)
        }
        .foregroundStyle(Color.primary.opacity(isSelected ? 1 : 0.82))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(title), \(subtitle)")
    }
}

/// A toggle row with the same badge rhythm used inside settings cards.
struct SettingsIconToggleRow: View {
    let title: String
    let subtitle: String
    let systemImage: String
    let tint: Color
    @Binding var isOn: Bool

    var body: some View {
        Toggle(isOn: $isOn) {
            HStack(alignment: .center, spacing: 12) {
                SettingsSectionIconBadge(
                    systemImage: systemImage,
                    tint: tint,
                    size: 30,
                    iconSize: 14,
                    cornerRadius: 9
                )
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
        }
        .toggleStyle(.switch)
        .accessibilityElement(children: .combine)
    }
}

/// Horizontal content inside a card, with the same badge rhythm.
struct SettingsIconRow<Content: View>: View {
    let title: String
    let subtitle: String
    let systemImage: String
    let tint: Color
    @ViewBuilder let content: () -> Content

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            SettingsSectionIconBadge(
                systemImage: systemImage,
                tint: tint,
                size: 30,
                iconSize: 14,
                cornerRadius: 9
            )
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 12)
            content()
        }
        .accessibilityElement(children: .combine)
    }
}

/// Icon row for larger controls. The control belongs beneath the copy so it
/// never runs into the card’s trailing edge.
struct SettingsIconDetailRow<Content: View>: View {
    let title: String
    let subtitle: String
    let systemImage: String
    let tint: Color
    @ViewBuilder let content: () -> Content

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            SettingsSectionIconBadge(
                systemImage: systemImage,
                tint: tint,
                size: 30,
                iconSize: 14,
                cornerRadius: 9
            )

            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                content()
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }
}

/// The Dynamic-Notch-style scrolled detail body: generous cards, hidden
/// indicators, and a soft top edge.
struct SettingsPage<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 20) {
                content()
            }
            .padding(.vertical, 15)
            .padding(.horizontal, 5)
        }
        .scrollEdgeEffectStyle(.soft, for: .top)
    }
}

/// Native sidebar material behind the transparent split view.
struct SettingsSidebarMaterial: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .sidebar
        view.blendingMode = .behindWindow
        view.state = .active
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}
