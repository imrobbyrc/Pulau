import AppKit
import Combine
import Foundation

/// A file or folder parked in the island's temporary drop shelf.
struct ShelfFileItem: Identifiable, Equatable, Sendable {
    let id: UUID
    let url: URL
    let name: String
    let fileSize: Int64?
    let isDirectory: Bool
    let addedAt: Date

    init(
        id: UUID = UUID(),
        url: URL,
        name: String,
        fileSize: Int64? = nil,
        isDirectory: Bool = false,
        addedAt: Date
    ) {
        self.id = id
        self.url = url
        self.name = name
        self.fileSize = fileSize
        self.isDirectory = isDirectory
        self.addedAt = addedAt
    }

    /// Compact display string: `"Folder"` for directories, or a localized file
    /// size string when byte size is known.
    var formattedSize: String? {
        if isDirectory {
            return "Folder"
        }
        guard let fileSize else { return nil }
        return ByteCountFormatter.string(fromByteCount: fileSize, countStyle: .file)
    }
}

/// In-memory drop tray holding up to `maxItems` parked file URLs for quick
/// drag-out, Finder reveal, open, or copy.
@MainActor
final class FileShelfStore: ObservableObject {
    static let maxItems = 12
    static let enabledKey = "fileShelfEnabled"

    @Published private(set) var items: [ShelfFileItem] = []
    @Published var isEnabled: Bool {
        didSet {
            defaults.set(isEnabled, forKey: Self.enabledKey)
            if !isEnabled {
                items = []
            }
        }
    }

    private let defaults: UserDefaults
    private let now: () -> Date
    private let fileExists: (URL) -> Bool
    private let fileMetadata: (URL) -> (size: Int64?, isDirectory: Bool)

    init(
        defaults: UserDefaults = .standard,
        now: @escaping () -> Date = Date.init,
        fileExists: @escaping (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path) },
        fileMetadata: @escaping (URL) -> (size: Int64?, isDirectory: Bool) = FileShelfStore.liveFileMetadata
    ) {
        self.defaults = defaults
        self.now = now
        self.fileExists = fileExists
        self.fileMetadata = fileMetadata

        if defaults.object(forKey: Self.enabledKey) == nil {
            defaults.set(true, forKey: Self.enabledKey)
        }
        isEnabled = defaults.bool(forKey: Self.enabledKey)
    }

    // MARK: - Mutations

    /// Adds valid, existing file URLs to the top of the shelf. Existing entries
    /// are moved to index 0 with refreshed metadata and timestamp, duplicates
    /// within the same batch are collapsed, and the shelf is capped at
    /// `maxItems`. Returns the count of accepted valid URLs.
    @discardableResult
    func add(_ urls: [URL]) -> Int {
        guard isEnabled else { return 0 }

        var seenInBatch: Set<URL> = []
        var acceptedURLs: [URL] = []
        for url in urls {
            guard url.isFileURL else { continue }
            let standardized = url.standardizedFileURL
            guard fileExists(standardized) else { continue }
            guard seenInBatch.insert(standardized).inserted else { continue }
            acceptedURLs.append(standardized)
        }
        guard !acceptedURLs.isEmpty else { return 0 }

        let existingIDsByURL = Dictionary(
            items.map { ($0.url, $0.id) },
            uniquingKeysWith: { first, _ in first }
        )
        let acceptedSet = Set(acceptedURLs)
        items.removeAll { acceptedSet.contains($0.url) }

        let timestamp = now()
        let newItems = acceptedURLs.map { url -> ShelfFileItem in
            let metadata = fileMetadata(url)
            let name = url.lastPathComponent.isEmpty ? url.path : url.lastPathComponent
            return ShelfFileItem(
                id: existingIDsByURL[url] ?? UUID(),
                url: url,
                name: name,
                fileSize: metadata.isDirectory ? nil : metadata.size,
                isDirectory: metadata.isDirectory,
                addedAt: timestamp
            )
        }

        items.insert(contentsOf: newItems, at: 0)
        if items.count > Self.maxItems {
            items.removeSubrange(Self.maxItems...)
        }
        return acceptedURLs.count
    }

    func remove(_ item: ShelfFileItem) {
        items.removeAll { $0.id == item.id }
    }

    func clearAll() {
        items = []
    }

    func pruneMissing() {
        items.removeAll { !fileExists($0.url) }
    }

    // MARK: - System Actions

    func revealInFinder(_ item: ShelfFileItem) {
        NSWorkspace.shared.activateFileViewerSelecting([item.url])
    }

    func openItem(_ item: ShelfFileItem) {
        NSWorkspace.shared.open(item.url)
    }

    func copyFile(_ item: ShelfFileItem) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.writeObjects([item.url as NSURL])
    }

    // MARK: - Live File Metadata

    nonisolated static func liveFileMetadata(for url: URL) -> (size: Int64?, isDirectory: Bool) {
        let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey])
        let isDirectory = values?.isDirectory ?? false
        let size = isDirectory ? nil : values?.fileSize.map(Int64.init)
        return (size: size, isDirectory: isDirectory)
    }
}
