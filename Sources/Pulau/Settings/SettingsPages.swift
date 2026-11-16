import SwiftUI
import AppKit

// MARK: - General page (verbatim from Fast/SettingsCorePages.swift:11, stubs for Updater/Links)

struct GeneralPage: View {
    @ObservedObject var browser: Browser
    @ObservedObject var prefs: Preferences
    @ObservedObject var model: SettingsModel
    let bringing: Bringing
    @Binding var isDefault: Bool
    @ObservedObject var updater = Updater.shared
    @AppStorage(Updater.nightlyKey, store: Store.settings) private var nightly = false
    @AppStorage(Updater.Away.automaticKey, store: Store.settings) private var automatic = true

    var body: some View {
        Section {
            SettingsRow("Nightly builds", detail: "Install new builds before Stable.") {
                Toggle("Nightly builds", isOn: $nightly)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
            }
        }
    }

    private func makeDefault() {
        Links.becomeDefault { worked in
            isDefault = Links.isDefault
            if worked {
                browser.announce("Pulau is now your default browser", mark: "checkmark", on: SettingsWindow.shared.toaster)
            }
        }
    }

    private var versionTitle: String {
        "Pulau \(Updater.version)"
    }

    private var versionDetail: String {
        switch updater.stage {
        case .none:
            if updater.checking { return "Checking for updates…" }
            if let lastChecked = updater.lastChecked {
                return "Last checked \(lastChecked.formatted(date: .abbreviated, time: .shortened))"
            }
            return "Up to date"
        case .fetching:
            return "Downloading update…"
        case .ready:
            return "Ready to install"
        case .offered:
            return "Update available"
        }
    }

    @ViewBuilder private var versionControl: some View {
        switch updater.stage {
        case .none:
            Button(updater.checking ? "Checking…" : "Check Now") {
                updater.check()
            }
            .settingsButton()
            .disabled(updater.checking)
        case .fetching:
            ProgressView()
                .controlSize(.small)
        case .ready:
            Button("Restart") {
                updater.relaunch()
            }
            .settingsButton(.primary)
        case .offered:
            Button("Download") {
                updater.installStable()
            }
            .settingsButton()
        }
    }
}

// MARK: - Open at login (verbatim from Fast/OpenAtLogin.swift:113, stubbed backend)

struct OpenAtLoginRow: View {
    var body: some View {
        SettingsRow("Open at Login", detail: OpenAtLogin.detail) {
            if OpenAtLogin.waiting {
                Button("Login Items…") {
                    OpenAtLogin.openLoginItems()
                }
                .settingsButton()
            }
            Toggle("Open at Login", isOn: Binding(
                get: { OpenAtLogin.on || OpenAtLogin.waiting },
                set: { OpenAtLogin.set($0) }
            ))
            .labelsHidden()
            .toggleStyle(.switch)
            .controlSize(.small)
        }
        .onAppear {
            OpenAtLogin.read()
        }
    }
}

// MARK: - Reachable (verbatim from SettingsCorePages.swift:398)

struct ReachableRow: View {
    @ObservedObject var reach = AssistantReach.shared

    var body: some View {
        SettingsRow("Keep Mac Awake", detail: "While plugged in, so tasks keep running.") {
            Toggle("Keep Mac Awake", isOn: $reach.on)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
        }
    }
}

// MARK: - General steps (verbatim from Fast/GeneralSteps.swift, Bringing stubbed done)

struct GeneralSteps: View {
    var browser: Browser
    var bringing: Bringing
    var model: SettingsModel
    @Binding var isDefault: Bool
    var makeDefault: () -> Void
    @ObservedObject var links = DefaultBrowser.shared
    @State private var refused: String?

    var body: some View {
        Group {
            if !isDefault || Self.offersBring(bringing) {
                Section {
                    HStack(alignment: .top, spacing: 16) {
                        if !isDefault {
                            defaultStep
                        }
                        if !isDefault && Self.offersBring(bringing) {
                            Divider()
                        }
                        if Self.offersBring(bringing) {
                            bringStep
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
        }
        .onAppear {
            if !Bringing.everBrought {
                bringing.load()
            }
        }
    }

    static func offersBring(_ bringing: Bringing) -> Bool {
        !Bringing.everBrought && bringing.loaded && bringing.chosen != nil && !(bringing.state == .done)
    }

    @ViewBuilder private var defaultStep: some View {
        let current = links.app
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Group {
                    if let icon = current?.icon {
                        Image(nsImage: icon)
                            .resizable()
                    } else {
                        Color.clear
                    }
                }
                .frame(width: 20, height: 20)
                Symbol("arrow.right", size: 10, weight: .semibold)
                    .foregroundStyle(.tertiary)
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 20, height: 20)
            }
            Text("Open links in Pulau")
                .font(.system(size: 13, weight: .semibold))
            Text(current.map { "Links from Mail, Slack and other apps open here, not in \($0.name)." } ?? "Links from Mail, Slack and other apps open here.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button("Make Default", action: makeDefault)
                .settingsButton(.primary)
                .padding(.top, 2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .settingsAnchor("default-browser")
    }

    @ViewBuilder private var bringStep: some View {
        let name = bringing.chosen?.name ?? "another browser"
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 4) {
                ForEach(bringing.sources.prefix(3), id: \.id) { source in
                    if let icon = bringing.icons[source.id] {
                        Image(nsImage: icon)
                            .resizable()
                            .frame(width: 20, height: 20)
                    }
                }
            }
            Text(bringing.busy ? "Bringing in from \(name)…" : "Bring in from \(name)")
                .font(.system(size: 13, weight: .semibold))
            Text(bringDetail)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                if bringing.busy || bringing.asking {
                    ProgressView()
                        .controlSize(.small)
                } else {
                    Button(failed ? "Try Again" : "Bring In") {
                        refused = nil
                        bringing.bring(into: browser) { answer in
                            if case .failed(let words) = answer {
                                refused = words
                                return false
                            }
                            return true
                        }
                    }
                    .settingsButton()
                }
                Button("Other Browsers…") {
                    model.go(.bringIn)
                }
                .buttonStyle(.yab(.quiet))
            }
            .padding(.top, 2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var failed: Bool {
        refused != nil || bringing.state == .failed("")
    }

    private var bringDetail: String {
        if let refused {
            return refused
        }
        if case .failed(let words) = bringing.state {
            return words
        }
        if bringing.busy {
            return "Passwords, cards, tabs and sign-ins are coming over. It all stays on this Mac."
        }
        var parts: [String] = []
        if let counts = bringing.current {
            if let passwords = counts.passwords {
                parts.append("\(passwords) passwords")
            }
            if let cards = counts.cards {
                parts.append(cards == 1 ? "1 card" : "\(cards) cards")
            }
            if let bookmarks = counts.bookmarks {
                parts.append("\(bookmarks) bookmarks")
            }
        }
        let what = parts.isEmpty
            ? "Its tabs, passwords, bookmarks and sign-ins"
            : parts.joined(separator: ", ") + ", its tabs and sign-ins"
        return what + ". It all stays on this Mac."
    }
}

// MARK: - Bring-in foot (verbatim from SettingsCorePages.swift:1149)

struct BringInFoot: View {
    var bringing: Bringing
    var model: SettingsModel

    var body: some View {
        if !GeneralSteps.offersBring(bringing), bringing.loaded || Bringing.everBrought {
            Section {
                FeatureRow(.bringIn, title: "Bring in from another browser", detail: "Tabs, passwords, cards, bookmarks, history and extensions.", model: model)
                    .settingsAnchor("bring-in")
            }
        }
    }
}

// MARK: - Engine rows (verbatim from Fast/SettingsEngine.swift:7)

struct EngineGeneralRows: View {
    @ObservedObject var engine = EngineRulesModel.shared
    @ObservedObject var model: SettingsModel

    var body: some View {
        if EngineRules.available {
            SettingsRow("Default engine") {
                DropMenu(
                    "Default engine",
                    options: EngineDefault.offered.map { DropOption(title: $0.title, value: $0, picture: $0.mark) },
                    selection: Binding(
                        get: { engine.standard },
                        set: { EngineRules.choose($0) }
                    ),
                    inset: TableCell.inset,
                    small: NSSize(width: 14, height: 14),
                    trailing: true,
                    link: DropLink(title: SettingsPage.engine.title) {
                        model.go(.engine)
                    }
                )
                .frame(width: TableCell.column, alignment: .trailing)
            }
            .settingsAnchor("engine-default")
        }
    }
}

// MARK: - Shortcut row (verbatim from Fast/ShortcutSettings.swift:236, recorder stubbed as pill)

struct ShortcutActionRow: View {
    let does: String
    let action: Shortcut.Action
    @ObservedObject var slot: KeySlot
    var pill: Bool = false

    var body: some View {
        HStack(spacing: pill ? 6 : 12) {
            Group {
                if action == .showYab {
                    GlobalKeyWords(does: does, key: ShowYab.globalKey)
                } else {
                    Text(does)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            ShortcutRecorder(
                current: slot.keys,
                clash: { Keymap.shared.clash($0, for: action) },
                save: { Keymap.shared.set($0, for: action) },
                allowPlain: false,
                lit: slot.pointed,
                listen: slot.asked,
                heard: { slot.asked = false },
                pill: pill
            )

            if pill && !slot.isDefault {
                Button {
                    Keymap.shared.reset(action)
                } label: {
                    Symbol("arrow.counterclockwise", size: 11, weight: .semibold)
                }
                .buttonStyle(.yab(.secondary, .small, icon: .square))
                .keyTip("Reset to Default")
            }
        }
        .contentShape(Rectangle())
        .contextMenu {
            Button("Reset to Default") {
                Keymap.shared.reset(action)
            }
            .disabled(slot.isDefault)
            Button("Remove") {
                Keymap.shared.set(nil, for: action)
            }
            .disabled(slot.keys == nil)
        }
    }
}

@MainActor
final class ShowYab {
    static let globalKey = GlobalKey()
}

// MARK: - Placeholder for pages whose features Pulau doesn't have

struct PlaceholderPage: View {
    let page: SettingsPage
    var prefs: Preferences

    var body: some View {
        Section {
            PageHero(page: page)
        }
    }
}
