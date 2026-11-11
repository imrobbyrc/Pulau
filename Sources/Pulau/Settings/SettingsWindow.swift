import AppKit
import SwiftUI
import UniformTypeIdentifiers

enum SettingsSection: String, CaseIterable, Identifiable {
    case island, notifications, agents, piSubagents
    var id: String { rawValue }

    var title: String {
        switch self {
        case .island: return "Island"
        case .notifications: return "Notifications"
        case .agents: return "Agents"
        case .piSubagents: return "Pi Subagents"
        }
    }

    var icon: String {
        switch self {
        case .island: return "island"
        case .notifications: return "bell"
        case .agents: return "robot"
        case .piSubagents: return "puzzle-piece"
        }
    }

    // System Settings-style colorful sidebar icon tile.
    var tint: Color {
        switch self {
        case .island: return Color(red: 0.36, green: 0.72, blue: 0.44)
        case .notifications: return Color(red: 0.96, green: 0.48, blue: 0.45)
        case .agents: return Color(red: 0.5, green: 0.62, blue: 0.92)
        case .piSubagents: return Color(red: 0.68, green: 0.5, blue: 0.88)
        }
    }
}

struct SettingsSectionHistory {
    private(set) var sections: [SettingsSection] = [.island]
    private(set) var index = 0

    var current: SettingsSection { sections[index] }
    var canGoBack: Bool { index > 0 }
    var canGoForward: Bool { index + 1 < sections.count }

    mutating func select(_ section: SettingsSection) {
        guard section != current else { return }
        sections = Array(sections.prefix(index + 1))
        sections.append(section)
        index += 1
    }

    mutating func goBack() {
        if canGoBack { index -= 1 }
    }

    mutating func goForward() {
        if canGoForward { index += 1 }
    }
}

/// Sidebar icon tile in the System Settings style: tinted glyph on a tinted tile.
private struct SettingsSidebarIcon: View {
    let name: String
    let tint: Color

    var body: some View {
        if let url = Bundle.module.url(forResource: name, withExtension: "svg", subdirectory: "SettingsIcons"),
           let image = NSImage(contentsOf: url) {
            Image(nsImage: image).renderingMode(.template).resizable().scaledToFit()
                .foregroundStyle(tint)
                .frame(width: 14, height: 14)
                .padding(6)
                .background(tint.opacity(0.16), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                .accessibilityHidden(true)
        } else {
            Image(systemName: "circle").resizable().scaledToFit()
                .foregroundStyle(tint)
                .frame(width: 26, height: 26)
                .accessibilityHidden(true)
        }
    }
}

/// Settings window built from native macOS chrome: split sidebar with search,
/// grouped form content, standard titlebar with traffic lights.
struct SettingsView: View {
    @ObservedObject var notifications: NotificationWatcher
    @ObservedObject var glm: GLMUsageStore
    @ObservedObject var codex: CodexUsageStore
    @ObservedObject var rex: RexAgentStore
    @ObservedObject var piPlugin: PiPluginManager
    @State private var navigation = SettingsSectionHistory()
    @State private var searchText = ""
    @State private var buddyEpoch = UUID()
    private var section: SettingsSection { navigation.current }

    private var selectionBinding: Binding<SettingsSection?> {
        Binding(
            get: { section },
            set: { if let item = $0 { navigation.select(item) } }
        )
    }

    private var filteredSections: [SettingsSection] {
        guard !searchText.isEmpty else { return SettingsSection.allCases }
        return SettingsSection.allCases.filter { $0.title.localizedCaseInsensitiveContains(searchText) }
    }

    var body: some View {
        NavigationSplitView {
            List(selection: selectionBinding) {
                ForEach(filteredSections) { item in
                    HStack(spacing: 10) {
                        SettingsSidebarIcon(name: item.icon, tint: item.tint)
                        Text(item.title)
                    }
                    .tag(item)
                }
            }
            .navigationSplitViewColumnWidth(min: 200, ideal: 215, max: 260)
            .searchable(text: $searchText, placement: .sidebar, prompt: "Search Settings")
        } detail: {
            Group {
                if filteredSections.isEmpty {
                    ContentUnavailableView.search(text: searchText)
                } else {
                    selectedSection
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .navigationTitle(section.title)
            .toolbar {
                ToolbarItemGroup(placement: .navigation) {
                    Button(action: goBack) { Image(systemName: "chevron.left") }
                        .disabled(!navigation.canGoBack)
                        .accessibilityLabel("Back")
                    Button(action: goForward) { Image(systemName: "chevron.right") }
                        .disabled(!navigation.canGoForward)
                        .accessibilityLabel("Forward")
                }
            }
        }
        .frame(width: 740, height: 572)
        .preferredColorScheme(.dark)
    }

    private func select(_ item: SettingsSection) { navigation.select(item) }
    private func goBack() { navigation.goBack() }
    private func goForward() { navigation.goForward() }

    @ViewBuilder
    private var selectedSection: some View {
        switch section {
        case .island: islandSection
        case .notifications: notificationsSection
        case .agents: agentsSection
        case .piSubagents: piPluginSection
        }
    }

    // MARK: Island

    private var islandSection: some View {
        Form {
            Section("Island Look") {
                LabeledContent("Appearance") {
                    Picker("Appearance", selection: $notifications.look) {
                        Text("Glassy").tag(IslandLook.glassy)
                        Text("Solid").tag(IslandLook.solid)
                        Text("System").tag(IslandLook.systemExperimental)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 250)
                }
                LabeledContent("Expand size") {
                    Picker("Expand size", selection: $notifications.expandPreference) {
                        Text("Default").tag(ExpandPreference.default)
                        Text("Minimal").tag(ExpandPreference.minimal)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 180)
                }
            }
            Section {
                Text("The look applies to the island, hover panels, and this window's glass card.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    // MARK: Notifications

    private var notificationsSection: some View {
        Form {
            Section("Capture") {
                Toggle("Notifications", isOn: Binding(
                    get: { notifications.isListening },
                    set: { $0 ? notifications.start() : notifications.stop() }
                ))
                LabeledContent("Status") {
                    Text(notifications.status).foregroundStyle(.secondary)
                }
            }
            Section("Test") {
                Button("Test banner (visual only)") { notifications.showTestBanner() }
                Button("Test usage alert") { notifications.showTestQuotaAlert() }
            }
            Section("Permissions") {
                Button("Full Disk Access Settings…") { notifications.openPrivacySettings() }
                Text("Pulau reads notification content. Full Disk Access required.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    // MARK: Agents

    private var agentsSection: some View {
        Form {
            Section("Usage") {
                usageRow("GLM 5h", glm.fiveHourRemainingPercent, glm.hasKey ? nil : "Set GLM API key")
                if glm.hasKey {
                    usageRow("Weekly", glm.weeklyRemainingPercent, nil)
                }
                usageRow("Codex 5h", codex.signInState == .signedIn ? codex.fiveHourRemaining : nil,
                         codex.signInState == .signedIn ? nil : "Sign in to Codex")
                HStack(spacing: 8) {
                    if glm.hasKey {
                        Button("GLM: refresh") { glm.refreshNow() }
                        Button("Set key…") { setGLMKey() }
                        Button("Remove key") { glm.removeKey() }
                    } else {
                        Button("Set GLM API key…") { setGLMKey() }
                    }
                    if codex.signInState == .signedIn {
                        Button("Codex: refresh") { codex.refreshNow() }
                        Button("Sign out") { codex.signOut() }
                    } else if codex.signInState == .signingIn {
                        Button("Cancel Codex sign-in") { codex.signOut() }
                    } else {
                        Button("Sign in to Codex…") { codex.signIn() }
                    }
                }
                .buttonStyle(.bordered)
                .frame(maxWidth: .infinity, alignment: .leading)
                if let error = glm.error { Text(error).font(.footnote).foregroundStyle(.secondary) }
                if let error = codex.error { Text(error).font(.footnote).foregroundStyle(.secondary) }
            }
            Section("Usage alerts") {
                Text("A liquid circle detaches from the island when a 5h limit crosses a threshold.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Button("Test usage alert") { notifications.showTestQuotaAlert() }
            }
            Section("Working buddy") {
                buddyGroup
                    .id(buddyEpoch)
            }
            Section("Agent awake") {
                Toggle("Keep awake while agents work", isOn: Binding(
                    get: { notifications.sleepGuard.isEnabled },
                    set: { notifications.sleepGuard.isEnabled = $0 }
                ))
                LabeledContent("Sleep after idle") {
                    Picker("Sleep after idle", selection: Binding(
                        get: { notifications.sleepGuard.idleMinutes },
                        set: { notifications.sleepGuard.idleMinutes = $0 }
                    )) {
                        Text("1m").tag(1)
                        Text("2m").tag(2)
                        Text("5m").tag(5)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 150)
                    .disabled(!notifications.sleepGuard.isEnabled)
                }
                LabeledContent("Sleep guard") {
                    Text(notifications.sleepGuard.isEnabled
                            ? (notifications.sleepPreventing ? "Keeping Mac awake" : "Sleep allowed")
                            : "Off")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
    }

    private var buddyGroup: some View {
        let custom = notifications.buddyStore
        return HStack(spacing: 12) {
            // buddyEpoch bumps so the preview re-reads the store after adopt/reset.
            Group {
                if let image = custom.resolve() {
                    BuddyAssetView(image: image, animate: true)
                        .frame(width: 32, height: 32)
                } else {
                    AgentEyes(animate: true).frame(width: 32, height: 16)
                }
            }
            .frame(width: 40, height: 40)
            .background(RoundedRectangle(cornerRadius: 8).fill(.quaternary))
            Button(custom.usesCustom ? "Change image…" : "Choose image/GIF…") { chooseBuddy() }
            if custom.usesCustom {
                Button("Use built-in eyes") { custom.reset() }
            }
            if let name = custom.usesCustom ? custom.assetName : nil {
                Text(name).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .buttonStyle(.bordered)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func chooseBuddy() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowedContentTypes = [.image]
        panel.message = "Choose an image or animated GIF for the working buddy"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            _ = try notifications.buddyStore.adopt(url)
            buddyEpoch = UUID()
        } catch {
            let alert = NSAlert(error: error)
            alert.runModal()
        }
    }

    // MARK: Pi Subagents

    private var piPluginSection: some View {
        Form {
            Section("Plugin") {
                if piPlugin.busy {
                    Text("Updating Pi plugin…").foregroundStyle(.secondary)
                } else if let status = piPlugin.status {
                    if status.source != nil {
                        Toggle("Enable Pi Subagents", isOn: Binding(
                            get: { piPlugin.status?.enabled ?? false },
                            set: { piPlugin.setEnabled($0) }
                        ))
                        .disabled(status.piFiltered || !status.filesAvailable)
                        if !status.filesAvailable {
                            Text("Plugin files missing; uninstall and reinstall.")
                                .font(.footnote).foregroundStyle(.secondary)
                        } else if status.piFiltered {
                            Text("Managed by pi config; change its filter there.")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                        Button("Uninstall Pi Subagents Plugin…") { confirmPiPluginRemoval() }
                    } else {
                        Button("Install Pi plugin") { piPlugin.install() }
                    }
                }
            }
            Section("Notes") {
                Text("Session /pulau-subagents off still applies. Older Pi sessions may need /reload after subagents finish.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                if let message = piPlugin.message {
                    Text(message).font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
        .onAppear { piPlugin.refresh() }
    }

    private func usageRow(_ label: String, _ percent: Double?, _ fallback: String?) -> some View {
        LabeledContent(label) {
            if let percent {
                Text("\(Int(percent.rounded()))% left").foregroundStyle(.secondary)
            } else {
                Text(fallback ?? "unavailable").foregroundStyle(.secondary)
            }
        }
    }

    private func confirmPiPluginRemoval() {
        let alert = NSAlert()
        alert.messageText = "Uninstall Pi Subagents plugin?"
        alert.informativeText = "This disables reporting and removes the plugin registration from Pi. Existing Pi sessions may need /reload after active subagents finish. Pi data will not be deleted."
        alert.addButton(withTitle: "Uninstall")
        alert.addButton(withTitle: "Cancel")
        if alert.runModal() == .alertFirstButtonReturn { piPlugin.uninstall() }
    }

    private func setGLMKey() {
        let alert = NSAlert()
        alert.messageText = "Set GLM API key"
        alert.informativeText = "Your key is stored in Keychain."
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        let field = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 280, height: 24))
        alert.accessoryView = field
        if alert.runModal() == .alertFirstButtonReturn { glm.setKey(field.stringValue) }
    }
}

/// Minimal menu-bar menu: settings entry point plus quit.
struct PulauMenuContent: View {
    @ObservedObject var notifications: NotificationWatcher
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("Settings…") {
            openWindow(id: "pulau-settings")
            NSApp.activate(ignoringOtherApps: true)
        }
        Divider()
        Button("Quit Pulau") { NSApplication.shared.terminate(nil) }
    }
}
