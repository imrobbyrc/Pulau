// Display selection and resolver adapted from DynamicNotch
// (https://github.com/jackson-storm/DynamicNotch), GPL-3.0.
// See THIRD_PARTY_NOTICES.md.
import AppKit
import CoreGraphics

enum IslandDisplayLocation: String, CaseIterable, Identifiable {
    case builtIn
    case main
    case specific

    var id: String { rawValue }

    var title: String {
        switch self {
        case .builtIn: "Built-in display"
        case .main: "Main display"
        case .specific: "Specific display"
        }
    }

    var systemImage: String {
        switch self {
        case .builtIn: "laptopcomputer"
        case .main: "display"
        case .specific: "display.2"
        }
    }
}

struct IslandDisplayOption: Identifiable, Hashable {
    let displayUUID: String
    let displayID: CGDirectDisplayID?
    let name: String
    let isBuiltIn: Bool
    let isMain: Bool
    let isAvailable: Bool
    let hasNotch: Bool
    let frame: CGRect?

    var id: String { displayUUID }

    var symbolName: String {
        if !isAvailable { return "display.trianglebadge.exclamationmark" }
        if hasNotch { return "macbook.gen2" }
        if isBuiltIn { return "laptopcomputer" }
        if isMain { return "desktopcomputer.and.macbook" }
        return "display"
    }
}

struct IslandDisplayCandidate: Equatable {
    let displayID: CGDirectDisplayID
    let displayUUID: String
    let isBuiltIn: Bool
    let isMain: Bool
}

enum IslandDisplayResolver {
    /// Pure display selection shared by the watcher and unit tests.
    static func resolveDisplayUUID(
        location: IslandDisplayLocation,
        preferredDisplayUUID: String?,
        autoSwitch: Bool,
        candidates: [IslandDisplayCandidate],
        mainDisplayID: CGDirectDisplayID?
    ) -> String? {
        guard !candidates.isEmpty else { return nil }

        switch location {
        case .builtIn:
            return (candidates.first(where: \.isBuiltIn) ?? candidates.first)?.displayUUID

        case .main:
            if let mainDisplayID,
               let main = candidates.first(where: { $0.displayID == mainDisplayID }) {
                return main.displayUUID
            }
            return candidates.first?.displayUUID

        case .specific:
            if let preferred = preferredDisplayUUID?.uppercased(),
               !preferred.isEmpty,
               let selected = candidates.first(where: { $0.displayUUID.uppercased() == preferred }) {
                return selected.displayUUID
            }
            guard autoSwitch else { return nil }
            if let mainDisplayID,
               let main = candidates.first(where: { $0.displayID == mainDisplayID }) {
                return main.displayUUID
            }
            return candidates.first?.displayUUID
        }
    }
}

struct IslandDisplayMetrics: Equatable {
    let notchWidth: CGFloat
    let isFloating: Bool

    static let floatingTopInset: CGFloat = 8

    /// Notchless displays center a 190pt floating capsule (190 - 16pt base
    /// extension = 174pt virtual notch width).
    static let floatingNotchWidth: CGFloat = IslandState.collapsedDefaultWidth - Design.notchBaseExtension

    static func resolve(for screen: NSScreen?) -> IslandDisplayMetrics {
        guard let screen else {
            return IslandDisplayMetrics(notchWidth: floatingNotchWidth, isFloating: true)
        }
        if let notchWidth = screen.notchWidth {
            return IslandDisplayMetrics(notchWidth: notchWidth, isFloating: false)
        }
        return IslandDisplayMetrics(notchWidth: floatingNotchWidth, isFloating: true)
    }

    var topInset: CGFloat {
        isFloating ? Self.floatingTopInset : 0
    }
}

extension NSScreen {
    var displayID: CGDirectDisplayID? {
        deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
    }

    var displayUUIDString: String? {
        guard let displayID,
              let uuid = CGDisplayCreateUUIDFromDisplayID(displayID)?.takeRetainedValue() else {
            return nil
        }
        return (CFUUIDCreateString(nil, uuid) as String).uppercased()
    }

    var isBuiltInDisplay: Bool {
        guard let displayID else { return false }
        return CGDisplayIsBuiltin(displayID) != 0
    }

    /// Physical notch width from the top auxiliary areas, or nil for a
    /// notchless display (external monitor or non-notched Mac).
    var notchWidth: CGFloat? {
        guard let left = auxiliaryTopLeftArea,
              let right = auxiliaryTopRightArea,
              right.minX > left.maxX else {
            return nil
        }
        let width = right.minX - left.maxX
        guard width > 0, width < Design.minimumPanelWidth else { return nil }
        return width
    }

    var hasPhysicalNotch: Bool { notchWidth != nil }

    static func islandDisplayOptions(mainDisplayID: CGDirectDisplayID = CGMainDisplayID()) -> [IslandDisplayOption] {
        screens.compactMap { screen -> IslandDisplayOption? in
            guard let displayID = screen.displayID,
                  let displayUUID = screen.displayUUIDString else { return nil }
            return IslandDisplayOption(
                displayUUID: displayUUID,
                displayID: displayID,
                name: screen.localizedName,
                isBuiltIn: screen.isBuiltInDisplay,
                isMain: displayID == mainDisplayID,
                isAvailable: true,
                hasNotch: screen.hasPhysicalNotch,
                frame: screen.frame
            )
        }
        .sorted(by: sortDisplayOptions)
    }

    static func islandDisplayCandidates(mainDisplayID: CGDirectDisplayID = CGMainDisplayID()) -> [IslandDisplayCandidate] {
        screens.compactMap { screen -> IslandDisplayCandidate? in
            guard let displayID = screen.displayID,
                  let displayUUID = screen.displayUUIDString else { return nil }
            return IslandDisplayCandidate(
                displayID: displayID,
                displayUUID: displayUUID,
                isBuiltIn: screen.isBuiltInDisplay,
                isMain: displayID == mainDisplayID
            )
        }
    }

    static func islandScreen(forDisplayUUID uuid: String?) -> NSScreen? {
        guard let uuid = uuid?.uppercased(), !uuid.isEmpty else { return nil }
        return screens.first { $0.displayUUIDString?.uppercased() == uuid }
    }

    nonisolated private static func sortDisplayOptions(_ lhs: IslandDisplayOption, _ rhs: IslandDisplayOption) -> Bool {
        if lhs.isMain != rhs.isMain { return lhs.isMain && !rhs.isMain }
        if lhs.isBuiltIn != rhs.isBuiltIn { return lhs.isBuiltIn && !rhs.isBuiltIn }
        let lhsFrame = lhs.frame ?? .zero
        let rhsFrame = rhs.frame ?? .zero
        if lhsFrame.minX != rhsFrame.minX { return lhsFrame.minX < rhsFrame.minX }
        if lhsFrame.minY != rhsFrame.minY { return lhsFrame.minY < rhsFrame.minY }
        return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
    }
}
