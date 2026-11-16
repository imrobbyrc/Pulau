import SwiftUI
import AppKit
import Combine
import QuartzCore

// MARK: - Design stubs (from YabDesign, kept to the interfaces the settings use)

enum Radius {
    static let window: CGFloat = 18
    static let surface: CGFloat = 10
    static let floating: CGFloat = 14
    static let control: CGFloat = 8
    static let small: CGFloat = 5
    static let box: CGFloat = 26
}

enum Palette {
    static var muted: Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                ? NSColor.white.withAlphaComponent(0.82)
                : NSColor.white.withAlphaComponent(0.28)
        })
    }
}

enum SettingsMotion {
    static let glide = Animation.spring(response: 0.34, dampingFraction: 0.82)
    static let settle = Animation.spring(response: 0.30, dampingFraction: 0.86)
    static let quick = Animation.easeOut(duration: 0.14)
    static let arrive = Animation.timingCurve(0.2, 0.8, 0.2, 1, duration: 0.22)
}

enum Omnibox {
    static let tile: CGFloat = 22
}

enum TableCell {
    static let inset: CGFloat = 6
    static let height: CGFloat = 24
    static let column: CGFloat = 144
}

enum SideBar {
    static let row: CGFloat = 28
    static let footHeight: CGFloat = 34
}

/// No key-drawing table: every mark falls back to its letter.
enum KeyArt {
    static let paths: [Character: String] = [:]
    static func image(_ mark: Character) -> NSImage? { nil }
}

// MARK: - Key glyphs (verbatim from YabDesign/KeyGlyphs.swift, sans Ink tint tables)

struct KeyGlyphs: View {
    var keys: String
    var size: CGFloat = 13
    var tint: Color? = Palette.muted
    var rest: Double = 1

    static func side(_ size: CGFloat) -> CGFloat {
        (size * 12 / 11.5).rounded()
    }

    static func capHeight(_ size: CGFloat) -> CGFloat {
        NSFont.systemFont(ofSize: size * 12 / 11).capHeight
    }

    var runs: [(mark: Character?, text: String)] {
        var runs: [(mark: Character?, text: String)] = []
        for key in keys {
            if KeyArt.paths[key] != nil {
                runs.append((key, ""))
            } else {
                var letters = String(key)
                if letters == "⏎" { letters = "↩" }
                if runs.isEmpty || runs.last!.mark != nil {
                    runs.append((nil, letters))
                } else {
                    runs[runs.count - 1].text += letters
                }
            }
        }
        return runs
    }

    var body: some View {
        HStack(spacing: (2 * size / 11.5).rounded(.down)) {
            ForEach(runs.indices, id: \.self) { index in
                let run = runs[index]
                if let mark = run.mark, let art = KeyArt.image(mark) {
                    Image(nsImage: art)
                        .interpolation(.high)
                        .renderingMode(.template)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(width: Self.side(size), height: Self.side(size))
                        .modifier(Ink(tint: tint))
                } else {
                    Text(verbatim: run.mark.map(String.init) ?? run.text)
                        .font(.system(size: size, weight: .medium))
                        .modifier(Plate(size: size, square: run.mark != nil || run.text.count == 1))
                        .modifier(Ink(tint: tint))
                }
            }
        }
        .opacity(rest)
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(keys)
    }

    struct Plate: ViewModifier {
        @Environment(\.keyPlate) private var button
        let size: CGFloat
        let square: Bool

        func body(content: Content) -> some View {
            let height = button?.height ?? (size * 1.45).rounded()
            content
                .padding(.horizontal, square ? 0 : button == nil
                    ? (size * 0.28).rounded()
                    : ((height - KeyGlyphs.side(size)) / 2).rounded())
                .frame(minWidth: height, maxWidth: square ? height : nil, minHeight: height)
                .background(
                    RoundedRectangle(cornerRadius: button?.corner ?? Radius.small, style: .continuous)
                        .fill(.quaternary)
                )
        }
    }

    struct Ink: ViewModifier {
        let tint: Color?

        func body(content: Content) -> some View {
            if let tint {
                content.foregroundStyle(tint)
            } else {
                content
            }
        }
    }
}

struct KeyPlate {
    let height: CGFloat
    let pull: CGFloat
    var lead: CGFloat = 0
    var corner: CGFloat = Radius.small

    init(height: CGFloat, pull: CGFloat, lead: CGFloat = 0, corner: CGFloat = Radius.small) {
        self.height = height
        self.pull = pull
        self.lead = lead
        self.corner = corner
    }
}

private struct KeyPlateKey: EnvironmentKey {
    static let defaultValue: KeyPlate? = nil
}

extension EnvironmentValues {
    var keyPlate: KeyPlate? {
        get { self[KeyPlateKey.self] }
        set { self[KeyPlateKey.self] = newValue }
    }
}

extension View {
    func keyPlate(_ button: KeyPlate?) -> some View {
        environment(\.keyPlate, button)
    }
}

// MARK: - Wording (verbatim from Fast/Query.swift:1125)

enum Wording {
    static func split(_ text: String) -> [Substring] {
        text.split { !$0.isLetter && !$0.isNumber }
    }

    struct Prepared {
        let name: String
        let named: [Substring]
        let all: [Substring]

        init(title: String, words: String) {
            name = title.lowercased()
            named = Wording.split(name)
            all = named + Wording.split(words.lowercased())
        }

        func score(_ needle: String) -> Double? {
            let query = needle.trimmingCharacters(in: .whitespaces).lowercased()
            guard query.count >= 2 else { return nil }
            if name.hasPrefix(query) { return 3 }
            let tokens = query.split(separator: " ")
            if !tokens.isEmpty && tokens.allSatisfy({ token in named.contains { $0.hasPrefix(token) } }) {
                return 2.5
            }
            if !tokens.isEmpty && tokens.allSatisfy({ token in all.contains { $0.hasPrefix(token) } }) {
                return 1
            }
            return nil
        }
    }
}

// MARK: - Hotkeys (stub of Fast/Keymap.swift)

struct Hotkey: Hashable {
    let key: String
    let flags: NSEvent.ModifierFlags
    var display: String {
        var out = ""
        if flags.contains(.control) { out += "\u{2303}" }
        if flags.contains(.option) { out += "\u{2325}" }
        if flags.contains(.shift) { out += "\u{21E7}" }
        if flags.contains(.command) { out += "\u{2318}" }
        out += key.uppercased()
        return out
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(key)
        hasher.combine(flags.rawValue)
    }

    static func == (lhs: Hotkey, rhs: Hotkey) -> Bool {
        lhs.key == rhs.key && lhs.flags == rhs.flags
    }

    init(_ key: String, _ flags: NSEvent.ModifierFlags) {
        self.key = key.lowercased()
        self.flags = flags.intersection(Self.carried)
    }

    static let carried: NSEvent.ModifierFlags = [.control, .option, .shift, .command]

    var text: String {
        var marks = ""
        if flags.contains(.control) { marks += "⌃" }
        if flags.contains(.option) { marks += "⌥" }
        if flags.contains(.shift) { marks += "⇧" }
        if flags.contains(.command) { marks += "⌘" }
        return marks + key.uppercased()
    }

    static func typed(_ text: String) -> String? {
        typedHotkey(text)?.display
    }

    static func typedHotkey(_ text: String) -> Hotkey? {
        let symbols: [Character: NSEvent.ModifierFlags] = [
            "⌃": .control, "⌥": .option, "⇧": .shift, "⌘": .command,
        ]
        let words: [String: NSEvent.ModifierFlags] = [
            "cmd": .command, "command": .command,
            "opt": .option, "option": .option, "alt": .option,
            "ctrl": .control, "control": .control,
            "shift": .shift,
        ]
        var flags: NSEvent.ModifierFlags = []
        var parts = text.lowercased()
            .split(whereSeparator: { $0 == " " || $0 == "+" })
            .map(String.init)
        while let first = parts.first {
            if let symbol = first.last, let flag = symbols[symbol] {
                flags.insert(flag)
                var remainder = first; remainder.removeLast()
                if !remainder.isEmpty { parts[0] = remainder; break }
                parts.removeFirst()
            } else if let flag = words[first] {
                flags.insert(flag)
                parts.removeFirst()
            } else {
                break
            }
        }
        guard let last = parts.last else { return nil }
        let key = last.count == 1 ? last : last
        guard !flags.isEmpty, parts.count > 1 || key.count == 1 else { return nil }
        return Hotkey(key, flags)
    }

    static func isWhole(_ text: String) -> Bool {
        let symbols = "⌃⌥⇧⌘"
        if let last = text.last, symbols.contains(last) { return false }
        return true
    }
}

@MainActor
final class KeySlot: ObservableObject {
    @Published var keys: Hotkey?
    @Published var isDefault = true
    @Published var asked = false
    @Published var pointed = false

    init(keys: Hotkey?, isDefault: Bool = true) {
        self.keys = keys
        self.isDefault = isDefault
    }
}

enum Shortcut {
    enum Action: String, CaseIterable {
        case showYab
    }

    static let items: [(action: Action, does: String)] = [
        (action: .showYab, does: "Show Yab"),
    ]
}

enum AgentPlan: CaseIterable {
    static let all: [AgentPlan] = [.standard]

    case standard

    var name: String {
        switch self {
        case .standard: return "Assistant"
        }
    }
}

enum AgentSetupModel {
    static func list(_ names: [String]) -> String {
        names.joined(separator: ", ")
    }
}

final class ShortcutFilter {
    final class Selection {
        func clear() {}
    }
}

final class EngineSearch: ObservableObject {
    @Published var words: String = ""
}

@MainActor
final class GlobalKey: ObservableObject {
    enum State {
        case heard, off, taken
    }

    @Published var state: State = .heard
}

struct GlobalKeyWords: View {
    let does: String
    @ObservedObject var key: GlobalKey
    var off: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(does)
                .lineLimit(1)
            if let note = Self.note(key.state, off: off) {
                Text(note)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
    }

    static func note(_ state: GlobalKey.State, off: String?) -> String? {
        switch state {
        case .heard: return nil
        case .off: return off
        case .taken: return "Hotkey used by another app. Close that app or choose another hotkey."
        }
    }
}

/// Static shortcut pill: no recording, shows the saved keys.
struct ShortcutRecorder: View {
    let current: Hotkey?
    let clash: (Hotkey?) -> Hotkey?
    let save: (Hotkey?) -> Void
    let allowPlain: Bool
    let lit: Bool
    let listen: Bool
    let heard: (() -> Void)?
    var pill: Bool = false

    var body: some View {
        Group {
            if let current {
                KeyGlyphs(keys: current.text, size: pill ? 12 : 13)
            } else {
                Text("Record Shortcut")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
            }
        }
    }
}

@MainActor
final class Keymap {
    static let shared = Keymap()

    private let showYabSlot = KeySlot(keys: Hotkey("p", [.command, .option]))

    var index: [SettingsItem] {
        [SettingsItem(id: "key:showYab", page: .shortcuts, title: "Show Yab", words: "bring global shortcut hotkey open")]
    }

    func slot(_ action: Shortcut.Action) -> KeySlot { showYabSlot }

    enum Identifier {
        case closeTab, find
    }

    func matches(_ event: NSEvent, _ identifier: Identifier) -> Bool {
        guard let characters = event.charactersIgnoringModifiers?.lowercased() else { return false }
        let command = event.modifierFlags.contains(.command)
        switch identifier {
        case .closeTab: return command && characters == "w"
        case .find: return command && characters == "f"
        }
    }

    func clash(_ hotkey: Hotkey?, for action: Shortcut.Action) -> Hotkey? { nil }
    func set(_ hotkey: Hotkey?, for action: Shortcut.Action) {}
    func reset(_ action: Shortcut.Action) {}
}

// MARK: - Toast

@MainActor
final class Toaster: ObservableObject {
    @Published private(set) var shown = false
    @Published private(set) var words = "Link copied"
    @Published private(set) var mark: String?
    @Published private(set) var keys: [String] = []
    @Published private(set) var undo: (() -> Void)?
    private var work: DispatchWorkItem?

    func pop(_ words: String = "Link copied", mark: String? = nil, keys: [String] = [], undo: (() -> Void)? = nil) {
        self.words = words
        self.mark = mark
        self.keys = keys
        self.undo = undo
        withAnimation(SettingsMotion.arrive) { shown = true }
        work?.cancel()
        let item = DispatchWorkItem { [weak self] in
            withAnimation(SettingsMotion.quick) { self?.shown = false }
        }
        work = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6, execute: item)
    }

    func undone() {
        undo?()
        withAnimation(SettingsMotion.quick) { shown = false }
    }
}

struct NoticePlate: View {
    let words: String
    let mark: String?
    var keys: [String] = []
    var undo: (() -> Void)? = nil

    var body: some View {
        HStack(spacing: 8) {
            Symbol(mark ?? "link", size: 12, weight: .medium)
                .foregroundStyle(.secondary)
            Text(words)
                .font(.system(size: 13))
                .lineLimit(1)
                .truncationMode(.middle)
            if !keys.isEmpty {
                KeyGlyphs(keys: keys.joined(), size: 12)
            }
            if let undo {
                Button("Undo", action: undo)
                    .buttonStyle(.plain)
                    .font(.system(size: 13, weight: .medium))
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

// MARK: - Cards + veil

@MainActor
final class SettingsCards {
    static let shared = SettingsCards()
    var up: Bool { false }
    func attach(to window: NSWindow, browser: Browser) {}
    func place() {}
    func refresh() {}
    func parentClosed() {}
}

struct SettingsVeil: View {
    var body: some View {
        Color.clear
            .contentShape(Rectangle())
            .allowsHitTesting(false)
    }
}

// MARK: - Drop menu

struct DropOption<Value: Hashable> {
    let title: String
    let value: Value
    var picture: NSImage? = nil
    var note: String? = nil
}

struct DropLink {
    let title: String
    let go: () -> Void

    init(title: String, go: @escaping () -> Void) {
        self.title = title
        self.go = go
    }
}

struct DropMenu<Value: Hashable>: View {
    let title: String
    let options: [DropOption<Value>]
    @Binding var selection: Value
    var inset: CGFloat = 8
    var small: NSSize? = nil
    var divideBefore: Value? = nil
    var trailing: Bool = false
    var link: DropLink? = nil

    init(
        _ title: String,
        options: [(String, Value)],
        selection: Binding<Value>,
        inset: CGFloat = 8,
        divideBefore: Value? = nil,
        trailing: Bool = false,
        link: DropLink? = nil
    ) {
        self.init(
            title,
            options: options.map { DropOption(title: $0.0, value: $0.1) },
            selection: selection,
            inset: inset,
            divideBefore: divideBefore,
            trailing: trailing,
            link: link
        )
    }

    init(
        _ title: String,
        options: [DropOption<Value>],
        selection: Binding<Value>,
        inset: CGFloat = 8,
        small: NSSize? = nil,
        divideBefore: Value? = nil,
        trailing: Bool = false,
        link: DropLink? = nil
    ) {
        self.title = title
        self.options = options
        self._selection = selection
        self.inset = inset
        self.small = small
        self.divideBefore = divideBefore
        self.trailing = trailing
        self.link = link
    }

    var body: some View {
        Menu {
            ForEach(options.indices, id: \.self) { index in
                let option = options[index]
                if let divideBefore, option.value == divideBefore {
                    Divider()
                }
                Button {
                    selection = option.value
                } label: {
                    if option.value == selection {
                        Label(option.title, systemImage: "checkmark")
                    } else {
                        Text(option.title)
                    }
                }
            }
            if let link {
                Divider()
                Button {
                    link.go()
                } label: {
                    HStack {
                        Text(link.title)
                        Spacer()
                        Image(systemName: "chevron.right")
                    }
                }
            }
        } label: {
            HStack(spacing: 6) {
                Text(options.first { $0.value == selection }?.title ?? title)
                    .font(.system(size: 13))
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
    }
}

// MARK: - Grain (noise tile)

enum Grain {
    static let standard: Double = 0.35

    static func opacity(_ amount: Double) -> Double {
        min(1, max(0, amount)) * 0.2
    }

    static let tile: NSImage = {
        let side = 32
        let image = NSImage(size: NSSize(width: side, height: side))
        image.lockFocus()
        guard let context = NSGraphicsContext.current?.cgContext else {
            image.unlockFocus()
            return image
        }
        context.setFillColor(NSColor.black.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: side, height: side))
        for _ in 0..<(side * side / 4) {
            let x = CGFloat.random(in: 0..<CGFloat(side))
            let y = CGFloat.random(in: 0..<CGFloat(side))
            context.setFillColor(NSColor.white.withAlphaComponent(.random(in: 0..<0.5)).cgColor)
            context.fill(CGRect(x: x, y: y, width: 1, height: 1))
        }
        image.unlockFocus()
        return image
    }()
}

// MARK: - Column edges (verbatim from Fast/ColumnEdges.swift)

@MainActor
final class ColumnEnds: ObservableObject {
    struct Depth: Equatable {
        var above: CGFloat = 0
        var below: CGFloat = 0
    }

    @Published var depth = Depth()

    static let fall: CGFloat = 24
    static let shown: CGFloat = 0.45
    static let blur: CGFloat = 4
    static let pinsBlur: CGFloat = 12
    static let footFall: CGFloat = 24
    static let footShown: CGFloat = 0
    static let footBlur: CGFloat = 5
}

struct ColumnFade: View {
    @ObservedObject var ends: ColumnEnds
    var top: CGFloat
    var foot: Bool
    var footRoom: CGFloat = SideBar.footHeight

    var body: some View {
        let fall = ColumnEnds.fall
        let drop = foot ? ColumnEnds.footFall : 0
        let beyond = 2 * SideBar.row
        VStack(spacing: 0) {
            Color.black.frame(height: beyond)
            LinearGradient(colors: stops(ends.depth.above, under: top / (top + fall)), startPoint: .top, endPoint: .bottom)
                .frame(height: top + fall)
            Color.black
            if foot {
                LinearGradient(colors: stops(ends.depth.below, under: footRoom / (footRoom + drop), shown: ColumnEnds.footShown), startPoint: .bottom, endPoint: .top)
                    .frame(height: footRoom + drop)
                Color.black.frame(height: beyond)
            }
        }
        .padding(.vertical, -beyond)
    }

    private func stops(_ depth: CGFloat, under: CGFloat, shown: CGFloat = 0.45) -> [Color] {
        func smooth(_ t: CGFloat) -> CGFloat { t * t * (3 - 2 * t) }
        let low = 1 - depth * (1 - shown)
        var colors: [Color] = [.black.opacity(low)]
        for step in 0...8 {
            let t = CGFloat(step) / 8
            colors.append(.black.opacity(low + (1 - low) * smooth(t)))
        }
        return colors
    }
}

struct ColumnBlur: View {
    @ObservedObject var ends: ColumnEnds
    var top: CGFloat
    var foot: Bool
    var grain: Double = Grain.opacity(Grain.standard)
    var radius: CGFloat?
    var footRoom: CGFloat = SideBar.footHeight

    var body: some View {
        let fall = ColumnEnds.fall
        let drop = foot ? ColumnEnds.footFall : 0
        ZStack {
            VStack(spacing: 0) {
                EdgeBlur(edge: .top, under: top / (top + fall), radius: radius ?? ColumnEnds.blur)
                    .opacity(ends.depth.above)
                Spacer(minLength: 0)
                if foot {
                    EdgeBlur(edge: .bottom, under: footRoom / (footRoom + drop), radius: ColumnEnds.footBlur)
                        .opacity(ends.depth.below)
                }
            }
            .allowsHitTesting(false)
            if grain > 0 {
                Image(nsImage: Grain.tile)
                    .resizable()
                    .mask(
                        LinearGradient(
                            colors: [.black.opacity(1), .black.opacity(0)],
                            startPoint: .top,
                            endPoint: .bottom
                        ).opacity(Grain.opacity(grain))
                    )
                    .allowsHitTesting(false)
            }
        }
    }
}

struct EdgeBlur: NSViewRepresentable {
    enum Edge { case top, bottom }

    let edge: Edge
    let under: CGFloat
    let radius: CGFloat

    #if canImport(AppKit)
    func makeNSView(context: Context) -> EdgeBlurView {
        let view = EdgeBlurView()
        view.edge = edge
        view.under = under
        view.radius = radius
        return view
    }

    func updateNSView(_ view: EdgeBlurView, context: Context) {
        view.edge = edge
        view.under = under
        view.radius = radius
    }
    #endif
}

final class EdgeBlurView: NSView {
    static let backdropClass = NSClassFromString("CABackdropLayer") as? CALayer.Type

    var edge: EdgeBlur.Edge = .top { didSet { layoutGradient() } }
    var under: CGFloat = 1 { didSet { layoutGradient() } }
    var radius: CGFloat = 4 {
        didSet { layer?.setValue(radius, forKeyPath: "filters.gaussianBlur.inputRadius") }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        wantsLayer = true
        if layer == nil {
            layer = Self.backdropClass?.init()
        }
        guard let backdrop = layer else { return }
        if backdrop.filters == nil, let filter = Self.gaussianBlurFilter() {
            backdrop.setValue([filter], forKey: "filters")
        }
        backdrop.setValue(radius, forKeyPath: "filters.gaussianBlur.inputRadius")
        let fade = CAGradientLayer()
        backdrop.mask = fade
        layoutGradient()
    }

    override func layout() {
        super.layout()
        layoutGradient()
    }

    private static func gaussianBlurFilter() -> NSObject? {
        guard let filterClass = NSClassFromString("CAFilter") as? NSObject.Type else { return nil }
        let filter = filterClass.init()
        filter.setValue("gaussianBlur", forKey: "type")
        return filter
    }

    private func layoutGradient() {
        guard let fade = layer?.mask as? CAGradientLayer else { return }
        func smooth(_ t: CGFloat) -> CGFloat { t * t * (3 - 2 * t) }
        var alphas: [CGFloat] = [1]
        for step in 0...8 {
            let t = CGFloat(step) / 8
            alphas.append(1 - smooth(under + (1 - under) * t))
        }
        fade.colors = alphas.map { NSColor.black.withAlphaComponent(Double($0)).cgColor }
        fade.startPoint = CGPoint(x: 0.5, y: edge == .top ? 1 : 0)
        fade.endPoint = CGPoint(x: 0.5, y: edge == .top ? 0 : 1)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        fade.frame = bounds
        CATransaction.commit()
    }
}

// MARK: - App plumbing stubs

enum Store {
    nonisolated(unsafe) static let settings = UserDefaults(suiteName: "pulau.settings")!
    nonisolated(unsafe) static var world: String? = nil
    nonisolated(unsafe) static var testing = false
}

final class DownloadFolder {
    var path: URL

    init(path: URL) {
        self.path = path
    }

    static func chooseFolder(starting: URL, then: @escaping @MainActor (URL) -> Void) {
        let panel = NSOpenPanel()
        panel.directoryURL = starting
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.begin { answer in
            let url = answer == .OK ? panel.url : nil
            Task { @MainActor in
                if let url {
                    then(url)
                }
            }
        }
    }
}

@MainActor
final class Preferences: ObservableObject {
    static let shared = Preferences()
    let relay = PassthroughSubject<Void, Never>()

    @Published var usesSpaces = true
    @Published var usesLiveFolders = true
    @Published var bench = false
    @Published var agentsRemember = false
    @Published var warnsOnQuit = true
    @Published var asksWhereToSave = false
    @Published var uploadsInFinder = true
    @Published var engine: EngineDefault = .standard
    @Published var bookmarkBar: BookmarkStyle = .auto
    @Published var nightly = false
    @Published var automatic = true
    @Published var look: String = "system"
    @Published var density: String = "cozy"
    @Published var glyph: String = "icons"
    @Published var spaceDots = true
    @Published var sideFlank: String = "left"
    @Published var sidebar = true
    @Published var sidebarButton = true
    @Published var addressShow: String = "site"
    @Published var peekClick = true
    @Published var bookmarksBar = false
    @Published var bookmarksStyle: String = "auto"
    @Published var fieldSize = 14.0
    @Published var pageZoom = 1.0
    @Published var pageFontSize = 16.0
    @Published var darkPages: String = "ask"
    @Published var readerTheme: String = "paper"
    @Published var siteNotifications: String = "ask"
    @Published var switchReach = true
    @Published var energySaver = true
    @Published var tidy = true
    @Published var agentsCleanup = true
    @Published var floatLeave = true
    @Published var floatSnap = true
    @Published var player = true
    @Published var meetings = true
    @Published var snippetsOffer = true
    @Published var useYabPasswords = true
    @Published var savePasswords = true
    @Published var fill = true
    @Published var passkeys = true
    @Published var codesMail = true
    @Published var codesTexts = true
    @Published var codesArchive = true
    @Published var saveCards = true
    @Published var fillCards = true
    @Published var fillForms = true
    @Published var draftForms = true
    @Published var syncPasswords = true
    @Published var syncAddons = true
    @Published var capture = true
    @Published var shield = true
    @Published var safeBrowsing = true
    @Published var diaryText: String = ""

    var downloads = DownloadFolder(path: URL(fileURLWithPath: NSHomeDirectory() + "/Downloads"))
}

@MainActor
final class BrowserSpace {
    let id = UUID()
}

@MainActor
final class Browser: ObservableObject {
    static let shared = Browser()
    var tuning = false
    var prefs = Preferences.shared
    var spaces: [BrowserSpace] = []

    func announce(_ text: String, mark: String? = nil, on toaster: Toaster) {
        toaster.pop(text, mark: mark)
    }
}

enum Links {
    nonisolated(unsafe) static var isDefault = false
    static var window: NSWindow? { NSApp.keyWindow }

    static func becomeDefault(_ then: ((Bool) -> Void)? = nil) {
        then?(false)
    }

    static func openFromSettings(_ url: String, in browser: Browser? = nil) {
        if let address = URL(string: url) {
            NSWorkspace.shared.open(address)
        }
    }

    static func openFromSettings(_ url: URL, in browser: Browser? = nil) {
        NSWorkspace.shared.open(url)
    }

    static let community = "https://pulau.app/community"

    static func writeFeedback(on window: NSWindow?) {
        if let address = URL(string: "mailto:feedback@pulau.app") {
            NSWorkspace.shared.open(address)
        }
    }
}

@MainActor
final class DefaultBrowser: ObservableObject {
    static let shared = DefaultBrowser()
    var app: (name: String, icon: NSImage)? = nil

    func refresh() {}
}

enum OpenAtLogin {
    nonisolated(unsafe) static var on = false
    nonisolated(unsafe) static var waiting = false
    nonisolated(unsafe) static var detail = "Opens when you log in"

    static func read() {}
    static func set(_ value: Bool) { on = value }
    static func openLoginItems() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }
}

@MainActor
final class AssistantReach: ObservableObject {
    static let shared = AssistantReach()
    @Published var on = false
}

// MARK: - Updater stub

@MainActor
final class Updater: ObservableObject {
    struct Release {
        var version: String
        var critical: Bool = false
    }

    enum Stage {
        case none
        case fetching(Release)
        case ready(Release)
        case offered(Release)
    }

    enum Away {
        static let automaticKey = "auto-update"
    }

    static let shared = Updater()
    static let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
    static let nightlyKey = "nightly"

    @Published var stage: Stage = .none
    @Published var checking = false
    var missed: Release? = nil
    var lastChecked: Date? = nil

    func check(completion: (() -> Void)? = nil) { completion?() }
    func stableBehind() async -> Release? { nil }
    func installStable() {}
    func relaunch() {}
}

// MARK: - Bringing (import steps: ever done, so hidden)

@MainActor
final class Bringing: ObservableObject {
    struct Choice {
        var name: String
    }

    struct Source {
        var id: String
    }

    enum Answer {
        case done
        case failed(String)
    }

    enum State: Equatable {
        case done
        case failed(String)
    }

    static let everBrought = true

    var loaded = false
    var busy = false
    var asking = false
    var state: State = .done
    var chosen: Choice? = nil
    var sources: [Source] = []
    var icons: [String: NSImage] = [:]
    var current: (passwords: Int?, cards: Int?, bookmarks: Int?)? = nil

    func load() {}

    func bring(into browser: Browser, completion: @escaping (Answer) -> Bool) {
        completion(.done)
    }
}

// MARK: - Engines

enum EngineDefault: String, CaseIterable {
    case standard
    case duckduckgo
    case brave
    case google
    case kagi
    case custom

    var title: String {
        switch self {
        case .standard: return "Pulau Search"
        case .duckduckgo: return "DuckDuckGo"
        case .brave: return "Brave"
        case .google: return "Google"
        case .kagi: return "Kagi"
        case .custom: return "Custom"
        }
    }

    static var offered: [EngineDefault] { allCases.filter { $0 != .custom } }
    var mark: NSImage? { nil }
}

enum Engine {
    static let standard = EngineDefault.standard

    static func accepts(_ text: String) -> Bool {
        text.contains("%s")
    }
}

enum EngineRules {
    static let available = true
    static func choose(_ engine: EngineDefault) {}
}

@MainActor
final class EngineRulesModel: ObservableObject {
    static let shared = EngineRulesModel()
    @Published var standard: EngineDefault = .standard
}

// MARK: - Feature availability stubs

enum MailExperiment {
    static let key = "mail.experiment"
    static func enabled() -> Bool { false }
}

@MainActor
final class MailCenter: ObservableObject {
    static let shared = MailCenter()
    var accounts: [String] = []
    @Published var connected = false
}

enum MailArrival {
    nonisolated(unsafe) static var shows = false
}

enum MailDefault {
    nonisolated(unsafe) static var isDefault = false
}

@MainActor
final class MemoryShelf: ObservableObject {
    struct Note {
        var path: String
    }

    static let shared = MemoryShelf()
    var notes: [Note] = []
}

@MainActor
final class SkillShelf: ObservableObject {
    static let shared = SkillShelf()
    var skills: [(own: Bool, name: String)] = []
    var yours: [String] = []
}

enum DevSites {
    nonisolated(unsafe) static var servers: [String] = []
}

@MainActor
final class BrowserWindows: ObservableObject {
    static let shared = BrowserWindows()
    var activeBrowser: Browser? = nil
}

enum SignIns {
    nonisolated(unsafe) static func split(_ browser: Browser) -> Bool { false }
}

enum Vault {
    nonisolated(unsafe) static var never: [String] = []
    static let proof = "Touch ID"
}

@MainActor
final class SyncCenter: ObservableObject {
    static let shared = SyncCenter()
    var on = false
}

enum Backdrop: String, CaseIterable {
    case standard, quiet, vivid

    var title: String {
        switch self {
        case .standard: return "Standard"
        case .quiet: return "Quiet"
        case .vivid: return "Vivid"
        }
    }
}

enum BookmarkStyle: CaseIterable {
    case auto, always, never

    var title: String {
        switch self {
        case .auto: return "When There is Room"
        case .always: return "Always"
        case .never: return "Never"
        }
    }
}

// MARK: - Buttons (from YabDesign/Buttons.swift)

enum ButtonKind {
    case primary, secondary, quiet, danger, raised, glass
}

enum ButtonIcon {
    case square, round
}

struct ButtonSize {
    let height: CGFloat
    let padding: CGFloat

    static let small = ButtonSize(height: 24, padding: 10)
    static let regular = ButtonSize(height: 28, padding: 13)
    static let large = ButtonSize(height: 36, padding: 20)
    static let hero = ButtonSize(height: 48, padding: 24)

    var keyInset: CGFloat {
        self == .large || self == .hero ? 8 : 4
    }
}

extension ButtonSize: Equatable {
    static func == (lhs: ButtonSize, rhs: ButtonSize) -> Bool {
        lhs.height == rhs.height
    }
}

struct YabButtonStyle: ButtonStyle {
    let kind: ButtonKind
    let size: ButtonSize

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: kind == .primary ? .medium : .regular))
            .padding(.horizontal, size.padding)
            .frame(height: size.height)
            .background {
                switch kind {
                case .primary:
                    RoundedRectangle(cornerRadius: Radius.control, style: .continuous)
                        .fill(configuration.isPressed ? Color.accentColor.opacity(0.8) : Color.accentColor)
                case .quiet:
                    RoundedRectangle(cornerRadius: Radius.control, style: .continuous)
                        .fill(configuration.isPressed ? Color.primary.opacity(0.1) : Color.primary.opacity(0.06))
                default:
                    RoundedRectangle(cornerRadius: Radius.control, style: .continuous)
                        .fill(configuration.isPressed ? Color.primary.opacity(0.12) : Color.primary.opacity(0.08))
                }
            }
            .foregroundStyle(kind == .primary ? Color.white : Color.primary)
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}

extension ButtonStyle where Self == YabButtonStyle {
    static func yab(
        _ kind: ButtonKind = .secondary,
        _ size: ButtonSize = .regular,
        icon: ButtonIcon? = nil
    ) -> YabButtonStyle {
        YabButtonStyle(kind: kind, size: size)
    }

    static var yab: YabButtonStyle { .yab() }
}

extension View {
    func keyTip(_ tip: String) -> some View {
        accessibilityHint(tip)
    }
}

// MARK: - CGPath rounding (from YabDesign)

extension CGPath {
    static func rounded(_ rect: CGRect, corner: CGFloat) -> CGPath {
        let path = CGMutablePath()
        path.addRounded(rect, corner: corner)
        return path
    }
}

extension CGMutablePath {
    func addRounded(_ rect: CGRect, corner: CGFloat) {
        addPath(CGPath(roundedRect: rect, cornerWidth: max(0, corner), cornerHeight: max(0, corner), transform: nil))
    }
}

// MARK: - NSView keyTip + NSWindow opensOnActiveSpace

extension NSView {
    enum TipSide { case pointer, above, below }

    func keyTip(_ text: String, side: TipSide = .above) {
        toolTip = text
    }
}

extension NSWindow {
    func opensOnActiveSpace() {
        collectionBehavior.insert(.fullScreenAuxiliary)
    }
}

// MARK: - Publisher .any

extension Publisher {
    var any: AnyPublisher<Output, Failure> {
        eraseToAnyPublisher()
    }
}

// MARK: - ThreadForm (Form wrapper; column thread scrollbar is polish)

struct ThreadForm<Content: View>: View {
    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    let content: Content

    var body: some View {
        Form {
            content
        }
    }
}

// MARK: - Window placing (verbatim from Fast/BrowserWindows.swift:78)

enum WindowPlacing {
    static let step = CGSize(width: 34, height: 28)

    static func fitting(_ frame: CGRect, in visible: CGRect) -> CGRect {
        var fit = frame
        fit.origin.x = max(visible.minX, min(fit.maxX, visible.maxX) - fit.width)
        fit.origin.y = max(visible.minY, min(fit.maxY, visible.maxY) - fit.height)
        return fit
    }

    static func fitting(_ frame: CGRect, screens: [CGRect], fallback: CGRect?) -> CGRect {
        let room = screens.first { $0.intersects(frame) } ?? fallback ?? screens[0]
        return fitting(frame, in: room)
    }
}

// MARK: - Page height env

private struct PageHeightKey: EnvironmentKey {
    static let defaultValue: CGFloat = 0
}

extension EnvironmentValues {
    var settingsPageHeight: CGFloat {
        get { self[PageHeightKey.self] }
        set { self[PageHeightKey.self] = newValue }
    }
}
