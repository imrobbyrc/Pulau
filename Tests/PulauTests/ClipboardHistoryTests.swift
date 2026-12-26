import AppKit
import Foundation
import Testing
@testable import Pulau

private final class ClipboardTestHarness {
    var changeCount = 0
    var text: String?
    var isConcealed = false
    var currentDate = Date(timeIntervalSince1970: 1_700_000_000)
    var frontmost = ClipboardSourceApp(bundleIdentifier: "com.apple.Safari", localizedName: "Safari")
    var writtenTexts: [String] = []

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
                    isConcealed: self.isConcealed
                )
            },
            writePasteboard: { newText in
                self.writtenTexts.append(newText)
                self.changeCount += 1
                self.text = newText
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
}
