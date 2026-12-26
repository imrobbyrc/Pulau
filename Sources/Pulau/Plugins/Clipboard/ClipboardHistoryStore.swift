import AppKit
import Combine
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Parsed CSS-style hex color value (`#RGB`, `#RRGGBB`, or `#RRGGBBAA`).
struct ClipboardHexColor: Equatable, Sendable {
    let red: Double
    let green: Double
    let blue: Double
    let alpha: Double
    let normalized: String

    static func parse(_ raw: String) -> ClipboardHexColor? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("#") else { return nil }
        let hex = trimmed.dropFirst()
        guard hex.allSatisfy({ $0.isASCII && $0.isHexDigit }) else { return nil }

        let chars = Array(hex)
        let r: UInt8
        let g: UInt8
        let b: UInt8
        let a: UInt8
        let normalized: String

        switch chars.count {
        case 3:
            guard let red = UInt8(String([chars[0], chars[0]]), radix: 16),
                  let green = UInt8(String([chars[1], chars[1]]), radix: 16),
                  let blue = UInt8(String([chars[2], chars[2]]), radix: 16) else {
                return nil
            }
            (r, g, b, a) = (red, green, blue, 255)
            normalized = String(format: "#%02X%02X%02X", r, g, b)
        case 6:
            guard let red = UInt8(String(chars[0...1]), radix: 16),
                  let green = UInt8(String(chars[2...3]), radix: 16),
                  let blue = UInt8(String(chars[4...5]), radix: 16) else {
                return nil
            }
            (r, g, b, a) = (red, green, blue, 255)
            normalized = String(format: "#%02X%02X%02X", r, g, b)
        case 8:
            guard let red = UInt8(String(chars[0...1]), radix: 16),
                  let green = UInt8(String(chars[2...3]), radix: 16),
                  let blue = UInt8(String(chars[4...5]), radix: 16),
                  let alpha = UInt8(String(chars[6...7]), radix: 16) else {
                return nil
            }
            (r, g, b, a) = (red, green, blue, alpha)
            normalized = String(format: "#%02X%02X%02X%02X", r, g, b, a)
        default:
            return nil
        }

        return ClipboardHexColor(
            red: Double(r) / 255.0,
            green: Double(g) / 255.0,
            blue: Double(b) / 255.0,
            alpha: Double(a) / 255.0,
            normalized: normalized
        )
    }
}

/// Content stored by a captured clipboard history entry.
enum ClipboardItemKind: Equatable, Sendable {
    case text(String)
    case image(pngData: Data, thumbnailData: Data, pixelWidth: Int, pixelHeight: Int)
}

/// One captured clip (text or image) in the island's in-memory clipboard history.
struct ClipboardItem: Identifiable, Equatable, Sendable {
    let id: UUID
    let kind: ClipboardItemKind
    let sourceBundleID: String?
    let sourceAppName: String?
    let copiedAt: Date

    var text: String {
        switch kind {
        case .text(let string):
            return string
        case .image(_, _, let pixelWidth, let pixelHeight):
            return "\(pixelWidth)×\(pixelHeight) Image"
        }
    }

    var hexColor: ClipboardHexColor? {
        switch kind {
        case .text(let string):
            return ClipboardHexColor.parse(string)
        case .image:
            return nil
        }
    }

    var isImage: Bool {
        if case .image = kind { return true }
        return false
    }

    init(
        id: UUID = UUID(),
        text: String,
        sourceBundleID: String? = nil,
        sourceAppName: String? = nil,
        copiedAt: Date
    ) {
        self.init(
            id: id,
            kind: .text(text),
            sourceBundleID: sourceBundleID,
            sourceAppName: sourceAppName,
            copiedAt: copiedAt
        )
    }

    init(
        id: UUID = UUID(),
        kind: ClipboardItemKind,
        sourceBundleID: String? = nil,
        sourceAppName: String? = nil,
        copiedAt: Date
    ) {
        self.id = id
        self.kind = kind
        self.sourceBundleID = sourceBundleID
        self.sourceAppName = sourceAppName
        self.copiedAt = copiedAt
    }

    /// Single-line display summary: trims outer whitespace and collapses
    /// internal runs of whitespace and newlines into single spaces for text,
    /// or shows pixel dimensions for image clips.
    var preview: String {
        switch kind {
        case .text(let string):
            return string.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        case .image(_, _, let pixelWidth, let pixelHeight):
            return "Image · \(pixelWidth)×\(pixelHeight)"
        }
    }
}

/// Standard macOS pasteboard markers used by password managers and transient
/// copy sources to signal that clipboard managers must not record the entry.
enum ClipboardConcealedTypes {
    static let concealedType = NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")
    static let transientType = NSPasteboard.PasteboardType("org.nspasteboard.TransientType")
    static let autoGeneratedType = NSPasteboard.PasteboardType("org.nspasteboard.AutoGeneratedType")
    static let onePasswordType = NSPasteboard.PasteboardType("com.agilebits.onepassword")

    static let rawValues: Set<String> = [
        concealedType.rawValue,
        transientType.rawValue,
        autoGeneratedType.rawValue,
        onePasswordType.rawValue,
    ]

    static func containsConcealed(_ types: [NSPasteboard.PasteboardType]?) -> Bool {
        guard let types else { return false }
        return types.contains { rawValues.contains($0.rawValue) }
    }
}

/// Value snapshot of the system pasteboard at a single poll tick.
struct ClipboardPasteboardSnapshot: Sendable {
    let changeCount: Int
    let text: String?
    let isConcealed: Bool
    let imageData: Data?

    init(changeCount: Int, text: String?, isConcealed: Bool, imageData: Data? = nil) {
        self.changeCount = changeCount
        self.text = text
        self.isConcealed = isConcealed
        self.imageData = imageData
    }
}

/// Minimal metadata about the frontmost application at copy time.
struct ClipboardSourceApp: Sendable {
    let bundleIdentifier: String?
    let localizedName: String?
}

/// Polls the macOS pasteboard and keeps up to `maxItems` recent text and image
/// clips in memory. Clips are never persisted to disk, concealed entries
/// (passwords) are skipped, and disabling immediately wipes the buffer.
@MainActor
final class ClipboardHistoryStore: ObservableObject {
    static let maxItems = 5
    static let maxCharacters = 100_000
    nonisolated static let maxImageBytes = 15 * 1024 * 1024
    static let pollInterval: TimeInterval = 0.75
    static let enabledKey = "clipboardHistoryEnabled"

    @Published private(set) var items: [ClipboardItem] = []
    @Published private(set) var lastCopiedID: UUID?
    @Published var isEnabled: Bool {
        didSet {
            defaults.set(isEnabled, forKey: Self.enabledKey)
            guard isEnabled != oldValue else { return }
            if isEnabled {
                lastObservedChangeCount = readPasteboard().changeCount
                if autoStartPolling {
                    startPolling()
                }
            } else {
                stopPolling()
                items = []
                lastCopiedID = nil
            }
        }
    }

    private let defaults: UserDefaults
    private let pollInterval: TimeInterval
    private let autoStartPolling: Bool
    private let now: () -> Date
    private let readPasteboard: () -> ClipboardPasteboardSnapshot
    private let writePasteboard: (String) -> Int
    private let writeImagePasteboard: (Data) -> Int
    private let frontmostApp: () -> ClipboardSourceApp

    private var lastObservedChangeCount: Int?
    private var timer: Timer?
    private var workspaceObservers: [any NSObjectProtocol] = []
    private var distributedObservers: [any NSObjectProtocol] = []
    private var isSleeping = false
    private var isLocked = false
    private var isSystemSuspended: Bool { isSleeping || isLocked }

    init(
        defaults: UserDefaults = .standard,
        pollInterval: TimeInterval = ClipboardHistoryStore.pollInterval,
        autoStartPolling: Bool = true,
        now: @escaping () -> Date = Date.init,
        readPasteboard: @escaping () -> ClipboardPasteboardSnapshot = ClipboardHistoryStore.livePasteboardSnapshot,
        writePasteboard: @escaping (String) -> Int = ClipboardHistoryStore.liveWritePasteboard,
        writeImagePasteboard: @escaping (Data) -> Int = ClipboardHistoryStore.liveWriteImagePasteboard,
        frontmostApp: @escaping () -> ClipboardSourceApp = ClipboardHistoryStore.liveFrontmostApp
    ) {
        self.defaults = defaults
        self.pollInterval = pollInterval
        self.autoStartPolling = autoStartPolling
        self.now = now
        self.readPasteboard = readPasteboard
        self.writePasteboard = writePasteboard
        self.writeImagePasteboard = writeImagePasteboard
        self.frontmostApp = frontmostApp

        if defaults.object(forKey: Self.enabledKey) == nil {
            defaults.set(true, forKey: Self.enabledKey)
        }
        isEnabled = defaults.bool(forKey: Self.enabledKey)
        if isEnabled {
            lastObservedChangeCount = readPasteboard().changeCount
            if autoStartPolling {
                startPolling()
            }
        }
    }

    isolated deinit {
        stopPolling()
    }

    // MARK: - Polling & Capture

    func pollOnce() {
        guard isEnabled, !isSystemSuspended else { return }
        let snapshot = readPasteboard()
        guard snapshot.changeCount != lastObservedChangeCount else { return }
        lastObservedChangeCount = snapshot.changeCount

        guard !snapshot.isConcealed else { return }

        if let text = snapshot.text {
            guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
            guard text.count <= Self.maxCharacters else { return }

            let source = frontmostApp()
            let existingID = items.first(where: {
                if case .text(let existing) = $0.kind { return existing == text }
                return false
            })?.id
            items.removeAll {
                if case .text(let existing) = $0.kind { return existing == text }
                return false
            }

            let item = ClipboardItem(
                id: existingID ?? UUID(),
                kind: .text(text),
                sourceBundleID: source.bundleIdentifier,
                sourceAppName: source.localizedName,
                copiedAt: now()
            )
            items.insert(item, at: 0)
            if items.count > Self.maxItems {
                items.removeSubrange(Self.maxItems...)
            }
        } else if let rawImage = snapshot.imageData,
                  let normalized = Self.normalizeImage(rawImage) {
            let source = frontmostApp()
            let existingID = items.first(where: {
                if case .image(let existingPNG, _, _, _) = $0.kind {
                    return existingPNG == normalized.pngData
                }
                return false
            })?.id
            items.removeAll {
                if case .image(let existingPNG, _, _, _) = $0.kind {
                    return existingPNG == normalized.pngData
                }
                return false
            }

            let item = ClipboardItem(
                id: existingID ?? UUID(),
                kind: .image(
                    pngData: normalized.pngData,
                    thumbnailData: normalized.thumbnailData,
                    pixelWidth: normalized.width,
                    pixelHeight: normalized.height
                ),
                sourceBundleID: source.bundleIdentifier,
                sourceAppName: source.localizedName,
                copiedAt: now()
            )
            items.insert(item, at: 0)
            if items.count > Self.maxItems {
                items.removeSubrange(Self.maxItems...)
            }
        }
    }

    // MARK: - Actions

    func copy(_ item: ClipboardItem) {
        let newChangeCount: Int
        switch item.kind {
        case .text(let string):
            newChangeCount = writePasteboard(string)
        case .image(let pngData, _, _, _):
            newChangeCount = writeImagePasteboard(pngData)
        }
        lastObservedChangeCount = newChangeCount

        let updated = ClipboardItem(
            id: item.id,
            kind: item.kind,
            sourceBundleID: item.sourceBundleID,
            sourceAppName: item.sourceAppName,
            copiedAt: now()
        )
        items.removeAll { $0.id == item.id }
        items.insert(updated, at: 0)
        if items.count > Self.maxItems {
            items.removeSubrange(Self.maxItems...)
        }
        lastCopiedID = item.id
    }

    func remove(_ item: ClipboardItem) {
        items.removeAll { $0.id == item.id }
        if lastCopiedID == item.id {
            lastCopiedID = nil
        }
    }

    func clearAll() {
        items = []
        lastCopiedID = nil
    }

    // MARK: - Live Pasteboard & Image Normalization

    nonisolated static func normalizeImage(
        _ rawData: Data
    ) -> (pngData: Data, thumbnailData: Data, width: Int, height: Int)? {
        guard !rawData.isEmpty else { return nil }
        guard let source = CGImageSourceCreateWithData(rawData as CFData, nil) else { return nil }
        guard let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }

        let width = cgImage.width
        let height = cgImage.height
        guard width > 0, height > 0 else { return nil }

        let pngData: Data
        if let sourceType = CGImageSourceGetType(source) as String?,
           sourceType == UTType.png.identifier {
            guard rawData.count <= maxImageBytes else { return nil }
            pngData = rawData
        } else {
            guard let encoded = encodePNG(cgImage), encoded.count <= maxImageBytes else {
                return nil
            }
            pngData = encoded
        }

        let thumbnailOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 96,
        ]
        let thumbnailImage = CGImageSourceCreateThumbnailAtIndex(
            source,
            0,
            thumbnailOptions as CFDictionary
        ) ?? cgImage
        guard let thumbnailData = encodePNG(thumbnailImage) else { return nil }

        return (pngData: pngData, thumbnailData: thumbnailData, width: width, height: height)
    }

    private nonisolated static func encodePNG(_ image: CGImage) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            data as CFMutableData,
            UTType.png.identifier as CFString,
            1,
            nil
        ) else {
            return nil
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return data as Data
    }

    nonisolated static func livePasteboardSnapshot() -> ClipboardPasteboardSnapshot {
        let pasteboard = NSPasteboard.general
        let changeCount = pasteboard.changeCount
        let isConcealed = ClipboardConcealedTypes.containsConcealed(pasteboard.types)
        let text = isConcealed ? nil : pasteboard.string(forType: .string)
        let imageData: Data?
        if !isConcealed, text == nil {
            imageData = pasteboard.data(forType: .png) ?? pasteboard.data(forType: .tiff)
        } else {
            imageData = nil
        }
        return ClipboardPasteboardSnapshot(
            changeCount: changeCount,
            text: text,
            isConcealed: isConcealed,
            imageData: imageData
        )
    }

    nonisolated static func liveWritePasteboard(_ text: String) -> Int {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        return pasteboard.changeCount
    }

    nonisolated static func liveWriteImagePasteboard(_ pngData: Data) -> Int {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setData(pngData, forType: .png)
        return pasteboard.changeCount
    }

    nonisolated static func liveFrontmostApp() -> ClipboardSourceApp {
        let app = NSWorkspace.shared.frontmostApplication
        return ClipboardSourceApp(
            bundleIdentifier: app?.bundleIdentifier,
            localizedName: app?.localizedName
        )
    }

    // MARK: - Timer & Lifecycle Observers

    private func startPolling() {
        stopPolling()
        installLifecycleObservers()
        startTimer()
    }

    private func startTimer() {
        guard isEnabled, !isSystemSuspended else { return }
        timer?.invalidate()
        let timer = Timer(timeInterval: pollInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.pollOnce() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
    }

    private func installLifecycleObservers() {
        let workspaceCenter = NSWorkspace.shared.notificationCenter
        let willSleep = workspaceCenter.addObserver(
            forName: NSWorkspace.willSleepNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleSystemSuspensionChange(sleeping: true)
            }
        }
        let didWake = workspaceCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleSystemSuspensionChange(sleeping: false)
            }
        }
        workspaceObservers = [willSleep, didWake]

        let distributedCenter = DistributedNotificationCenter.default()
        let screenLocked = distributedCenter.addObserver(
            forName: NSNotification.Name("com.apple.screenIsLocked"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleSystemSuspensionChange(locked: true)
            }
        }
        let screenUnlocked = distributedCenter.addObserver(
            forName: NSNotification.Name("com.apple.screenIsUnlocked"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleSystemSuspensionChange(locked: false)
            }
        }
        distributedObservers = [screenLocked, screenUnlocked]
    }

    private func stopPolling() {
        stopTimer()
        let workspaceCenter = NSWorkspace.shared.notificationCenter
        for observer in workspaceObservers {
            workspaceCenter.removeObserver(observer)
        }
        workspaceObservers = []
        let distributedCenter = DistributedNotificationCenter.default()
        for observer in distributedObservers {
            distributedCenter.removeObserver(observer)
        }
        distributedObservers = []
        isSleeping = false
        isLocked = false
    }

    private func handleSystemSuspensionChange(sleeping: Bool? = nil, locked: Bool? = nil) {
        let wasSuspended = isSystemSuspended
        if let sleeping { isSleeping = sleeping }
        if let locked { isLocked = locked }
        let suspended = isSystemSuspended
        if suspended {
            if !wasSuspended {
                stopTimer()
            }
            return
        }
        guard isEnabled else { return }
        if wasSuspended {
            lastObservedChangeCount = readPasteboard().changeCount
            startTimer()
        }
    }
}
