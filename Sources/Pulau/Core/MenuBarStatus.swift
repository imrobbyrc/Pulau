import Foundation

/// Pure mapping from app state to the menu-bar item's symbol and label.
enum IslandMenuBarStatus: Equatable {
    case pendingRequest(Int)
    case off
    case paused
    case listening

    init(isListening: Bool, isPaused: Bool, pendingRequestCount: Int) {
        if pendingRequestCount > 0 {
            self = .pendingRequest(pendingRequestCount)
        } else if !isListening {
            self = .off
        } else if isPaused {
            self = .paused
        } else {
            self = .listening
        }
    }

    var symbolName: String {
        switch self {
        case .pendingRequest: "exclamationmark.bubble.fill"
        case .off: "bell"
        case .paused: "bell.slash.fill"
        case .listening: "bell.badge"
        }
    }

    var accessibilityLabel: String {
        switch self {
        case .pendingRequest(let count):
            count == 1 ? "Pulau, 1 pending Pi request" : "Pulau, \(count) pending Pi requests"
        case .off: "Pulau, notifications off"
        case .paused: "Pulau, notification mirroring paused"
        case .listening: "Pulau, listening for notifications"
        }
    }
}
