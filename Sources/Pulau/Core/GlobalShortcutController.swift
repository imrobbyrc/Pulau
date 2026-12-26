import Carbon.HIToolbox
import Foundation

enum GlobalShortcut: UInt32, CaseIterable, Sendable {
    case toggleIsland = 1
    case openSessionCenter = 2
    case openClipboard = 3
    case openCommands = 4

    var keyCode: UInt32 {
        switch self {
        case .toggleIsland: UInt32(kVK_ANSI_I)
        case .openSessionCenter: UInt32(kVK_ANSI_S)
        case .openClipboard: UInt32(kVK_ANSI_V)
        case .openCommands: UInt32(kVK_ANSI_K)
        }
    }

    var modifiers: UInt32 {
        UInt32(controlKey | optionKey)
    }

    var displayName: String {
        switch self {
        case .toggleIsland: "Toggle island"
        case .openSessionCenter: "Open Session Center"
        case .openClipboard: "Open Clipboard"
        case .openCommands: "Open Commands"
        }
    }

    var shortcutLabel: String {
        switch self {
        case .toggleIsland: "⌃⌥I"
        case .openSessionCenter: "⌃⌥S"
        case .openClipboard: "⌃⌥V"
        case .openCommands: "⌃⌥K"
        }
    }
}

/// System-wide hotkeys registered with Carbon so they work without asking for
/// Input Monitoring or Accessibility permission beyond what capture already uses.
@MainActor
final class GlobalShortcutController {
    var onToggleIsland: (() -> Void)?
    var onOpenSessionCenter: (() -> Void)?
    var onOpenClipboard: (() -> Void)?
    var onOpenCommands: (() -> Void)?
    private(set) var isRegistered = false
    private(set) var lastError: OSStatus?

    private var hotKeyRefs: [GlobalShortcut: EventHotKeyRef] = [:]
    private var eventHandler: EventHandlerRef?
    @MainActor private static weak var active: GlobalShortcutController?

    isolated deinit {
        unregister()
    }

    func register() {
        guard !isRegistered else { return }
        Self.active = self
        if eventHandler == nil {
            var eventType = EventTypeSpec(
                eventClass: OSType(kEventClassKeyboard),
                eventKind: UInt32(kEventHotKeyPressed)
            )
            let status = InstallEventHandler(
                GetApplicationEventTarget(),
                Self.eventHandlerCallback,
                1,
                &eventType,
                nil,
                &eventHandler
            )
            guard status == noErr else {
                lastError = status
                return
            }
        }

        var refs: [GlobalShortcut: EventHotKeyRef] = [:]
        for shortcut in GlobalShortcut.allCases {
            var ref: EventHotKeyRef?
            let hotKeyID = EventHotKeyID(signature: OSType(0x5055_4C41), id: shortcut.rawValue)
            let status = RegisterEventHotKey(
                shortcut.keyCode,
                shortcut.modifiers,
                hotKeyID,
                GetApplicationEventTarget(),
                0,
                &ref
            )
            if status == noErr, let ref {
                refs[shortcut] = ref
            } else if status != noErr {
                lastError = status
            }
        }
        hotKeyRefs = refs
        isRegistered = !refs.isEmpty
        if refs.isEmpty, let handler = eventHandler {
            RemoveEventHandler(handler)
            self.eventHandler = nil
        }
    }

    func unregister() {
        for (_, ref) in hotKeyRefs {
            UnregisterEventHotKey(ref)
        }
        hotKeyRefs.removeAll()
        if let eventHandler {
            RemoveEventHandler(eventHandler)
            self.eventHandler = nil
        }
        isRegistered = false
    }

    private func handle(shortcutID: UInt32) {
        guard let shortcut = GlobalShortcut(rawValue: shortcutID) else { return }
        switch shortcut {
        case .toggleIsland:
            onToggleIsland?()
        case .openSessionCenter:
            onOpenSessionCenter?()
        case .openClipboard:
            onOpenClipboard?()
        case .openCommands:
            onOpenCommands?()
        }
    }

    private static let eventHandlerCallback: EventHandlerUPP = { _, event, _ in
        guard let event else { return noErr }
        var hotKeyID = EventHotKeyID()
        let status = GetEventParameter(
            event,
            EventParamName(kEventParamDirectObject),
            EventParamType(typeEventHotKeyID),
            nil,
            MemoryLayout<EventHotKeyID>.size,
            nil,
            &hotKeyID
        )
        guard status == noErr else { return noErr }
        let shortcutID = hotKeyID.id
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                GlobalShortcutController.active?.handle(shortcutID: shortcutID)
            }
        }
        return noErr
    }
}
