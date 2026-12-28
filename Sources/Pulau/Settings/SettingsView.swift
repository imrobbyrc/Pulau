import SwiftUI

// Settings chrome adapted from Atoll
// (https://github.com/Ebullioscopic/Atoll), GPL-3.0; see
// THIRD_PARTY_NOTICES.md: grouped sidebar with System-Settings-style colored
// icon tiles, and grouped Form detail panes.

enum SettingsTab: String, CaseIterable, Identifiable {
    case island
    case usage
    case notifications
    case vault
    case clipboard
    case commands
    case keepAwake
    case shelf
    case video
    case permissions
    case system
    case about

    var id: Self { self }

    var title: String {
        switch self {
        case .island: "Island"
        case .usage: "Usage"
        case .notifications: "Notifications"
        case .vault: "Vault"
        case .clipboard: "Clipboard"
        case .commands: "Commands"
        case .keepAwake: "Keep Awake"
        case .shelf: "Shelf"
        case .video: "Compress"
        case .permissions: "Permissions"
        case .system: "System"
        case .about: "About"
        }
    }

    var subtitle: String {
        switch self {
        case .island: "Look, hover behavior, display, and battery."
        case .usage: "Codex and GLM accounts and quota polling."
        case .notifications: "Capture, sources, and native banner suppression."
        case .vault: "Bitwarden CLI, Touch ID unlock, and auto-lock."
        case .clipboard: "Recent copied text with source app icons."
        case .commands: "Searchable CLI command snippets with parameters."
        case .keepAwake: "Prevent sleep manually or while Rex and Pi agents work."
        case .shelf: "Temporary drop tray for parking and dragging files."
        case .video: "Drop-to-compress presets for video and images."
        case .permissions: "Accessibility, Full Disk Access, and Pi bridge status."
        case .system: "Launch at login and global keyboard shortcuts."
        case .about: "Version and system requirements."
        }
    }

    var systemImage: String {
        switch self {
        case .island: "sparkles"
        case .usage: "gauge.with.dots.needle.67percent"
        case .notifications: "bell.badge"
        case .vault: "key.horizontal.fill"
        case .clipboard: "doc.on.clipboard"
        case .commands: "terminal.fill"
        case .keepAwake: "cup.and.saucer.fill"
        case .shelf: "tray.and.arrow.down"
        case .video: "film"
        case .permissions: "checkmark.seal.fill"
        case .system: "gearshape.fill"
        case .about: "info.circle"
        }
    }

    /// Icon tile colours, System Settings style: distinct hues within each
    /// sidebar group so neighbouring rows never share a colour.
    var tint: Color {
        switch self {
        case .island: .purple
        case .usage: .orange
        case .notifications: .blue
        case .vault: .teal
        case .clipboard: .cyan
        case .commands: .pink
        case .keepAwake: .brown
        case .shelf: .mint
        case .video: .indigo
        case .permissions: .green
        case .system: .gray
        case .about: .secondary
        }
    }

    /// Sidebar groups, Atoll style: neighbour tabs share a header.
    var group: SettingsTabGroup {
        switch self {
        case .island, .usage, .notifications: .core
        case .vault, .clipboard, .commands, .keepAwake, .shelf, .video: .tools
        case .permissions, .system: .system
        case .about: .info
        }
    }
}

enum SettingsTabGroup: String, CaseIterable, Identifiable {
    case core
    case tools
    case system
    case info

    var id: Self { self }

    var title: String? {
        switch self {
        case .core: "Core"
        case .tools: "Tools"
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

    var selectedTab: SettingsTab? = .island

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
        navigation.selectedTab ?? .island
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
                IslandSettingsPane(watcher: watcher, devices: watcher.devices)
            case .usage:
                UsageSettingsPane(codex: watcher.codex, glm: watcher.glm, claude: watcher.claude, antigravity: watcher.antigravity)
            case .notifications:
                NotificationSettingsPane(watcher: watcher)
            case .vault:
                VaultSettingsPane(vault: watcher.vault)
            case .clipboard:
                ClipboardSettingsPane(clipboard: watcher.clipboard)
            case .commands:
                CommandsSettingsPane(commands: watcher.commands)
            case .keepAwake:
                KeepAwakeSettingsPane(keepAwake: watcher.keepAwake)
            case .shelf:
                ShelfSettingsPane(shelf: watcher.shelf)
            case .video:
                VideoSettingsPane(compress: watcher.compress, imageCompress: watcher.imageCompress)
            case .permissions:
                PermissionsSettingsPane(watcher: watcher, sessionCenter: sessionCenter)
            case .system:
                SystemSettingsPane(watcher: watcher)
            case .about:
                AboutSettingsPane()
            }
        }
        .navigationTitle(tab.title)
        .navigationSubtitle(tab.subtitle)
    }
}

// MARK: - Shared Settings Primitives

/// Standard title + secondary caption label used in grouped Settings rows.
struct SettingsRowLabel: View {
    let title: String
    let subtitle: String

    init(_ title: String, _ subtitle: String) {
        self.title = title
        self.subtitle = subtitle
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
            Text(subtitle)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}

/// Inline status dot + text for `LabeledContent` rows.
struct SettingsStatusIndicator: View {
    let text: String
    let color: Color

    var body: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(color)
                .frame(width: 7, height: 7)
                .accessibilityHidden(true)
            Text(text)
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Compact pill with colored dot and primary-contrast label for quick status
/// scanning across Light and Dark appearances.
struct SettingsStatusPill: View {
    let text: String
    let color: Color

    var body: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(color)
                .frame(width: 6, height: 6)
                .accessibilityHidden(true)
            Text(text)
                .font(.caption.weight(.medium))
                .foregroundStyle(.primary)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(color.opacity(0.14), in: Capsule())
        .overlay(Capsule().strokeBorder(color.opacity(0.28), lineWidth: 0.5))
        .accessibilityElement(children: .combine)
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
