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
    @State private var navigationHistory: [SettingsTab] = [.notifications]
    @State private var historyIndex = 0
    @State private var isHistoryNavigation = false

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
        .onChange(of: navigation.selectedTab) { _, _ in
            recordNavigation()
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

    private var canGoBack: Bool { historyIndex > 0 }
    private var canGoForward: Bool { historyIndex < navigationHistory.count - 1 }

    private func goBack() {
        guard canGoBack else { return }
        isHistoryNavigation = true
        historyIndex -= 1
        navigation.selectedTab = navigationHistory[historyIndex]
        DispatchQueue.main.async { isHistoryNavigation = false }
    }

    private func goForward() {
        guard canGoForward else { return }
        isHistoryNavigation = true
        historyIndex += 1
        navigation.selectedTab = navigationHistory[historyIndex]
        DispatchQueue.main.async { isHistoryNavigation = false }
    }

    private func recordNavigation() {
        guard !isHistoryNavigation, let tab = navigation.selectedTab else { return }
        guard navigationHistory.last != tab else { return }
        if historyIndex < navigationHistory.count - 1 {
            navigationHistory = Array(navigationHistory.prefix(historyIndex + 1))
        }
        navigationHistory.append(tab)
        historyIndex = navigationHistory.count - 1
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
