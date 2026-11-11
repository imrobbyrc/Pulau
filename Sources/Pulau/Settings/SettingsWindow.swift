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
        case .island: return Color(red: 117 / 255, green: 190 / 255, blue: 133 / 255)
        case .notifications: return Color(red: 255 / 255, green: 147 / 255, blue: 112 / 255)
        case .agents: return Color(red: 106 / 255, green: 171 / 255, blue: 255 / 255)
        case .piSubagents: return Color(red: 193 / 255, green: 110 / 255, blue: 255 / 255)
        }
    }

    var tileBottom: Color {
        switch self {
        case .island: return Color(red: 57 / 255, green: 120 / 255, blue: 69 / 255)
        case .notifications: return Color(red: 255 / 255, green: 56 / 255, blue: 34 / 255)
        case .agents: return Color(red: 65 / 255, green: 106 / 255, blue: 218 / 255)
        case .piSubagents: return Color(red: 143 / 255, green: 53 / 255, blue: 220 / 255)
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
        window.backgroundColor = NSColor(red: 20 / 255, green: 26 / 255, blue: 22 / 255, alpha: 1)
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isMovableByWindowBackground = true
        if !window.styleMask.contains(.fullSizeContentView) {
            window.styleMask.insert(.fullSizeContentView)
        }
        hideTitlebarChrome(window.contentView)
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
            guard window.isVisible else { return }
            hideTitlebarChrome(window.contentView)
        }
        // SwiftUI reapplies its own chrome after launch; re-assert full-size content
        // so the header can sit in the titlebar strip like Rex's window.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            guard window.isVisible else { return }
            if !window.styleMask.contains(.fullSizeContentView) {
                window.styleMask.insert(.fullSizeContentView)
            }
            hideTitlebarChrome(window.contentView)
        }
    }

    /// The titlebar is a sibling of the hosting view. Keep the traffic lights,
    /// but remove its material and stop it intercepting the header's clicks.
    private func hideTitlebarChrome(_ root: NSView?) {
        guard var root else { return }
        while let parent = root.superview { root = parent }
        var stack: [NSView] = [root]
        while let view = stack.popLast() {
            if NSStringFromClass(type(of: view)).contains("TitlebarContainerView") {
                view.setFrameSize(NSSize(width: 80, height: view.frame.height))
            }
            if NSStringFromClass(type(of: view)).contains("TitlebarBackgroundView") {
                view.isHidden = true
                continue
            }
            stack.append(contentsOf: view.subviews)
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
    static let canvas = Color(red: 16 / 255, green: 22 / 255, blue: 18 / 255)
    static let sidebar = Color(red: 20 / 255, green: 26 / 255, blue: 22 / 255)
    static let card = Color(red: 23 / 255, green: 29 / 255, blue: 25 / 255)
    static let field = Color(red: 34 / 255, green: 41 / 255, blue: 36 / 255)
    static let input = Color(red: 37 / 255, green: 43 / 255, blue: 39 / 255)
    static let inputStroke = Color(red: 71 / 255, green: 78 / 255, blue: 72 / 255)
    static let rowSelected = Color(red: 29 / 255, green: 35 / 255, blue: 31 / 255)
    static let hairline = Color(red: 47 / 255, green: 54 / 255, blue: 48 / 255)
    static let buttonBg = Color(red: 36 / 255, green: 43 / 255, blue: 38 / 255)
    static let text = Color(red: 198 / 255, green: 210 / 255, blue: 198 / 255)
    static let secondary = Color(red: 136 / 255, green: 146 / 255, blue: 136 / 255)
    static let title = Color(red: 218 / 255, green: 219 / 255, blue: 218 / 255)
    static let accent = Color(red: 162 / 255, green: 194 / 255, blue: 160 / 255)
    static let thumb = Color(red: 241 / 255, green: 246 / 255, blue: 241 / 255)
    static let danger = Color(red: 201 / 255, green: 122 / 255, blue: 111 / 255)
    static let dangerBg = Color(red: 50 / 255, green: 43 / 255, blue: 38 / 255)
    static let navigation = Color(red: 45 / 255, green: 53 / 255, blue: 48 / 255)
    static let navigationBottom = Color(red: 47 / 255, green: 55 / 255, blue: 49 / 255)
    static let navigationStroke = Color(red: 75 / 255, green: 86 / 255, blue: 79 / 255)
    static let navigationMuted = Color(red: 98 / 255, green: 105 / 255, blue: 100 / 255)
}

// Settings deliberately do not inherit the island's mono-font, glass-white controls.
private struct SettingsToggle: View {
    @Binding var isOn: Bool
    let label: String

    var body: some View {
        Button { isOn.toggle() } label: {
            Capsule()
                .fill(RexLook.thumb)
                .frame(width: 21, height: 13)
                .frame(maxWidth: .infinity, alignment: isOn ? .trailing : .leading)
                .padding(.horizontal, 1.5)
                .frame(width: 36, height: 16)
                .background(isOn ? RexLook.accent : RexLook.hairline, in: Capsule())
                .frame(height: 24)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityValue(isOn ? "On" : "Off")
    }
}

private struct SettingsSegmentedPicker<Option: Hashable>: View {
    let options: [(value: Option, label: String)]
    @Binding var selection: Option

    var body: some View {
        HStack(spacing: 4) {
            ForEach(options, id: \.value) { option in
                Button { selection = option.value } label: {
                    Text(option.label)
                        .font(.system(size: Design.settingsFootnote,
                                      weight: selection == option.value ? .semibold : .regular))
                        .foregroundStyle(RexLook.text)
                        .padding(.horizontal, 10)
                        .frame(height: 24)
                        .background {
                            if selection == option.value {
                                Capsule().fill(RexLook.navigation)
                                    .overlay(Capsule().strokeBorder(RexLook.navigationStroke, lineWidth: 0.5))
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selection == option.value ? [.isSelected] : [])
            }
        }
        .accessibilityElement(children: .contain)
    }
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
                        .font(.system(size: 14))
                        .frame(width: 14, height: 14)
                        .foregroundStyle(RexLook.secondary)
                    TextField("", text: $searchText,
                              prompt: Text("Search Settings").foregroundStyle(RexLook.secondary))
                        .textFieldStyle(.plain)
                        .font(.system(size: Design.settingsSearch))
                        .accessibilityLabel("Search Settings")
                    if !searchText.isEmpty {
                        Button { searchText = "" } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(RexLook.secondary)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Clear search")
                    }
                }
                .padding(.horizontal, 10)
                .frame(height: 28)
                .background(RexLook.field, in: Capsule())
                .padding(.horizontal, 10)
                .padding(.top, 36)

                VStack(spacing: 0) {
                    ForEach(filteredSections) { item in
                        Button { select(item) } label: {
                            HStack(spacing: 8) {
                                KoboyoSettingsIcon(name: item.icon, tint: RexLook.thumb)
                                    .padding(section == item ? 4 : 3)
                                    .frame(width: section == item ? 28 : 20, height: section == item ? 28 : 20)
                                    .background {
                                        RoundedRectangle(cornerRadius: section == item ? 7 : 5, style: .continuous)
                                            .fill(LinearGradient(colors: [item.tint, item.tileBottom],
                                                                 startPoint: .topLeading, endPoint: .bottomTrailing))
                                            .overlay {
                                                RoundedRectangle(cornerRadius: section == item ? 7 : 5, style: .continuous)
                                                    .strokeBorder(.white.opacity(0.18), lineWidth: 0.5)
                                            }
                                    }
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.title)
                                        .font(.system(size: Design.settingsRowTitle, weight: section == item ? .semibold : .regular))
                                        .foregroundStyle(RexLook.text)
                                    if section == item {
                                        Text(sectionSubtitle(item))
                                            .font(.system(size: Design.settingsRowSubtitle))
                                            .foregroundStyle(RexLook.secondary)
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
                        .padding(.horizontal, 10)
                        .padding(.bottom, section == item ? 13 : 0)
                    }
                }
                Spacer(minLength: 0)
            }
            .frame(width: 215)
            .background(RexLook.sidebar.ignoresSafeArea(.container, edges: .top))
            VStack(spacing: 0) {
                HStack(spacing: 16) {
                    HStack(spacing: 0) {
                        Button(action: goBack) {
                            Image(systemName: "chevron.left")
                                .font(.system(size: 14, weight: .medium))
                                .frame(width: 36.5, height: 36)
                                .contentShape(Rectangle())
                        }
                        .disabled(!navigation.canGoBack)
                        .foregroundStyle(navigation.canGoBack ? RexLook.text : RexLook.navigationMuted)
                        Rectangle().fill(RexLook.navigationMuted).frame(width: 1, height: 20)
                        Button(action: goForward) {
                            Image(systemName: "chevron.right")
                                .font(.system(size: 14, weight: .medium))
                                .frame(width: 36.5, height: 36)
                                .contentShape(Rectangle())
                        }
                        .disabled(!navigation.canGoForward)
                        .foregroundStyle(navigation.canGoForward ? RexLook.text : RexLook.navigationMuted)
                    }
                    .buttonStyle(.plain)
                    .background(LinearGradient(colors: [RexLook.navigation, RexLook.navigationBottom],
                                               startPoint: .top, endPoint: .bottom), in: Capsule())
                    .overlay(Capsule().strokeBorder(RexLook.navigationStroke, lineWidth: 0.5))
                    Text(section.title)
                        .font(.system(size: Design.settingsWindowTitle, weight: .bold))
                        .foregroundStyle(RexLook.title)
                    Spacer(minLength: 0)
                }
                .padding(.leading, 8)
                .padding(.trailing, 20)
                .padding(.top, 8)
                ZStack(alignment: .top) {
                    ScrollView {
                        VStack(spacing: 0) {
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
                                    .padding(.top, 20)
                                    .padding(.bottom, 24)
                            }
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
            .background(RexLook.canvas)
            // Real layout, not a visual offset: extend into the titlebar only when
            // AppKit supplies a full-size content view. Otherwise keep the header safe.
            .ignoresSafeArea(.container, edges: .top)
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
        RexLook.sidebar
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
            .foregroundStyle(RexLook.text)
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
                .padding(.leading, 10)
            VStack(alignment: .leading, spacing: 0) {
                content()
            }
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RexLook.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: Island

    private var islandSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            group("Island Look") {
                HStack {
                    rowLabel("Appearance")
                    Spacer(minLength: 0)
                    SettingsSegmentedPicker(options: [
                        (IslandLook.glassy, "Glassy"),
                        (IslandLook.solid, "Solid"),
                        (IslandLook.systemExperimental, "System"),
                    ], selection: $notifications.look)
                }
                .frame(height: 39)
                hairline
                HStack {
                    rowLabel("Expand size")
                    Spacer(minLength: 0)
                    SettingsSegmentedPicker(options: [
                        (ExpandPreference.default, "Default"),
                        (ExpandPreference.minimal, "Minimal"),
                    ], selection: $notifications.expandPreference)
                }
                .frame(height: 39)
            }
            footnote("The look applies to the island and hover panels.")
                .padding(.horizontal, 10)
        }
    }

    // MARK: Notifications

    private var notificationsSection: some View {
        VStack(alignment: .leading, spacing: 28) {
            group("Capture") {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        rowLabel("Notifications")
                        footnote(notifications.status)
                    }
                    Spacer(minLength: 0)
                    SettingsToggle(isOn: Binding(
                        get: { notifications.isListening },
                        set: { $0 ? notifications.start() : notifications.stop() }
                    ), label: "Notifications")
                }
                .frame(minHeight: 46)
            }
            group("Test") {
                HStack {
                    rowLabel("Test banner (visual only)")
                    Spacer(minLength: 0)
                    rowButton("Run") { notifications.showTestBanner() }
                }
                .frame(height: 39)
                hairline
                HStack {
                    rowLabel("Test usage alert")
                    Spacer(minLength: 0)
                    rowButton("Run") { notifications.showTestQuotaAlert() }
                }
                .frame(height: 39)
            }
            group("Permissions") {
                rowButton("Full Disk Access Settings…") { notifications.openPrivacySettings() }
                    .frame(height: 39)
                footnote("Pulau reads notification content. Full Disk Access required.")
                    .padding(.bottom, 10)
            }
        }
    }

    // MARK: Agents

    private var agentsSection: some View {
        VStack(alignment: .leading, spacing: 28) {
            group("Usage") {
                usageLine("GLM 5h", glm.fiveHourRemainingPercent, glm.hasKey ? nil : "Set GLM API key")
                if glm.hasKey {
                    hairline
                    usageLine("Weekly", glm.weeklyRemainingPercent, nil)
                }
                hairline
                usageLine("Codex 5h", codex.signInState == .signedIn ? codex.fiveHourRemaining : nil,
                          codex.signInState == .signedIn ? nil : "Sign in to Codex")
                hairline
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        if glm.hasKey {
                            rowButton("GLM: refresh") { glm.refreshNow() }
                            rowButton("Set key…") { setGLMKey() }
                            rowButton("Remove key", role: .destructive) { glm.removeKey() }
                        } else {
                            rowButton("Set GLM API key…") { setGLMKey() }
                        }
                    }
                    HStack(spacing: 8) {
                        if codex.signInState == .signedIn {
                            rowButton("Codex: refresh") { codex.refreshNow() }
                            rowButton("Sign out") { codex.signOut() }
                        } else if codex.signInState == .signingIn {
                            rowButton("Cancel Codex sign-in") { codex.signOut() }
                        } else {
                            rowButton("Sign in to Codex…") { codex.signIn() }
                        }
                    }
                }
                .padding(.vertical, 10)
                if let error = glm.error { footnote(error).padding(.bottom, 10) }
                if let error = codex.error { footnote(error).padding(.bottom, 10) }
            }
            group("Usage alerts") {
                footnote("A liquid circle detaches from the island when a 5h limit crosses a threshold.")
                    .padding(.top, 10)
                rowButton("Test usage alert") { notifications.showTestQuotaAlert() }
                    .frame(height: 39)
            }
            group("Working buddy") {
                footnote(rex.snapshot.summary).padding(.top, 10)
                buddyGroup
            }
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
            .frame(width: 32, height: 32)
            .background(RexLook.input, in: RoundedRectangle(cornerRadius: 8))
            rowButton(custom.usesCustom ? "Change image…" : "Choose image/GIF…") { chooseBuddy() }
            if custom.usesCustom {
                rowButton("Use built-in eyes") { custom.reset() }
            }
            if let name = custom.usesCustom ? custom.assetName : nil {
                Text(name).font(.system(size: Design.settingsFootnote)).foregroundStyle(RexLook.secondary).lineLimit(1)
            }
        }
        .frame(minHeight: 56)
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
            HStack {
                rowLabel("Keep awake while agents work")
                Spacer(minLength: 0)
                SettingsToggle(isOn: Binding(
                    get: { notifications.sleepGuard.isEnabled },
                    set: { notifications.sleepGuard.isEnabled = $0 }
                ), label: "Keep awake while agents work")
            }
            .frame(height: 39)
            hairline
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    rowLabel("Sleep after idle")
                    footnote(notifications.sleepGuard.isEnabled
                             ? (notifications.sleepPreventing ? "Keeping Mac awake" : "Sleep allowed")
                             : "Off")
                }
                Spacer(minLength: 0)
                SettingsSegmentedPicker(options: [(1, "1m"), (2, "2m"), (5, "5m")], selection: Binding(
                    get: { notifications.sleepGuard.idleMinutes },
                    set: { notifications.sleepGuard.idleMinutes = $0 }
                ))
                .disabled(!notifications.sleepGuard.isEnabled)
            }
            .frame(minHeight: 46)
        }
    }

    // MARK: Pi Subagents

    private var piPluginSection: some View {
        VStack(alignment: .leading, spacing: 28) {
            group("Plugin") {
                if piPlugin.busy {
                    rowLabel("Updating Pi plugin…").frame(height: 39)
                } else if let status = piPlugin.status {
                    if status.source != nil {
                        HStack {
                            rowLabel("Enable Pi Subagents")
                            Spacer(minLength: 0)
                            SettingsToggle(isOn: Binding(
                                get: { piPlugin.status?.enabled ?? false },
                                set: { piPlugin.setEnabled($0) }
                            ), label: "Enable Pi Subagents")
                            .disabled(status.piFiltered || !status.filesAvailable)
                        }
                        .frame(height: 39)
                        if !status.filesAvailable {
                            footnote("Plugin files missing; uninstall and reinstall.").padding(.bottom, 10)
                        } else if status.piFiltered {
                            footnote("Managed by pi config; change its filter there.").padding(.bottom, 10)
                        }
                        hairline
                        rowButton("Uninstall Pi plugin…", role: .destructive) { confirmPiPluginRemoval() }
                            .frame(height: 39)
                    } else {
                        rowButton("Install Pi plugin") { piPlugin.install() }.frame(height: 39)
                    }
                }
            }
            group("Notes") {
                footnote("Session /pulau-subagents off still applies. Older Pi sessions may need /reload after subagents finish.")
                    .padding(.vertical, 10)
                if let message = piPlugin.message {
                    footnote(message).padding(.bottom, 10)
                }
            }
        }
        .onAppear { piPlugin.refresh() }
    }

    private func usageLine(_ label: String, _ percent: Double?, _ fallback: String?) -> some View {
        Group {
            if let percent {
                rowLabel("\(label): \(Int(percent.rounded()))% left")
            } else {
                rowLabel(fallback ?? "\(label): unavailable")
                    .foregroundStyle(RexLook.secondary)
            }
        }
        .frame(minHeight: 39, alignment: .leading)
    }

    private func footnote(_ text: String) -> some View {
        Text(text)
            .font(.system(size: Design.settingsFootnote))
            .foregroundStyle(RexLook.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func rowButton(_ title: String, role: ButtonRole? = nil, action: @escaping () -> Void) -> some View {
        Button(role: role, action: action) {
            Text(title)
                .font(.system(size: Design.settingsRowTitle))
                .foregroundStyle(role == .destructive ? RexLook.danger : RexLook.text)
                .padding(.horizontal, 10)
                .frame(height: 24)
                .background(role == .destructive ? RexLook.dangerBg : RexLook.buttonBg, in: Capsule())
                .contentShape(Capsule())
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
