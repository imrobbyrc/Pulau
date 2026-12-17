import SwiftUI

// MARK: - Sections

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
        case .island: "Look and hover behavior for the notch island."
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

    var tint: Color {
        switch self {
        case .island: .gray
        case .notifications: .blue
        case .permissions: .green
        case .about: .gray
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

// MARK: - Navigation History

/// Back/forward history for settings tabs. The initial tab is recorded when
/// the view appears, so opening Settings directly on another tab does not
/// leave a stale Notifications entry underneath it.
struct SettingsNavigationHistory: Equatable {
    private(set) var tabs: [SettingsTab] = []
    private(set) var index = -1

    var current: SettingsTab? {
        tabs.indices.contains(index) ? tabs[index] : nil
    }

    var canGoBack: Bool { index > 0 }
    var canGoForward: Bool { index >= 0 && index < tabs.count - 1 }

    mutating func record(_ tab: SettingsTab) {
        if let current {
            guard current != tab else { return }
            tabs = Array(tabs.prefix(index + 1))
        } else {
            tabs.removeAll()
            index = -1
        }
        tabs.append(tab)
        index = tabs.count - 1
    }

    mutating func goBack() -> SettingsTab? {
        guard canGoBack else { return nil }
        index -= 1
        return tabs[index]
    }

    mutating func goForward() -> SettingsTab? {
        guard canGoForward else { return nil }
        index += 1
        return tabs[index]
    }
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
    @State private var history = SettingsNavigationHistory()

    private var activeTab: SettingsTab {
        navigation.selectedTab ?? .notifications
    }

    var body: some View {
        NavigationSplitView(columnVisibility: .constant(.all)) {
            settingsSidebar
                .frame(width: 200)
                .navigationSplitViewColumnWidth(min: 200, ideal: 200, max: 200)
                .toolbar(removing: .sidebarToggle)
        } detail: {
            SettingsDetailView(tab: activeTab, watcher: watcher, sessionCenter: sessionCenter)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .navigationTitle(activeTab.title)
        .navigationSubtitle(activeTab.subtitle)
        .navigationSplitViewStyle(.balanced)
        .frame(minWidth: 760, minHeight: 590)
        .toolbar {
            ToolbarItemGroup(placement: .navigation) {
                Button {
                    goBack()
                } label: {
                    Image(systemName: "chevron.backward")
                }
                .disabled(!canGoBack)
                .help("Back")

                Button {
                    goForward()
                } label: {
                    Image(systemName: "chevron.right")
                }
                .disabled(!canGoForward)
                .help("Forward")
            }
        }
        .onAppear {
            history.record(activeTab)
        }
        .onChange(of: navigation.selectedTab) { _, _ in
            history.record(activeTab)
        }
        .background(SettingsSidebarMaterial().ignoresSafeArea())
    }

    private var settingsSidebar: some View {
        List(selection: $navigation.selectedTab) {
            Section("Application") {
                ForEach(SettingsTab.allCases) { tab in
                    SettingsSidebarItemRow(
                        title: tab.title,
                        subtitle: tab.subtitle,
                        systemImage: tab.systemImage,
                        tint: tab.tint,
                        isSelected: activeTab == tab
                    )
                    .tag(tab)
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
        .listStyle(.sidebar)
        .scrollContentBackground(.hidden)
        .scrollEdgeEffectStyle(.soft, for: .all)
    }

    private var canGoBack: Bool { history.canGoBack }
    private var canGoForward: Bool { history.canGoForward }

    private func goBack() {
        guard let tab = history.goBack() else { return }
        navigation.selectedTab = tab
    }

    private func goForward() {
        guard let tab = history.goForward() else { return }
        navigation.selectedTab = tab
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
                IslandSettingsPane(watcher: watcher)
            case .notifications:
                NotificationSettingsPane(watcher: watcher)
            case .permissions:
                PermissionsSettingsPane(watcher: watcher, sessionCenter: sessionCenter)
            case .about:
                AboutSettingsPane()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}
