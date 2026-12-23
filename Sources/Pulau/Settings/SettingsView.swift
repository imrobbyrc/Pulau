import SwiftUI

// Settings chrome adapted from Atoll
// (https://github.com/Ebullioscopic/Atoll), GPL-3.0; see
// THIRD_PARTY_NOTICES.md: grouped sidebar with System-Settings-style colored
// icon tiles, and grouped Form detail panes.

enum SettingsTab: String, CaseIterable, Identifiable {
    case island
    case notifications
    case permissions
    case about

    var id: Self { self }

    var title: String {
        switch self {
        case .island: "Island"
        case .notifications: "Notifications"
        case .permissions: "Permissions"
        case .about: "About"
        }
    }

    var subtitle: String {
        switch self {
        case .island: "Look, hover behavior, battery, video, and vault."
        case .notifications: "Capture, sources, and native banner suppression."
        case .permissions: "Accessibility, Full Disk Access, and Pi bridge status."
        case .about: "Version and system requirements."
        }
    }

    var systemImage: String {
        switch self {
        case .island: "sparkles"
        case .notifications: "bell.badge"
        case .permissions: "checkmark.seal.fill"
        case .about: "info.circle"
        }
    }

    /// Icon tile colours, System Settings style: distinct hues within each
    /// sidebar group so neighbouring rows never share a colour.
    var tint: Color {
        switch self {
        case .island: .purple
        case .notifications: .blue
        case .permissions: .green
        case .about: .gray
        }
    }

    /// Sidebar groups, Atoll style: neighbour tabs share a header.
    var group: SettingsTabGroup {
        switch self {
        case .island, .notifications: .core
        case .permissions: .system
        case .about: .info
        }
    }
}

enum SettingsTabGroup: String, CaseIterable, Identifiable {
    case core
    case system
    case info

    var id: Self { self }

    var title: String? {
        switch self {
        case .core: "Core"
        case .system: "System"
        case .info: nil
        }
    }
}

// MARK: - Navigation State (singleton so external code can set the tab)

@MainActor
@Observable
final class SettingsNavigation {
    static let shared = SettingsNavigation()

    var selectedTab: SettingsTab? = .notifications

    private init() {}
}

// MARK: - Version Helper

enum AppVersion {
    static let displayString: String = {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.0"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "0"
        return "Version \(version) (\(build))"
    }()
}

// MARK: - Main Settings View

struct SettingsView: View {
    let watcher: NotificationWatcher
    @ObservedObject var sessionCenter: PiSessionCenterStore
    @State private var navigation = SettingsNavigation.shared

    private var selectedTab: SettingsTab {
        navigation.selectedTab ?? .notifications
    }

    private var groups: [(group: SettingsTabGroup, tabs: [SettingsTab])] {
        SettingsTabGroup.allCases.map { group in
            (group, SettingsTab.allCases.filter { $0.group == group })
        }
    }

    var body: some View {
        NavigationSplitView {
            List(selection: selectionBinding) {
                ForEach(groups, id: \.group) { section in
                    Section {
                        ForEach(section.tabs) { tab in
                            NavigationLink(value: tab) {
                                sidebarRow(for: tab)
                            }
                            .tag(tab)
                        }
                    } header: {
                        if let title = section.group.title {
                            Text(title)
                        }
                    }
                }

                Section {
                    Text(AppVersion.displayString)
                        .font(.footnote)
                        .foregroundStyle(.tertiary)
                        .fontDesign(.monospaced)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 8)
                        .listRowSeparator(.hidden)
                        .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 6, trailing: 0))
                }
            }
            .listStyle(SidebarListStyle())
            .frame(minWidth: 200)
            .toolbar(removing: .sidebarToggle)
            .navigationSplitViewColumnWidth(min: 200, ideal: 210, max: 240)
            .environment(\.defaultMinListRowHeight, 32)
        } detail: {
            SettingsDetailView(tab: selectedTab, watcher: watcher, sessionCenter: sessionCenter)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .navigationSplitViewStyle(.balanced)
        .toolbar(removing: .sidebarToggle)
        .formStyle(.grouped)
        .frame(minWidth: 700, minHeight: 590)
        .background(SettingsSidebarMaterial().ignoresSafeArea())
    }

    private var selectionBinding: Binding<SettingsTab> {
        Binding(
            get: { selectedTab },
            set: { navigation.selectedTab = $0 }
        )
    }

    /// System Settings-style sidebar row: a colored icon tile followed by the
    /// tab title.
    private func sidebarRow(for tab: SettingsTab) -> some View {
        HStack(spacing: 8) {
            Image(systemName: tab.systemImage)
                .font(.system(size: 12, weight: .medium))
                .symbolRenderingMode(.monochrome)
                .foregroundStyle(.white)
                .frame(width: 22, height: 22)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(tab.tint.gradient)
                )
                .accessibilityHidden(true)
            Text(tab.title)
        }
        .padding(.vertical, 2)
    }
}

// MARK: - Detail

private struct SettingsDetailView: View {
    let tab: SettingsTab
    let watcher: NotificationWatcher
    let sessionCenter: PiSessionCenterStore

    var body: some View {
        Group {
            switch tab {
            case .island:
                IslandSettingsPane(watcher: watcher, devices: watcher.devices, compress: watcher.compress, vault: watcher.vault)
            case .notifications:
                NotificationSettingsPane(watcher: watcher)
            case .permissions:
                PermissionsSettingsPane(watcher: watcher, sessionCenter: sessionCenter)
            case .about:
                AboutSettingsPane()
            }
        }
        .navigationTitle(tab.title)
        .navigationSubtitle(tab.subtitle)
    }
}

// MARK: - Sidebar material

/// Keeps the sidebar legible on both appearances, Atoll-style glass when the
/// system supports it.
struct SettingsSidebarMaterial: View {
    var body: some View {
        Group {
            if #available(macOS 26.0, *) {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .glassEffect(
                        .clear
                            .tint(Color.white.opacity(0.1))
                            .interactive(),
                        in: .rect(cornerRadius: 18)
                    )
            } else {
                ZStack {
                    Color(NSColor.windowBackgroundColor)
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .fill(.ultraThinMaterial)
                }
            }
        }
    }
}
