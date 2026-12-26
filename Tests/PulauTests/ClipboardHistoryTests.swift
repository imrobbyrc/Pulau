import AppKit
import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import Pulau

private final class ClipboardTestHarness {
    var changeCount = 0
    var text: String?
    var imageData: Data?
    var isConcealed = false
    var currentDate = Date(timeIntervalSince1970: 1_700_000_000)
    var frontmost = ClipboardSourceApp(bundleIdentifier: "com.apple.Safari", localizedName: "Safari")
    var writtenTexts: [String] = []
    var writtenImages: [Data] = []

    @MainActor
    func makeStore(defaults: UserDefaults) -> ClipboardHistoryStore {
        ClipboardHistoryStore(
            defaults: defaults,
            autoStartPolling: false,
            now: { self.currentDate },
            readPasteboard: {
                ClipboardPasteboardSnapshot(
                    changeCount: self.changeCount,
                    text: self.text,
                    isConcealed: self.isConcealed,
                    imageData: self.imageData
                )
            },
            writePasteboard: { newText in
                self.writtenTexts.append(newText)
                self.changeCount += 1
                self.text = newText
                self.imageData = nil
                self.isConcealed = false
                return self.changeCount
            },
            writeImagePasteboard: { newImage in
                self.writtenImages.append(newImage)
                self.changeCount += 1
                self.text = nil
                self.imageData = newImage
                self.isConcealed = false
                return self.changeCount
            },
            frontmostApp: { self.frontmost }
        )
    }

    func simulateCopy(
        _ newText: String?,
        concealed: Bool = false,
        bundleID: String? = "com.apple.Safari",
        appName: String? = "Safari",
        advanceSeconds: TimeInterval = 10
    ) {
        changeCount += 1
        text = newText
        imageData = nil
        isConcealed = concealed
        frontmost = ClipboardSourceApp(bundleIdentifier: bundleID, localizedName: appName)
        currentDate = currentDate.addingTimeInterval(advanceSeconds)
    }

    func simulateImageCopy(
        _ newImage: Data?,
        concealed: Bool = false,
        bundleID: String? = "com.apple.Preview",
        appName: String? = "Preview",
        advanceSeconds: TimeInterval = 10
    ) {
        changeCount += 1
        text = nil
        imageData = newImage
        isConcealed = concealed
        frontmost = ClipboardSourceApp(bundleIdentifier: bundleID, localizedName: appName)
        currentDate = currentDate.addingTimeInterval(advanceSeconds)
    }
}

@Suite @MainActor
struct ClipboardHistoryTests {
    private func freshDefaults() -> UserDefaults {
        let suite = "pulau.tests.clipboard.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return defaults
    }

    private func makeHarness() -> ClipboardTestHarness {
        ClipboardTestHarness()
    }

    @Test func defaultsToEnabledAndPersistsPreference() {
        let defaults = freshDefaults()
        let harness = makeHarness()
        let store = harness.makeStore(defaults: defaults)

        #expect(store.isEnabled)
        #expect(defaults.object(forKey: ClipboardHistoryStore.enabledKey) as? Bool == true)

        store.isEnabled = false
        #expect(defaults.bool(forKey: ClipboardHistoryStore.enabledKey) == false)

        let reloaded = harness.makeStore(defaults: defaults)
        #expect(reloaded.isEnabled == false)
    }

    @Test func capturesNewItemsWithSourceAppNewestFirst() {
        let harness = makeHarness()
        let store = harness.makeStore(defaults: freshDefaults())

        // Baseline pasteboard state before polling should not be captured.
        store.pollOnce()
        #expect(store.items.isEmpty)

        harness.simulateCopy(
            "  first\n\tclip   here  ",
            bundleID: "com.apple.Safari",
            appName: "Safari"
        )
        store.pollOnce()

        harness.simulateCopy(
            "second clip",
            bundleID: "com.apple.dt.Xcode",
            appName: "Xcode"
        )
        store.pollOnce()

        // Polling again without changeCount advancing is a no-op.
        store.pollOnce()

        #expect(store.items.count == 2)
        #expect(store.items[0].text == "second clip")
        #expect(store.items[0].sourceBundleID == "com.apple.dt.Xcode")
        #expect(store.items[0].sourceAppName == "Xcode")
        #expect(store.items[1].text == "  first\n\tclip   here  ")
        #expect(store.items[1].preview == "first clip here")
        #expect(store.items[1].sourceBundleID == "com.apple.Safari")
        #expect(store.items[1].sourceAppName == "Safari")
    }

    @Test func enforcesMaxFiveItemsEvictingOldest() {
        let harness = makeHarness()
        let store = harness.makeStore(defaults: freshDefaults())

        for index in 1...6 {
            harness.simulateCopy("clip-\(index)")
            store.pollOnce()
        }

        #expect(store.items.count == ClipboardHistoryStore.maxItems)
        #expect(store.items.map(\.text) == ["clip-6", "clip-5", "clip-4", "clip-3", "clip-2"])
    }

    @Test func deduplicatesIdenticalTextByMovingToTop() {
        let harness = makeHarness()
        let store = harness.makeStore(defaults: freshDefaults())

        harness.simulateCopy("alpha", bundleID: "com.apple.Safari", appName: "Safari")
        store.pollOnce()
        let originalAlphaID = store.items[0].id

        harness.simulateCopy("beta", bundleID: "com.apple.Terminal", appName: "Terminal")
        store.pollOnce()

        harness.simulateCopy("alpha", bundleID: "com.apple.Notes", appName: "Notes")
        store.pollOnce()

        #expect(store.items.count == 2)
        #expect(store.items.map(\.text) == ["alpha", "beta"])
        #expect(store.items[0].id == originalAlphaID)
        #expect(store.items[0].sourceBundleID == "com.apple.Notes")
        #expect(store.items[0].sourceAppName == "Notes")
    }

    @Test func skipsConcealedEmptyWhitespaceAndOversizedItems() {
        let harness = makeHarness()
        let store = harness.makeStore(defaults: freshDefaults())

        harness.simulateCopy("super-secret-password", concealed: true)
        store.pollOnce()

        harness.simulateCopy("")
        store.pollOnce()

        harness.simulateCopy("   \n\t  ")
        store.pollOnce()

        harness.simulateCopy(nil)
        store.pollOnce()

        let oversized = String(repeating: "x", count: ClipboardHistoryStore.maxCharacters + 1)
        harness.simulateCopy(oversized)
        store.pollOnce()

        #expect(store.items.isEmpty)

        // Exact maxCharacters boundary is allowed.
        let maxAllowed = String(repeating: "y", count: ClipboardHistoryStore.maxCharacters)
        harness.simulateCopy(maxAllowed)
        store.pollOnce()
        #expect(store.items.count == 1)
        #expect(store.items[0].text.count == ClipboardHistoryStore.maxCharacters)
    }

    @Test func concealedTypesMatchStandardMarkers() {
        #expect(ClipboardConcealedTypes.containsConcealed([ClipboardConcealedTypes.concealedType]))
        #expect(ClipboardConcealedTypes.containsConcealed([ClipboardConcealedTypes.transientType]))
        #expect(ClipboardConcealedTypes.containsConcealed([ClipboardConcealedTypes.autoGeneratedType]))
        #expect(ClipboardConcealedTypes.containsConcealed([ClipboardConcealedTypes.onePasswordType]))
        #expect(!ClipboardConcealedTypes.containsConcealed([.string]))
        #expect(!ClipboardConcealedTypes.containsConcealed(nil))
    }

    @Test func recopyPreservesOriginalSourceAppAcrossSubsequentPoll() {
        let harness = makeHarness()
        let store = harness.makeStore(defaults: freshDefaults())

        harness.simulateCopy("first", bundleID: "com.apple.Safari", appName: "Safari")
        store.pollOnce()

        harness.simulateCopy("second", bundleID: "com.apple.Terminal", appName: "Terminal")
        store.pollOnce()

        let originalFirst = store.items[1]
        // Simulate Pulau being frontmost when the user clicks a row to re-copy.
        harness.frontmost = ClipboardSourceApp(bundleIdentifier: "dev.pulau.app", localizedName: "Pulau")
        harness.currentDate = harness.currentDate.addingTimeInterval(30)

        store.copy(originalFirst)

        #expect(harness.writtenTexts == ["first"])
        #expect(store.lastCopiedID == originalFirst.id)
        #expect(store.items.map(\.text) == ["first", "second"])
        #expect(store.items[0].sourceBundleID == "com.apple.Safari")
        #expect(store.items[0].sourceAppName == "Safari")
        #expect(store.items[0].copiedAt == harness.currentDate)

        // Next poll must NOT see the self-written changeCount as a new copy from Pulau.
        store.pollOnce()
        #expect(store.items[0].sourceBundleID == "com.apple.Safari")
        #expect(store.items[0].sourceAppName == "Safari")
    }

    @Test func disablingClearsHistoryAndStopsCapturingUntilReenabled() {
        let harness = makeHarness()
        let store = harness.makeStore(defaults: freshDefaults())

        harness.simulateCopy("before-disable")
        store.pollOnce()
        store.copy(store.items[0])
        #expect(store.items.count == 1)
        #expect(store.lastCopiedID != nil)

        store.isEnabled = false
        #expect(store.items.isEmpty)
        #expect(store.lastCopiedID == nil)

        harness.simulateCopy("copied-while-disabled")
        store.pollOnce()
        #expect(store.items.isEmpty)

        // Re-enabling sets baseline to current pasteboard so the disabled-period copy is not captured.
        store.isEnabled = true
        store.pollOnce()
        #expect(store.items.isEmpty)

        harness.simulateCopy("after-reenable")
        store.pollOnce()
        #expect(store.items.map(\.text) == ["after-reenable"])
    }

    @Test func removeAndClearAllUpdateItemsAndLastCopiedID() {
        let harness = makeHarness()
        let store = harness.makeStore(defaults: freshDefaults())

        harness.simulateCopy("one")
        store.pollOnce()
        harness.simulateCopy("two")
        store.pollOnce()
        harness.simulateCopy("three")
        store.pollOnce()

        let middle = store.items[1]
        store.copy(middle)
        #expect(store.lastCopiedID == middle.id)

        store.remove(store.items[0])
        #expect(store.items.map(\.text) == ["three", "one"])
        #expect(store.lastCopiedID == nil)

        store.clearAll()
        #expect(store.items.isEmpty)
        #expect(store.lastCopiedID == nil)
    }

    @Test func bitwardenCopyMarksPasteboardAsConcealed() {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()

        let store = BitwardenVaultStore(defaults: freshDefaults())
        let item = BitwardenVaultItem(
            id: "bw-1",
            name: "Example",
            username: "user@example.com",
            password: "vault-password",
            totp: nil,
            uri: nil,
            isFavorite: false
        )
        store.copy(.password, of: item)

        #expect(pasteboard.string(forType: .string) == "vault-password")
        #expect(ClipboardConcealedTypes.containsConcealed(pasteboard.types))
        #expect(ClipboardHistoryStore.livePasteboardSnapshot().isConcealed)
        #expect(ClipboardHistoryStore.livePasteboardSnapshot().text == nil)

        pasteboard.clearContents()
    }

    @Test func relativeTimeFormatsCompactLabels() {
        let base = Date(timeIntervalSince1970: 1_700_000_000)
        #expect(ClipboardHistoryView.relativeTime(from: base, to: base) == "now")
        #expect(ClipboardHistoryView.relativeTime(from: base, to: base.addingTimeInterval(59)) == "now")
        #expect(ClipboardHistoryView.relativeTime(from: base, to: base.addingTimeInterval(60)) == "1m")
        #expect(ClipboardHistoryView.relativeTime(from: base, to: base.addingTimeInterval(15 * 60)) == "15m")
        #expect(ClipboardHistoryView.relativeTime(from: base, to: base.addingTimeInterval(2 * 3_600)) == "2h")
        #expect(ClipboardHistoryView.relativeTime(from: base, to: base.addingTimeInterval(3 * 86_400)) == "3d")
    }

    @Test func hexColorParserSupportsShortLongAlphaAndRejectsInvalidStrings() throws {
        let short = try #require(ClipboardHexColor.parse("  #f0a\n"))
        #expect(short.red == 1.0)
        #expect(short.green == 0.0)
        #expect(abs(short.blue - (Double(0xAA) / 255.0)) < 0.0001)
        #expect(short.alpha == 1.0)
        #expect(short.normalized == "#FF00AA")

        let standard = try #require(ClipboardHexColor.parse("#3B82F6"))
        #expect(abs(standard.red - (Double(0x3B) / 255.0)) < 0.0001)
        #expect(abs(standard.green - (Double(0x82) / 255.0)) < 0.0001)
        #expect(abs(standard.blue - (Double(0xF6) / 255.0)) < 0.0001)
        #expect(standard.alpha == 1.0)
        #expect(standard.normalized == "#3B82F6")

        let withAlpha = try #require(ClipboardHexColor.parse("#3B82F680"))
        #expect(abs(withAlpha.red - (Double(0x3B) / 255.0)) < 0.0001)
        #expect(abs(withAlpha.green - (Double(0x82) / 255.0)) < 0.0001)
        #expect(abs(withAlpha.blue - (Double(0xF6) / 255.0)) < 0.0001)
        #expect(abs(withAlpha.alpha - (Double(0x80) / 255.0)) < 0.0001)
        #expect(withAlpha.normalized == "#3B82F680")

        let invalidSamples = [
            "",
            "#",
            "3B82F6",
            "#12",
            "#1234",
            "#12345",
            "#1234567",
            "#123456789",
            "#GGGGGG",
            "#3B 82F6",
            "rgb(59, 130, 246)",
        ]
        for sample in invalidSamples {
            #expect(ClipboardHexColor.parse(sample) == nil)
        }

        let colorItem = ClipboardItem(text: "#3B82F6", copiedAt: Date(timeIntervalSince1970: 1_700_000_000))
        #expect(colorItem.hexColor == standard)
        #expect(!colorItem.isImage)
        let plainItem = ClipboardItem(text: "hello", copiedAt: Date(timeIntervalSince1970: 1_700_000_000))
        #expect(plainItem.hexColor == nil)
    }

    @Test func capturesDeduplicatesAndRecopiesImageClipsPreservingSourceApp() throws {
        let harness = makeHarness()
        let store = harness.makeStore(defaults: freshDefaults())

        let pngData = try makeTestPNGData(width: 4, height: 4, red: 59, green: 130, blue: 246)

        // Concealed and corrupt image payloads are ignored.
        harness.simulateImageCopy(pngData, concealed: true)
        store.pollOnce()
        harness.simulateImageCopy(Data("not-an-image".utf8))
        store.pollOnce()
        #expect(store.items.isEmpty)

        // Capture a valid 4×4 PNG image clip.
        harness.simulateImageCopy(pngData, bundleID: "com.apple.Preview", appName: "Preview")
        store.pollOnce()

        #expect(store.items.count == 1)
        let captured = store.items[0]
        #expect(captured.isImage)
        #expect(captured.hexColor == nil)
        #expect(captured.preview == "Image · 4×4")
        #expect(captured.text == "4×4 Image")
        #expect(captured.sourceBundleID == "com.apple.Preview")
        #expect(captured.sourceAppName == "Preview")

        guard case let .image(storedPNG, thumbnailData, width, height) = captured.kind else {
            Issue.record("Expected captured item to be an image")
            return
        }
        #expect(width == 4)
        #expect(height == 4)
        #expect(storedPNG == pngData)
        #expect(!thumbnailData.isEmpty)
        #expect(CGImageSourceCreateWithData(thumbnailData as CFData, nil) != nil)

        // Copy text so the image moves to index 1, then copy the identical PNG again to test deduplication.
        harness.simulateCopy("between", bundleID: "com.apple.Terminal", appName: "Terminal")
        store.pollOnce()
        #expect(store.items.count == 2)
        #expect(store.items[1].id == captured.id)

        harness.simulateImageCopy(pngData, bundleID: "com.apple.Safari", appName: "Safari")
        store.pollOnce()
        #expect(store.items.count == 2)
        #expect(store.items[0].id == captured.id)
        #expect(store.items[0].sourceBundleID == "com.apple.Safari")
        #expect(store.items[0].sourceAppName == "Safari")

        // Move image to index 1, then re-copy via store.copy while Pulau is frontmost.
        harness.simulateCopy("top-text", bundleID: "com.apple.Notes", appName: "Notes")
        store.pollOnce()
        let imageToRecopy = store.items[1]
        harness.frontmost = ClipboardSourceApp(bundleIdentifier: "dev.pulau.app", localizedName: "Pulau")
        harness.currentDate = harness.currentDate.addingTimeInterval(25)

        store.copy(imageToRecopy)

        #expect(harness.writtenImages == [pngData])
        #expect(store.lastCopiedID == imageToRecopy.id)
        #expect(store.items[0].id == imageToRecopy.id)
        #expect(store.items[0].sourceBundleID == "com.apple.Safari")
        #expect(store.items[0].sourceAppName == "Safari")
        #expect(store.items[0].copiedAt == harness.currentDate)

        // Subsequent poll must not overwrite source app with Pulau.
        store.pollOnce()
        #expect(store.items[0].sourceBundleID == "com.apple.Safari")
        #expect(store.items[0].sourceAppName == "Safari")
    }

    private func makeTestPNGData(
        width: Int,
        height: Int,
        red: UInt8,
        green: UInt8,
        blue: UInt8
    ) throws -> Data {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue
        let context = try #require(
            CGContext(
                data: nil,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width * 4,
                space: colorSpace,
                bitmapInfo: bitmapInfo
            )
        )
        context.setFillColor(
            red: CGFloat(red) / 255.0,
            green: CGFloat(green) / 255.0,
            blue: CGFloat(blue) / 255.0,
            alpha: 1.0
        )
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let image = try #require(context.makeImage())

        let data = NSMutableData()
        let destination = try #require(
            CGImageDestinationCreateWithData(
                data as CFMutableData,
                UTType.png.identifier as CFString,
                1,
                nil
            )
        )
        CGImageDestinationAddImage(destination, image, nil)
        #expect(CGImageDestinationFinalize(destination))
        return data as Data
    }
}
