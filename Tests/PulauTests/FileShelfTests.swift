import Foundation
import Testing
@testable import Pulau

private final class ShelfTestHarness {
    var existingFiles: [URL: (size: Int64?, isDirectory: Bool)] = [:]
    var currentDate = Date(timeIntervalSince1970: 1_700_000_000)

    func registerFile(
        _ path: String,
        size: Int64? = 2_048,
        isDirectory: Bool = false
    ) -> URL {
        let url = URL(fileURLWithPath: path).standardizedFileURL
        existingFiles[url] = (size: size, isDirectory: isDirectory)
        return url
    }

    func removeFile(_ url: URL) {
        existingFiles.removeValue(forKey: url.standardizedFileURL)
    }

    func advance(seconds: TimeInterval = 10) {
        currentDate = currentDate.addingTimeInterval(seconds)
    }

    @MainActor
    func makeStore(defaults: UserDefaults) -> FileShelfStore {
        FileShelfStore(
            defaults: defaults,
            now: { self.currentDate },
            fileExists: { self.existingFiles[$0.standardizedFileURL] != nil },
            fileMetadata: { self.existingFiles[$0.standardizedFileURL] ?? (size: nil, isDirectory: false) }
        )
    }
}

@Suite @MainActor
struct FileShelfTests {
    private func freshDefaults() -> UserDefaults {
        let suite = "pulau.tests.shelf.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return defaults
    }

    @Test func defaultsToEnabledAndPersistsPreference() {
        let defaults = freshDefaults()
        let harness = ShelfTestHarness()
        let store = harness.makeStore(defaults: defaults)

        #expect(store.isEnabled)
        #expect(defaults.object(forKey: FileShelfStore.enabledKey) as? Bool == true)

        store.isEnabled = false
        #expect(defaults.bool(forKey: FileShelfStore.enabledKey) == false)

        let reloaded = harness.makeStore(defaults: defaults)
        #expect(reloaded.isEnabled == false)
    }

    @Test func addsValidFilesNewestFirstWithFormattedMetadata() {
        let harness = ShelfTestHarness()
        let store = harness.makeStore(defaults: freshDefaults())

        let first = harness.registerFile("/tmp/shelf/report.pdf", size: 4_096, isDirectory: false)
        let folder = harness.registerFile("/tmp/shelf/Assets", size: nil, isDirectory: true)
        let unsized = harness.registerFile("/tmp/shelf/unknown.bin", size: nil, isDirectory: false)

        let addedFirst = store.add([first])
        harness.advance(seconds: 15)
        let addedFolder = store.add([folder])
        harness.advance(seconds: 15)
        let addedUnsized = store.add([unsized])

        #expect(addedFirst == 1)
        #expect(addedFolder == 1)
        #expect(addedUnsized == 1)
        #expect(store.items.map(\.url) == [unsized, folder, first])
        #expect(store.items.map(\.name) == ["unknown.bin", "Assets", "report.pdf"])

        #expect(store.items[0].formattedSize == nil)
        #expect(store.items[1].isDirectory == true)
        #expect(store.items[1].formattedSize == "Folder")
        #expect(store.items[2].fileSize == 4_096)
        #expect(
            store.items[2].formattedSize
                == ByteCountFormatter.string(fromByteCount: 4_096, countStyle: .file)
        )
    }

    @Test func deduplicatesExistingURLsByMovingToTopAndCollapsesBatchDuplicates() {
        let harness = ShelfTestHarness()
        let store = harness.makeStore(defaults: freshDefaults())

        let alpha = harness.registerFile("/tmp/shelf/alpha.txt", size: 512)
        let beta = harness.registerFile("/tmp/shelf/beta.txt", size: 1_024)

        let batchCount = store.add([alpha, beta, alpha])
        #expect(batchCount == 2)
        #expect(store.items.map(\.url) == [alpha, beta])

        let originalBetaID = store.items[1].id
        let originalBetaDate = store.items[1].addedAt

        // Update metadata and re-add via a non-standardized path pointing to the same file.
        harness.existingFiles[beta] = (size: 8_192, isDirectory: false)
        harness.advance(seconds: 30)
        let nonStandardBeta = URL(fileURLWithPath: "/tmp/shelf/nested/../beta.txt")

        let readdedCount = store.add([nonStandardBeta])
        #expect(readdedCount == 1)
        #expect(store.items.count == 2)
        #expect(store.items.map(\.url) == [beta, alpha])
        #expect(store.items[0].id == originalBetaID)
        #expect(store.items[0].fileSize == 8_192)
        #expect(store.items[0].addedAt > originalBetaDate)
    }

    @Test func ignoresMissingAndNonFileURLs() {
        let harness = ShelfTestHarness()
        let store = harness.makeStore(defaults: freshDefaults())

        let existing = harness.registerFile("/tmp/shelf/valid.png", size: 2_000)
        let missing = URL(fileURLWithPath: "/tmp/shelf/does-not-exist.png")
        let remote = URL(string: "https://example.com/file.png")!

        let accepted = store.add([missing, remote, existing])
        #expect(accepted == 1)
        #expect(store.items.map(\.url) == [existing])

        let rejected = store.add([missing, remote])
        #expect(rejected == 0)
        #expect(store.items.count == 1)
    }

    @Test func enforcesMaxTwelveItemsCap() {
        let harness = ShelfTestHarness()
        let store = harness.makeStore(defaults: freshDefaults())

        for index in 1...15 {
            let url = harness.registerFile("/tmp/shelf/file-\(index).txt", size: Int64(index * 100))
            harness.advance(seconds: 1)
            store.add([url])
        }

        #expect(store.items.count == FileShelfStore.maxItems)
        let expectedNames = (4...15).reversed().map { "file-\($0).txt" }
        #expect(store.items.map(\.name) == expectedNames)
    }

    @Test func pruneMissingRemovesDeletedFilesOnly() {
        let harness = ShelfTestHarness()
        let store = harness.makeStore(defaults: freshDefaults())

        let keepA = harness.registerFile("/tmp/shelf/keep-a.txt")
        let gone = harness.registerFile("/tmp/shelf/gone.txt")
        let keepB = harness.registerFile("/tmp/shelf/keep-b.txt")

        store.add([keepA, gone, keepB])
        #expect(store.items.count == 3)

        harness.removeFile(gone)
        store.pruneMissing()

        #expect(store.items.map(\.url) == [keepA, keepB])
    }

    @Test func removeAndClearAllUpdateItems() {
        let harness = ShelfTestHarness()
        let store = harness.makeStore(defaults: freshDefaults())

        let one = harness.registerFile("/tmp/shelf/one.txt")
        let two = harness.registerFile("/tmp/shelf/two.txt")
        let three = harness.registerFile("/tmp/shelf/three.txt")

        store.add([one, two, three])
        #expect(store.items.count == 3)

        let middle = store.items[1]
        store.remove(middle)
        #expect(store.items.map(\.url) == [one, three])

        store.clearAll()
        #expect(store.items.isEmpty)
    }

    @Test func disablingClearsItemsImmediatelyAndBlocksAddingUntilReenabled() {
        let harness = ShelfTestHarness()
        let store = harness.makeStore(defaults: freshDefaults())

        let first = harness.registerFile("/tmp/shelf/first.txt")
        let whileDisabled = harness.registerFile("/tmp/shelf/disabled.txt")
        let afterReenable = harness.registerFile("/tmp/shelf/reenabled.txt")

        store.add([first])
        #expect(store.items.count == 1)

        store.isEnabled = false
        #expect(store.items.isEmpty)

        let blockedCount = store.add([whileDisabled])
        #expect(blockedCount == 0)
        #expect(store.items.isEmpty)

        store.isEnabled = true
        let acceptedCount = store.add([afterReenable])
        #expect(acceptedCount == 1)
        #expect(store.items.map(\.url) == [afterReenable])
    }

    @Test func liveFileMetadataReadsRealFileAndDirectory() throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("pulau-shelf-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let fileURL = tempRoot.appendingPathComponent("sample.txt")
        let payload = Data("hello shelf".utf8)
        try payload.write(to: fileURL)

        let fileMeta = FileShelfStore.liveFileMetadata(for: fileURL)
        #expect(fileMeta.isDirectory == false)
        #expect(fileMeta.size == Int64(payload.count))

        let dirMeta = FileShelfStore.liveFileMetadata(for: tempRoot)
        #expect(dirMeta.isDirectory == true)
        #expect(dirMeta.size == nil)
    }
}
