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

    // Rex-style colorful app-icon tile tint.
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

private struct SettingsWindowTransparency: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async { configure(view.window) }
        return view
    }

    func updateNSView(_ view: NSView, context: Context) { configure(view.window) }

    private func configure(_ window: NSWindow?) {
        guard let window else { return }
        // The content paints both sides of the transparent titlebar.
        window.isOpaque = true
        window.backgroundColor = NSColor(red: 16 / 255, green: 22 / 255, blue: 18 / 255, alpha: 1)
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isMovableByWindowBackground = true
        if !window.styleMask.contains(.fullSizeContentView) {
            window.styleMask.insert(.fullSizeContentView)
        }
        // SwiftUI reapplies its own chrome after launch; re-assert full-size content
        // so the header can sit in the titlebar strip like Rex's window.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            guard window.isVisible else { return }
            if !window.styleMask.contains(.fullSizeContentView) {
                window.styleMask.insert(.fullSizeContentView)
            }
        }
    }
}

private struct KoboyoSettingsIcon: View {
    let name: String
    var tint: Color = .white

    var body: some View {
        if let url = Bundle.module.url(forResource: name, withExtension: "svg", subdirectory: "SettingsIcons"),
           let image = NSImage(contentsOf: url) {
            Image(nsImage: image).renderingMode(.template).resizable().scaledToFit()
                .foregroundStyle(tint)
                .accessibilityHidden(true)
        } else {
            Image(systemName: "circle").resizable().scaledToFit()
                .foregroundStyle(tint)
                .accessibilityHidden(true)
        }
    }
}

private struct SettingsScrollOffsetKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}

/// Rex settings palette, measured from a Misty-Forest-themed Rex Beta window.
private enum RexLook {
    static let canvas = Color(red: 0.063, green: 0.086, blue: 0.071)
    static let sidebar = Color(red: 0.078, green: 0.102, blue: 0.086)
    static let card = Color(red: 0.090, green: 0.114, blue: 0.098)
    static let field = Color(red: 0.122, green: 0.149, blue: 0.129)
    static let rowSelected = Color(red: 0.114, green: 0.137, blue: 0.122)
    static let hairline = Color(red: 0.13, green: 0.16, blue: 0.14)
    static let buttonBg = Color(red: 0.137, green: 0.165, blue: 0.145)
    static let text = Color(red: 0.76, green: 0.81, blue: 0.77)
}

/// Dedicated settings window with searchable sidebar navigation and grouped detail panes.
struct SettingsView: View {
    @ObservedObject var notifications: NotificationWatcher
    @ObservedObject var glm: GLMUsageStore
    @ObservedObject var codex: CodexUsageStore
    @ObservedObject var rex: RexAgentStore
    @ObservedObject var piPlugin: PiPluginManager
    @State private var navigation = SettingsSectionHistory()
    @State private var searchText = ""
    @State private var buddyEpoch = UUID()
    @State private var scrollOffset: CGFloat = 0
    private var section: SettingsSection { navigation.current }

    private var filteredSections: [SettingsSection] {
        guard !searchText.isEmpty else { return SettingsSection.allCases }
        return SettingsSection.allCases.filter { $0.title.localizedCaseInsensitiveContains(searchText) }
    }

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 9) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(.white.opacity(0.5))
                    TextField("Search Settings", text: $searchText)
                        .textFieldStyle(.plain)
                        .font(.system(size: Design.settingsSearch))
                    if !searchText.isEmpty {
                        Button { searchText = "" } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(.white.opacity(0.45))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Clear search")
                    }
                }
                .padding(.horizontal, 10)
                .frame(height: 28)
                .background(RexLook.field, in: Capsule())
                .padding(.horizontal, 9)
                .padding(.top, 36)

                VStack(spacing: 0) {
                    ForEach(filteredSections) { item in
                        Button { select(item) } label: {
                            HStack(spacing: 8) {
                                KoboyoSettingsIcon(name: item.icon, tint: item.tint)
                                    .frame(width: section == item ? 28 : 20, height: section == item ? 28 : 20)
                                    .background(item.tint.opacity(0.16), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.title)
                                        .font(.system(size: Design.settingsRowTitle, weight: section == item ? .semibold : .regular))
                                        .foregroundStyle(RexLook.text)
                                    if section == item {
                                        Text(sectionSubtitle(item))
                                            .font(.system(size: Design.settingsRowSubtitle))
                                            .foregroundStyle(.white.opacity(0.5))
                                            .lineLimit(1)
                                    }
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 6)
                            .frame(maxWidth: .infinity, minHeight: section == item ? 40 : 32, alignment: .leading)
                            .background(section == item ? RexLook.rowSelected : .clear,
                                        in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .padding(.horizontal, 9)
                        .padding(.bottom, section == item ? 12 : 0)
                    }
                }
                Spacer(minLength: 0)
            }
            .frame(width: 214)
            .background(RexLook.sidebar.ignoresSafeArea(.container, edges: .top))
            Rectangle().fill(RexLook.canvas).frame(width: 1)
                .ignoresSafeArea(.container, edges: .top)
            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    HStack(spacing: 0) {
                        Button(action: goBack) {
                            Image(systemName: "chevron.left")
                                .font(.system(size: 14, weight: .medium))
                                .frame(width: 36, height: 36)
                        }
                        Rectangle().fill(.white.opacity(0.12)).frame(width: 1, height: 16)
                        Button(action: goForward) {
                            Image(systemName: "chevron.right")
                                .font(.system(size: 14, weight: .medium))
                                .frame(width: 36, height: 36)
                        }
                    }
                    .foregroundStyle(.white.opacity(0.85))
                    .buttonStyle(.plain)
                    .background(RexLook.field, in: Capsule())
                    .overlay(Capsule().stroke(.white.opacity(0.12), lineWidth: 1))
                    .opacity(navigation.canGoBack || navigation.canGoForward ? 1 : 0.7)
                    Text(section.title)
                        .font(.system(size: Design.settingsWindowTitle, weight: .bold))
                        .foregroundStyle(.white.opacity(0.95))
                    Spacer(minLength: 0)
                }
                .padding(.leading, 8)
                .padding(.trailing, 20)
                .padding(.top, 6)
                ZStack(alignment: .top) {
                ScrollView {
                    GeometryReader { proxy in
                        Color.clear.preference(key: SettingsScrollOffsetKey.self,
                                               value: proxy.frame(in: .named("settingsScroll")).minY)
                    }
                    .frame(height: 0)
                    if filteredSections.isEmpty {
                        ContentUnavailableView.search(text: searchText)
                            .frame(maxWidth: .infinity, minHeight: 280)
                    } else {
                        selectedSection
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 20)
                            .padding(.top, 0)
                            .padding(.bottom, 24)
                    }
                }
                .coordinateSpace(name: "settingsScroll")
                .onPreferenceChange(SettingsScrollOffsetKey.self) { scrollOffset = max(0, -$0) }
                LinearGradient(colors: [.black.opacity(scrollOffset > 0 ? 0.35 : 0), .clear],
                               startPoint: .top, endPoint: .bottom)
                    .frame(height: 14)
                    .allowsHitTesting(false)
                if scrollOffset > 0 {
                    Rectangle().fill(.black.opacity(0.32))
                        .frame(height: 1)
                        .shadow(color: .black.opacity(0.5), radius: 6, y: 3)
                        .allowsHitTesting(false)
                }
                }
            }
        }
        .frame(width: 740, height: 544)
        .background { windowBackground }
        .background { SettingsWindowTransparency().allowsHitTesting(false).accessibilityHidden(true) }
        .foregroundStyle(RexLook.text)
        .preferredColorScheme(.dark)
        .environment(\.colorScheme, .dark)
    }

    @ViewBuilder
    private var windowBackground: some View {
        // Rex settings window is opaque themed canvas, not glass.
        RexLook.canvas
            .ignoresSafeArea()
    }

    private func select(_ item: SettingsSection) { navigation.select(item) }
    private func goBack() { navigation.goBack() }
    private func goForward() { navigation.goForward() }

    private func sectionSubtitle(_ item: SettingsSection) -> String {
        switch item {
        case .island:
            switch notifications.look {
            case .glassy: return "Glassy"
            case .solid: return "Solid"
            case .systemExperimental: return "System"
            }
        case .notifications: return notifications.isListening ? "Running" : "Off"
        case .agents: return "GLM · Codex · Rex"
        case .piSubagents: return piPlugin.busy ? "Updating" : (piPlugin.status?.enabled == true ? "Enabled" : "Not installed")
        }
    }

    @ViewBuilder
    private var selectedSection: some View {
        switch section {
        case .island: islandSection
        case .notifications: notificationsSection
        case .agents: agentsSection
        case .piSubagents: piPluginSection
        }
    }

    private func header(_ title: String) -> some View {
        Text(title)
            .font(.system(size: Design.settingsGroupHeader, weight: .semibold))
            .foregroundStyle(.white.opacity(0.92))
    }

    private var divider: some View {
        Color.clear.frame(height: 8)
    }

    private var hairline: some View {
        Rectangle().fill(RexLook.hairline).frame(height: 1)
    }

    private func rowLabel(_ text: String) -> some View {
        Text(text).font(.system(size: Design.settingsRowTitle))
    }

    private func group(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            header(title)
            content()
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RexLook.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: Island

    private var islandSection: some View {
        VStack(alignment: .leading, spacing: Design.spacingM) {
            group("Island Look") {
                VStack(spacing: 0) {
                    HStack {
                        rowLabel("Appearance")
                        Spacer(minLength: 0)
                        GlassSegmentedPicker(options: [
                            (IslandLook.glassy, "Glassy"),
                            (IslandLook.solid, "Solid"),
                            (IslandLook.systemExperimental, "System"),
                        ], selection: $notifications.look,
                           font: .system(size: Design.settingsFootnote, weight: .medium))
                    }
                    .padding(.vertical, 7)
                    hairline
                    HStack {
                        rowLabel("Expand size")
                        Spacer(minLength: 0)
                        GlassSegmentedPicker(options: [
                            (ExpandPreference.default, "Default"),
                            (ExpandPreference.minimal, "Minimal"),
                        ], selection: $notifications.expandPreference,
                           font: .system(size: Design.settingsFootnote, weight: .medium))
                    }
                    .padding(.vertical, 7)
                }
            }
            Text("The look applies to the island and hover panels.")
                .font(.system(size: Design.settingsFootnote))
                .foregroundStyle(.white.opacity(0.55))
        }
    }

    // MARK: Notifications

    private var notificationsSection: some View {
        VStack(alignment: .leading, spacing: Design.spacingM) {
            group("Capture") {
                HStack {
                    Text("Notifications").font(.system(size: Design.settingsRowTitle))
                    Spacer(minLength: 0)
                    GlassToggle(isOn: Binding(
                        get: { notifications.isListening },
                        set: { $0 ? notifications.start() : notifications.stop() }
                    ), label: "Notifications")
                }
                Text(notifications.status)
                    .font(.system(size: Design.settingsFootnote))
                    .foregroundStyle(.white.opacity(Design.textSecondary))
            }
            divider
            group("Test") {
                VStack(spacing: 0) {
                    HStack {
                        rowLabel("Test banner (visual only)")
                        Spacer(minLength: 0)
                        rowButton("Run") { notifications.showTestBanner() }
                    }
                    .padding(.vertical, 7)
                    hairline
                    HStack {
                        rowLabel("Test usage alert")
                        Spacer(minLength: 0)
                        rowButton("Run") { notifications.showTestQuotaAlert() }
                    }
                    .padding(.vertical, 7)
                }
            }
            divider
            group("Permissions") {
                rowButton("Full Disk Access Settings…") { notifications.openPrivacySettings() }
                Text("Pulau reads notification content. Full Disk Access required.")
                    .font(.system(size: Design.settingsFootnote))
                    .foregroundStyle(.white.opacity(0.55))
            }
        }
    }

    // MARK: Agents

    private var agentsSection: some View {
        VStack(alignment: .leading, spacing: Design.spacingM) {
            group("Usage") {
                usageLine("GLM 5h", glm.fiveHourRemainingPercent, glm.hasKey ? nil : "Set GLM API key")
                if glm.hasKey {
                    usageLine("Weekly", glm.weeklyRemainingPercent, nil)
                }
                usageLine("Codex 5h", codex.signInState == .signedIn ? codex.fiveHourRemaining : nil,
                          codex.signInState == .signedIn ? nil : "Sign in to Codex")
                HStack(spacing: Design.spacingL) {
                    if glm.hasKey {
                        rowButton("GLM: refresh") { glm.refreshNow() }
                        rowButton("Set key…") { setGLMKey() }
                        rowButton("Remove key") { glm.removeKey() }
                    } else {
                        rowButton("Set GLM API key…") { setGLMKey() }
                    }
                    if codex.signInState == .signedIn {
                        rowButton("Codex: refresh") { codex.refreshNow() }
                        rowButton("Sign out") { codex.signOut() }
                    } else if codex.signInState == .signingIn {
                        rowButton("Cancel Codex sign-in") { codex.signOut() }
                    } else {
                        rowButton("Sign in to Codex…") { codex.signIn() }
                    }
                }
                if let error = glm.error { Text(error).font(.system(size: Design.settingsFootnote)).foregroundStyle(.white.opacity(0.6)) }
                if let error = codex.error { Text(error).font(.system(size: Design.settingsFootnote)).foregroundStyle(.white.opacity(0.6)) }
            }
            divider
            group("Usage alerts") {
                Text("A liquid circle detaches from the island when a 5h limit crosses a threshold.")
                    .font(.system(size: Design.settingsFootnote))
                    .foregroundStyle(.white.opacity(0.55))
                    .fixedSize(horizontal: false, vertical: true)
                rowButton("Test usage alert") { notifications.showTestQuotaAlert() }
            }
            divider
            group("Working buddy") {
                Text(rex.snapshot.summary)
                    .font(.system(size: Design.settingsFootnote))
                    .foregroundStyle(.white.opacity(0.75))
                    .fixedSize(horizontal: false, vertical: true)
                buddyGroup
            }
            divider
            agentAwakeGroup
        }
    }

    private var buddyGroup: some View {
        let custom = notifications.buddyStore
        return HStack(spacing: Design.spacingM) {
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
            .background(RoundedRectangle(cornerRadius: 8).fill(.white.opacity(0.08)))
            rowButton(custom.usesCustom ? "Change image…" : "Choose image/GIF…") { chooseBuddy() }
            if custom.usesCustom {
                rowButton("Use built-in eyes") { custom.reset() }
            }
            if let name = custom.usesCustom ? custom.assetName : nil {
                Text(name).font(.system(size: Design.settingsFootnote)).foregroundStyle(.white.opacity(0.55)).lineLimit(1)
            }
        }
        .id(buddyEpoch)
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

    private var agentAwakeGroup: some View {
        group("Agent awake") {
            VStack(spacing: 0) {
                HStack {
                    Text("Keep awake while agents work").font(.system(size: Design.settingsRowTitle))
                    Spacer(minLength: 0)
                    GlassToggle(isOn: Binding(
                        get: { notifications.sleepGuard.isEnabled },
                        set: { notifications.sleepGuard.isEnabled = $0 }
                    ), label: "Keep awake while agents work")
                }
                .padding(.vertical, 7)
                hairline
                HStack {
                    Text("Sleep after idle").font(.system(size: Design.settingsRowTitle))
                    Spacer(minLength: 0)
                    GlassSegmentedPicker(options: [(1, "1m"), (2, "2m"), (5, "5m")], selection: Binding(
                        get: { notifications.sleepGuard.idleMinutes },
                        set: { notifications.sleepGuard.idleMinutes = $0 }
                    ), font: .system(size: Design.settingsFootnote, weight: .medium))
                    .disabled(!notifications.sleepGuard.isEnabled)
                }
                .padding(.vertical, 7)
            Text(notifications.sleepGuard.isEnabled
                    ? (notifications.sleepPreventing ? "Keeping Mac awake" : "Sleep allowed")
                    : "Off")
                .font(.system(size: Design.settingsFootnote))
                .foregroundStyle(.white.opacity(Design.textSecondary))
            }
        }
    }

    // MARK: Pi Subagents

    private var piPluginSection: some View {
        VStack(alignment: .leading, spacing: Design.spacingM) {
            group("Plugin") {
                if piPlugin.busy {
                    Text("Updating Pi plugin…").font(.system(size: Design.settingsRowTitle))
                } else if let status = piPlugin.status {
                    if status.source != nil {
                        HStack {
                            Text("Enable Pi Subagents").font(.system(size: Design.settingsRowTitle))
                            Spacer(minLength: 0)
                            GlassToggle(isOn: Binding(
                                get: { piPlugin.status?.enabled ?? false },
                                set: { piPlugin.setEnabled($0) }
                            ), label: "Enable Pi Subagents")
                            .disabled(status.piFiltered || !status.filesAvailable)
                        }
                        if !status.filesAvailable {
                            Text("Plugin files missing; uninstall and reinstall.")
                                .font(.system(size: Design.settingsFootnote)).foregroundStyle(.white.opacity(0.55))
                        } else if status.piFiltered {
                            Text("Managed by pi config; change its filter there.")
                                .font(.system(size: Design.settingsFootnote)).foregroundStyle(.white.opacity(0.55))
                        }
                        rowButton("Uninstall Pi plugin…") { confirmPiPluginRemoval() }
                    } else {
                        rowButton("Install Pi plugin") { piPlugin.install() }
                    }
                }
            }
            divider
            group("Notes") {
                Text("Session /pulau-subagents off still applies. Older Pi sessions may need /reload after subagents finish.")
                    .font(.system(size: Design.settingsFootnote))
                    .foregroundStyle(.white.opacity(0.55))
                    .fixedSize(horizontal: false, vertical: true)
                if let message = piPlugin.message {
                    Text(message).font(.system(size: Design.settingsFootnote)).foregroundStyle(.white.opacity(0.6))
                }
            }
        }
        .onAppear { piPlugin.refresh() }
    }

    private func usageLine(_ label: String, _ percent: Double?, _ fallback: String?) -> some View {
        Group {
            if let percent {
                Text("\(label): \(Int(percent.rounded()))% left").font(.system(size: Design.settingsRowTitle))
            } else {
                Text(fallback ?? "\(label): unavailable")
                    .font(.system(size: Design.settingsRowTitle))
                    .foregroundStyle(.white.opacity(0.6))
            }
        }
    }

    private func rowButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button {
            action()
        } label: {
            Text(title)
                .font(.system(size: Design.settingsFootnote, weight: .medium))
                .foregroundStyle(.white.opacity(0.9))
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background {
                    let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
                    shape.fill(RexLook.buttonBg)
                }
        }
        .buttonStyle(.plain)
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
