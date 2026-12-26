import AppKit
import Combine
import Darwin
import Foundation

/// Manages per-tool Markdown command snippet files stored on disk, with live
/// directory watching, cross-tool search, pinned + MRU ordering, and session
/// parameter value recall.
@MainActor
final class CommandSnippetsStore: ObservableObject {
    static let enabledKey = "commandSnippetsEnabled"
    static let recentSnippetIDsKey = "commandSnippetsRecentIDs"
    static let maxRecentSnippetIDs = 30

    nonisolated static let defaultDirectoryURL: URL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".config/pulau/commands", isDirectory: true)

    @Published var isEnabled: Bool {
        didSet {
            defaults.set(isEnabled, forKey: Self.enabledKey)
            guard isEnabled != oldValue else { return }
            if isEnabled {
                reload()
            } else {
                stopWatching()
            }
        }
    }

    @Published private(set) var tools: [CommandToolFile] = []
    @Published private(set) var allSnippets: [CommandSnippet] = []
    @Published var query: String = ""
    @Published var selectedToolSlug: String? = nil
    @Published private(set) var lastCopiedSnippetID: String?
    @Published private(set) var lastError: String?

    let directoryURL: URL

    var totalCount: Int { allSnippets.count }

    private let defaults: UserDefaults
    private let pasteboardWriter: (String) -> Void
    private let autoWatch: Bool
    private let fileManager: FileManager = .default

    private var recentSnippetIDs: [String] = []
    private var savedParamsBySnippetID: [String: [String: String]] = [:]

    private var watcherSource: (any DispatchSourceFileSystemObject)?
    private var watcherFileDescriptor: Int32 = -1
    private var reloadDebounceTask: Task<Void, Never>?

    init(
        directoryURL: URL = CommandSnippetsStore.defaultDirectoryURL,
        defaults: UserDefaults = .standard,
        pasteboardWriter: ((String) -> Void)? = nil,
        autoWatch: Bool = true
    ) {
        self.directoryURL = directoryURL
        self.defaults = defaults
        self.pasteboardWriter = pasteboardWriter ?? Self.liveWritePasteboard
        self.autoWatch = autoWatch

        let storedRecents = defaults.stringArray(forKey: Self.recentSnippetIDsKey) ?? []
        self.recentSnippetIDs = Array(storedRecents.prefix(Self.maxRecentSnippetIDs))

        if defaults.object(forKey: Self.enabledKey) == nil {
            defaults.set(true, forKey: Self.enabledKey)
        }
        self.isEnabled = defaults.bool(forKey: Self.enabledKey)

        if isEnabled {
            reload()
        }
    }

    isolated deinit {
        stopWatching()
    }

    // MARK: - Search & Sorting

    /// Returns snippets filtered by `selectedToolSlug` and multi-word `query`,
    /// ordered with pinned snippets first, then MRU copied order, then original
    /// order across tools sorted alphabetically by `tool.name`.
    var filteredSnippets: [CommandSnippet] {
        let tokens = query
            .split(whereSeparator: \.isWhitespace)
            .map { $0.lowercased() }

        let recentRanks = Dictionary(
            recentSnippetIDs.enumerated().map { ($0.element, $0.offset) },
            uniquingKeysWith: { first, _ in first }
        )

        var matches: [(index: Int, snippet: CommandSnippet)] = []
        matches.reserveCapacity(allSnippets.count)

        for (index, snippet) in allSnippets.enumerated() {
            if let selectedToolSlug, snippet.toolSlug != selectedToolSlug {
                continue
            }

            if !tokens.isEmpty {
                let haystack = "\(snippet.tool)\n\(snippet.title)\n\(snippet.command)\n\(snippet.note ?? "")"
                    .lowercased()
                guard tokens.allSatisfy({ haystack.contains($0) }) else {
                    continue
                }
            }

            matches.append((index: index, snippet: snippet))
        }

        matches.sort { lhs, rhs in
            if lhs.snippet.isPinned != rhs.snippet.isPinned {
                return lhs.snippet.isPinned
            }

            let leftRank = recentRanks[lhs.snippet.id]
            let rightRank = recentRanks[rhs.snippet.id]
            switch (leftRank, rightRank) {
            case let (l?, r?):
                if l != r { return l < r }
            case (.some, .none):
                return true
            case (.none, .some):
                return false
            case (.none, .none):
                break
            }

            return lhs.index < rhs.index
        }

        return matches.map(\.snippet)
    }

    // MARK: - Loading & Watching

    /// Reads all `*.md` files from `directoryURL`, updates `tools` and `allSnippets`,
    /// clears stale `selectedToolSlug`, and starts the directory watcher when appropriate.
    func reload() {
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: directoryURL.path, isDirectory: &isDirectory),
              isDirectory.boolValue else {
            stopWatching()
            tools = []
            allSnippets = []
            selectedToolSlug = nil
            lastError = nil
            return
        }

        do {
            let contents = try fileManager.contentsOfDirectory(
                at: directoryURL,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            )

            let markdownFiles = contents
                .filter { url in
                    guard url.pathExtension.lowercased() == "md" else { return false }
                    let values = try? url.resourceValues(forKeys: [.isDirectoryKey])
                    return values?.isDirectory != true
                }
                .sorted { lhs, rhs in
                    lhs.lastPathComponent.localizedStandardCompare(rhs.lastPathComponent) == .orderedAscending
                }

            var parsedTools: [CommandToolFile] = []
            parsedTools.reserveCapacity(markdownFiles.count)
            var firstReadError: String?

            for fileURL in markdownFiles {
                do {
                    let markdown = try String(contentsOf: fileURL, encoding: .utf8)
                    let slug = fileURL.deletingPathExtension().lastPathComponent
                    parsedTools.append(
                        CommandMarkdownCodec.parse(markdown: markdown, slug: slug, fileURL: fileURL)
                    )
                } catch {
                    if firstReadError == nil {
                        firstReadError = error.localizedDescription
                    }
                }
            }

            parsedTools.sort { lhs, rhs in
                let order = lhs.name.localizedCaseInsensitiveCompare(rhs.name)
                if order != .orderedSame {
                    return order == .orderedAscending
                }
                return lhs.slug < rhs.slug
            }

            tools = parsedTools
            allSnippets = parsedTools.flatMap(\.snippets)
            if let selected = selectedToolSlug, !parsedTools.contains(where: { $0.slug == selected }) {
                selectedToolSlug = nil
            }
            lastError = firstReadError

            if autoWatch && isEnabled {
                startWatchingIfNeeded()
            }
        } catch {
            lastError = error.localizedDescription
        }
    }

    // MARK: - Mutations

    @discardableResult
    func addSnippet(
        toolName: String,
        title: String,
        command: String,
        note: String? = nil,
        isPinned: Bool = false
    ) -> CommandSnippet? {
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTitle.isEmpty,
              !command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }

        let trimmedTool = toolName.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedToolName = trimmedTool.isEmpty ? "Commands" : trimmedTool
        let slug = CommandMarkdownCodec.slug(for: resolvedToolName)
        let normalizedNote = normalizeNote(note)

        do {
            try ensureDirectoryExists()
            let existingTool = readToolFileFromDisk(slug: slug)
            let headerName = existingTool?.name ?? resolvedToolName
            var updatedSnippets = existingTool?.snippets ?? []
            let placeholderSnippet = CommandSnippet(
                id: "",
                tool: headerName,
                toolSlug: slug,
                title: trimmedTitle,
                command: command,
                note: normalizedNote,
                isPinned: isPinned
            )
            updatedSnippets.append(placeholderSnippet)
            let insertedIndex = updatedSnippets.count - 1

            try writeToolFile(slug: slug, toolName: headerName, snippets: updatedSnippets)
            reload()

            guard let refreshedTool = toolFile(for: slug),
                  refreshedTool.snippets.indices.contains(insertedIndex) else {
                return nil
            }
            return refreshedTool.snippets[insertedIndex]
        } catch {
            lastError = error.localizedDescription
            return nil
        }
    }

    @discardableResult
    func updateSnippet(
        _ original: CommandSnippet,
        toolName: String,
        title: String,
        command: String,
        note: String? = nil,
        isPinned: Bool = false
    ) -> CommandSnippet? {
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTitle.isEmpty,
              !command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }

        let trimmedTool = toolName.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedToolName = trimmedTool.isEmpty ? original.tool : trimmedTool
        let targetSlug = CommandMarkdownCodec.slug(for: resolvedToolName)
        let normalizedNote = normalizeNote(note)

        do {
            try ensureDirectoryExists()

            guard let sourceTool = readToolFileFromDisk(slug: original.toolSlug),
                  let sourceIndex = sourceTool.snippets.firstIndex(where: { $0.id == original.id }) else {
                return nil
            }

            let targetIndex: Int

            if targetSlug == original.toolSlug {
                var updatedSnippets = sourceTool.snippets
                updatedSnippets[sourceIndex] = CommandSnippet(
                    id: original.id,
                    tool: resolvedToolName,
                    toolSlug: targetSlug,
                    title: trimmedTitle,
                    command: command,
                    note: normalizedNote,
                    isPinned: isPinned
                )
                try writeToolFile(slug: targetSlug, toolName: resolvedToolName, snippets: updatedSnippets)
                targetIndex = sourceIndex
            } else {
                // Write destination first so moving never loses the snippet if disk write fails.
                let destinationTool = readToolFileFromDisk(slug: targetSlug)
                let destinationHeader = destinationTool?.name ?? resolvedToolName
                var destinationSnippets = destinationTool?.snippets ?? []
                destinationSnippets.append(
                    CommandSnippet(
                        id: "",
                        tool: destinationHeader,
                        toolSlug: targetSlug,
                        title: trimmedTitle,
                        command: command,
                        note: normalizedNote,
                        isPinned: isPinned
                    )
                )
                targetIndex = destinationSnippets.count - 1
                try writeToolFile(slug: targetSlug, toolName: destinationHeader, snippets: destinationSnippets)

                var remainingSource = sourceTool.snippets
                remainingSource.remove(at: sourceIndex)
                if remainingSource.isEmpty {
                    if fileManager.fileExists(atPath: sourceTool.fileURL.path) {
                        try fileManager.removeItem(at: sourceTool.fileURL)
                    }
                } else {
                    try writeToolFile(
                        slug: sourceTool.slug,
                        toolName: sourceTool.name,
                        snippets: remainingSource
                    )
                }
            }

            reload()

            guard let refreshedTarget = toolFile(for: targetSlug),
                  refreshedTarget.snippets.indices.contains(targetIndex) else {
                return nil
            }

            let updated = refreshedTarget.snippets[targetIndex]
            migrateSnippetState(from: original.id, to: updated.id)
            return updated
        } catch {
            lastError = error.localizedDescription
            return nil
        }
    }

    func deleteSnippet(_ snippet: CommandSnippet) {
        do {
            guard let sourceTool = readToolFileFromDisk(slug: snippet.toolSlug) else {
                return
            }

            let remaining = sourceTool.snippets.filter { $0.id != snippet.id }
            if remaining.isEmpty {
                if fileManager.fileExists(atPath: sourceTool.fileURL.path) {
                    try fileManager.removeItem(at: sourceTool.fileURL)
                }
            } else {
                try writeToolFile(slug: sourceTool.slug, toolName: sourceTool.name, snippets: remaining)
            }

            removeSnippetState(for: snippet.id)
            reload()
        } catch {
            lastError = error.localizedDescription
        }
    }

    func deleteTool(slug: String) {
        let existingSnippets = toolFile(for: slug)?.snippets ?? []
        let fileURL = toolFile(for: slug)?.fileURL ?? toolFileURL(for: slug)

        do {
            if fileManager.fileExists(atPath: fileURL.path) {
                try fileManager.removeItem(at: fileURL)
            }
            for snippet in existingSnippets {
                removeSnippetState(for: snippet.id)
            }
            if selectedToolSlug == slug {
                selectedToolSlug = nil
            }
            reload()
        } catch {
            lastError = error.localizedDescription
        }
    }

    func togglePin(_ snippet: CommandSnippet) {
        _ = updateSnippet(
            snippet,
            toolName: snippet.tool,
            title: snippet.title,
            command: snippet.command,
            note: snippet.note,
            isPinned: !snippet.isPinned
        )
    }

    /// Creates `directoryURL` and writes starter Markdown files only when `<slug>.md`
    /// does not already exist on disk. Returns the number of newly created files.
    @discardableResult
    func loadStarterPack() -> Int {
        do {
            try ensureDirectoryExists()
            var createdCount = 0

            for template in CommandStarterPack.files {
                let destination = toolFileURL(for: template.slug)
                guard !fileManager.fileExists(atPath: destination.path) else { continue }
                try template.markdown.write(to: destination, atomically: true, encoding: .utf8)
                createdCount += 1
            }

            reload()
            return createdCount
        } catch {
            lastError = error.localizedDescription
            return 0
        }
    }

    // MARK: - Copy & Session Parameter Memory

    @discardableResult
    func copy(_ snippet: CommandSnippet, renderedCommand: String? = nil) -> String {
        let resolved = renderedCommand ?? snippet.command
        pasteboardWriter(resolved)

        recentSnippetIDs.removeAll { $0 == snippet.id }
        recentSnippetIDs.insert(snippet.id, at: 0)
        if recentSnippetIDs.count > Self.maxRecentSnippetIDs {
            recentSnippetIDs.removeSubrange(Self.maxRecentSnippetIDs...)
        }
        defaults.set(recentSnippetIDs, forKey: Self.recentSnippetIDsKey)

        lastCopiedSnippetID = snippet.id
        return resolved
    }

    func rememberParamValues(_ values: [String: String], for snippetID: String) {
        savedParamsBySnippetID[snippetID] = values
    }

    func savedParamValues(for snippetID: String) -> [String: String] {
        savedParamsBySnippetID[snippetID] ?? [:]
    }

    // MARK: - Finder / System Actions

    func openCommandsFolder() {
        do {
            try ensureDirectoryExists()
            if autoWatch && isEnabled {
                startWatchingIfNeeded()
            }
        } catch {
            lastError = error.localizedDescription
        }
        NSWorkspace.shared.open(directoryURL)
    }

    func openToolFile(_ tool: CommandToolFile) {
        NSWorkspace.shared.open(tool.fileURL)
    }

    func openToolFile(slug: String) {
        if let tool = toolFile(for: slug) {
            openToolFile(tool)
            return
        }
        let fallbackURL = toolFileURL(for: slug)
        if fileManager.fileExists(atPath: fallbackURL.path) {
            NSWorkspace.shared.open(fallbackURL)
        }
    }

    func toolFile(for slug: String) -> CommandToolFile? {
        tools.first { $0.slug == slug }
    }

    // MARK: - Live Pasteboard

    nonisolated static func liveWritePasteboard(_ text: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }

    // MARK: - Directory Watching

    private func startWatchingIfNeeded() {
        guard autoWatch, isEnabled, watcherSource == nil else { return }
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: directoryURL.path, isDirectory: &isDirectory),
              isDirectory.boolValue else {
            return
        }

        let fd = open(directoryURL.path, O_EVTONLY)
        guard fd >= 0 else { return }

        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: [.write, .delete, .rename, .extend, .attrib],
            queue: DispatchQueue.global(qos: .utility)
        )

        source.setEventHandler { [weak self] in
            Task { @MainActor [weak self] in
                self?.scheduleDebouncedReload()
            }
        }

        source.setCancelHandler {
            close(fd)
        }

        watcherFileDescriptor = fd
        watcherSource = source
        source.resume()
    }

    private func stopWatching() {
        reloadDebounceTask?.cancel()
        reloadDebounceTask = nil

        if let source = watcherSource {
            watcherSource = nil
            watcherFileDescriptor = -1
            source.cancel()
        } else if watcherFileDescriptor >= 0 {
            close(watcherFileDescriptor)
            watcherFileDescriptor = -1
        }
    }

    private func scheduleDebouncedReload() {
        reloadDebounceTask?.cancel()
        reloadDebounceTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled else { return }
            self?.reload()
        }
    }

    // MARK: - Private File & State Helpers

    private func ensureDirectoryExists() throws {
        var isDirectory: ObjCBool = false
        if fileManager.fileExists(atPath: directoryURL.path, isDirectory: &isDirectory),
           isDirectory.boolValue {
            return
        }
        try fileManager.createDirectory(at: directoryURL, withIntermediateDirectories: true)
    }

    private func toolFileURL(for slug: String) -> URL {
        directoryURL.appendingPathComponent("\(slug).md")
    }

    private func readToolFileFromDisk(slug: String) -> CommandToolFile? {
        let fileURL = toolFileURL(for: slug)
        guard fileManager.fileExists(atPath: fileURL.path),
              let markdown = try? String(contentsOf: fileURL, encoding: .utf8) else {
            return nil
        }
        return CommandMarkdownCodec.parse(markdown: markdown, slug: slug, fileURL: fileURL)
    }

    private func writeToolFile(slug: String, toolName: String, snippets: [CommandSnippet]) throws {
        let fileURL = toolFileURL(for: slug)
        let markdown = CommandMarkdownCodec.serialize(toolName: toolName, snippets: snippets)
        try markdown.write(to: fileURL, atomically: true, encoding: .utf8)
    }

    private func normalizeNote(_ note: String?) -> String? {
        guard let trimmed = note?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }

    private func migrateSnippetState(from oldID: String, to newID: String) {
        guard oldID != newID else { return }

        if let saved = savedParamsBySnippetID.removeValue(forKey: oldID) {
            savedParamsBySnippetID[newID] = saved
        }

        if let recentIndex = recentSnippetIDs.firstIndex(of: oldID) {
            recentSnippetIDs.removeAll { $0 == oldID || $0 == newID }
            let clampedIndex = min(recentIndex, recentSnippetIDs.count)
            recentSnippetIDs.insert(newID, at: clampedIndex)
            defaults.set(recentSnippetIDs, forKey: Self.recentSnippetIDsKey)
        }

        if lastCopiedSnippetID == oldID {
            lastCopiedSnippetID = newID
        }
    }

    private func removeSnippetState(for snippetID: String) {
        savedParamsBySnippetID.removeValue(forKey: snippetID)
        let previousCount = recentSnippetIDs.count
        recentSnippetIDs.removeAll { $0 == snippetID }
        if recentSnippetIDs.count != previousCount {
            defaults.set(recentSnippetIDs, forKey: Self.recentSnippetIDsKey)
        }
        if lastCopiedSnippetID == snippetID {
            lastCopiedSnippetID = nil
        }
    }
}
