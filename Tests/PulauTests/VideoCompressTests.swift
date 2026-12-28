import AVFoundation
import XCTest
@testable import Pulau

final class VideoCompressTests: XCTestCase {
    private func url(_ path: String) -> URL {
        URL(fileURLWithPath: path)
    }

    func testOnlyKnownVideoExtensionsAreAccepted() {
        XCTAssertTrue(VideoCompressPlan.isAcceptedFile(url("/tmp/clip.mp4")))
        XCTAssertTrue(VideoCompressPlan.isAcceptedFile(url("/tmp/clip.MOV")))
        XCTAssertTrue(VideoCompressPlan.isAcceptedFile(url("/tmp/clip.m4v")))
        XCTAssertFalse(VideoCompressPlan.isAcceptedFile(url("/tmp/clip.mkv")))
        XCTAssertFalse(VideoCompressPlan.isAcceptedFile(url("/tmp/clip.avi")))
        XCTAssertFalse(VideoCompressPlan.isAcceptedFile(url("/tmp/notes.txt")))
    }

    func testOutputURLSitsNextToSourceWithPresetExtension() {
        let output = VideoCompressPlan.outputURL(
            for: url("/Movies/holiday.mp4"),
            preset: .hevc1080,
            fileExists: { _ in false }
        )
        XCTAssertEqual(output.deletingLastPathComponent().path, "/Movies")
        XCTAssertEqual(output.lastPathComponent, "holiday-compressed.mp4")
    }

    func testOutputURLBumpsSuffixOnConflicts() {
        let occupied = Set([
            "/Movies/holiday-compressed.mp4",
            "/Movies/holiday-compressed-2.mp4",
        ])
        let output = VideoCompressPlan.outputURL(
            for: url("/Movies/holiday.mp4"),
            preset: .hevc1080,
            fileExists: { occupied.contains($0.path) }
        )
        XCTAssertEqual(output.lastPathComponent, "holiday-compressed-3.mp4")
    }

    func testQueueCapBoundsFolderDrops() {
        let urls = (1...20).map { url("/Movies/clip\($0).mp4") }
        let accepted = VideoCompressPlan.acceptedQueuedURLs(urls, preset: .veryFast720)
        XCTAssertEqual(accepted.count, VideoCompressPlan.maximumQueuedJobs)
    }

    func testNonVideoFilesAreFilteredFromDrops() {
        let mixed = [url("/Movies/clip.mp4"), url("/Documents/tax.pdf"), url("/Movies/clip.mkv")]
        let accepted = VideoCompressPlan.acceptedQueuedURLs(mixed, preset: .veryFast720)
        XCTAssertEqual(accepted, [url("/Movies/clip.mp4").standardizedFileURL])
    }

    func testPresetMetadataMatchesExportTargets() {
        // All tiers mux into MP4; HEVC tiers use the HEVC codec.
        for preset in VideoCompressPreset.allCases {
            XCTAssertEqual(preset.fileExtension, "mp4", "\(preset.rawValue)")
            XCTAssertEqual(preset.outputFileType, .mp4, "\(preset.rawValue)")
        }
        XCTAssertEqual(VideoCompressPreset.allCases.count, 7)
        XCTAssertEqual(VideoCompressPreset.highlyCompressed480.codec, .hevc)
        XCTAssertEqual(VideoCompressPreset.p480.codec, .h264)
        XCTAssertEqual(VideoCompressPreset.p576.targetHeight, 576)
        XCTAssertEqual(VideoCompressPreset.highlyCompressed480.targetHeight, 480)
        XCTAssertNil(VideoCompressPreset.hevcHQ.targetHeight)
        XCTAssertTrue(VideoCompressPreset.highlyCompressed480.bitsPerPixel < VideoCompressPreset.p480.bitsPerPixel)
        XCTAssertTrue(VideoCompressPreset.hevcHQ.bitsPerPixel > VideoCompressPreset.hevc1080.bitsPerPixel)
    }

    func testScaledSizePreservesAspectAndNeverUpscales() {
        // 16:9 caps at the target height.
        let hd = VideoCompressPlan.scaledSize(sourceWidth: 3840, sourceHeight: 2160, targetHeight: 1080)
        XCTAssertEqual(hd.width, 1920)
        XCTAssertEqual(hd.height, 1080)
        // 4:3 source is already shorter than the cap: untouched.
        let square = VideoCompressPlan.scaledSize(sourceWidth: 1440, sourceHeight: 1080, targetHeight: 1080)
        XCTAssertEqual(square.width, 1440)
        XCTAssertEqual(square.height, 1080)
        // Portrait caps its height budget: 720p target → 404×720 (even).
        let portrait = VideoCompressPlan.scaledSize(sourceWidth: 1080, sourceHeight: 1920, targetHeight: 720)
        XCTAssertEqual(portrait.width, 404)
        XCTAssertEqual(portrait.height, 720)
        // Odd dimensions come out even.
        let odd = VideoCompressPlan.scaledSize(sourceWidth: 853, sourceHeight: 479, targetHeight: 720)
        XCTAssertEqual(odd.width % 2, 0)
        XCTAssertEqual(odd.height % 2, 0)
    }

    func testEncodedSizeMatchesNaturalOrientationForLandscapeAndRotatedPortrait() {
        let natural = CGSize(width: 1920, height: 1080)

        // Landscape (identity) keeps display and encoded dimensions identical.
        let landscape = VideoCompressPlan.encodedSize(
            naturalSize: natural,
            preferredTransform: .identity,
            targetHeight: 720
        )
        XCTAssertEqual(landscape.width, 1280)
        XCTAssertEqual(landscape.height, 720)

        // 180° rotated landscape stays in natural orientation without swapping.
        let rotated180 = CGAffineTransform(a: -1, b: 0, c: 0, d: -1, tx: 1920, ty: 1080)
        let upsideDown = VideoCompressPlan.encodedSize(
            naturalSize: natural,
            preferredTransform: rotated180,
            targetHeight: 720
        )
        XCTAssertEqual(upsideDown.width, 1280)
        XCTAssertEqual(upsideDown.height, 720)

        // 90° clockwise iPhone portrait clip: display is 1080×1920 → scaled display
        // is 404×720 → encoded frames stay in natural (pre-transform) 720×404.
        let rotated90 = CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: 1080, ty: 0)
        let portrait90 = VideoCompressPlan.encodedSize(
            naturalSize: natural,
            preferredTransform: rotated90,
            targetHeight: 720
        )
        XCTAssertEqual(portrait90.width, 720)
        XCTAssertEqual(portrait90.height, 404)

        // 270° clockwise (-90°) portrait clip behaves identically.
        let rotated270 = CGAffineTransform(a: 0, b: -1, c: 1, d: 0, tx: 0, ty: 1920)
        let portrait270 = VideoCompressPlan.encodedSize(
            naturalSize: natural,
            preferredTransform: rotated270,
            targetHeight: 720
        )
        XCTAssertEqual(portrait270.width, 720)
        XCTAssertEqual(portrait270.height, 404)

        // Uncapped preset (hevcHQ) preserves natural dimensions for rotated portrait.
        let portraitHQ = VideoCompressPlan.encodedSize(
            naturalSize: natural,
            preferredTransform: rotated90,
            targetHeight: nil
        )
        XCTAssertEqual(portraitHQ.width, 1920)
        XCTAssertEqual(portraitHQ.height, 1080)
    }

    @MainActor
    func testEnqueuingDuplicateURLsProducesDistinctOutputURLs() {
        let suiteName = "VideoCompressTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = VideoCompressStore(defaults: defaults)
        let directory = "/tmp/pulau-video-test-\(UUID().uuidString)"
        let clip = url("\(directory)/clip.mp4")

        // Dropping the same file twice in one batch reserves distinct outputs.
        store.enqueue([clip, clip])
        XCTAssertEqual(store.current?.output.lastPathComponent, "clip-compressed.mp4")
        XCTAssertEqual(store.queue.count, 1)
        XCTAssertEqual(store.queue.first?.output.lastPathComponent, "clip-compressed-2.mp4")

        // A subsequent drop while current + queued are active avoids both reserved outputs.
        store.enqueue([clip, url("\(directory)/clip.mov")])
        XCTAssertEqual(store.queue.count, 3)
        XCTAssertEqual(store.queue[1].output.lastPathComponent, "clip-compressed-3.mp4")
        XCTAssertEqual(store.queue[2].output.lastPathComponent, "clip-compressed-4.mp4")

        if let currentID = store.current?.id {
            store.cancel(jobID: currentID)
        }
    }

    func testTargetBitrateScalesAndClamps() {
        let normal = VideoCompressPlan.targetBitrate(
            bitsPerPixel: 0.031, width: 1920, height: 1080, frameRate: 30
        )
        XCTAssertEqual(normal, Int(0.031 * 1920 * 1080 * 30))
        let tiny = VideoCompressPlan.targetBitrate(
            bitsPerPixel: 0.02, width: 640, height: 360, frameRate: 8
        )
        XCTAssertEqual(tiny, 350_000, "floor keeps ultra-low sources encodable")
        let huge = VideoCompressPlan.targetBitrate(
            bitsPerPixel: 0.052, width: 3840, height: 2160, frameRate: 120
        )
        XCTAssertEqual(huge, min(60_000_000, Int(0.052 * 3840 * 2160 * 120)))
    }

    @MainActor
    func testDisabledStoreIgnoresDropsAndPersistsToggle() {
        let suiteName = "VideoCompressTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        defaults.set(false, forKey: VideoCompressStore.enabledKey)

        let store = VideoCompressStore(defaults: defaults)
        XCTAssertFalse(store.isEnabled)
        store.enqueue([url("/Movies/clip.mp4")])
        XCTAssertNil(store.current)
        XCTAssertTrue(store.queue.isEmpty)

        // Re-enabling must not start stale jobs; only new drops enqueue.
        store.isEnabled = true
        XCTAssertTrue(store.queue.isEmpty)
        XCTAssertEqual(defaults.bool(forKey: VideoCompressStore.enabledKey), true)
    }

    @MainActor
    func testUnknownPersistedPresetFallsBackToDefault() {
        let suiteName = "VideoCompressTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        defaults.set("balanced1080", forKey: VideoCompressStore.presetKey)

        let store = VideoCompressStore(defaults: defaults)
        XCTAssertEqual(store.selectedPreset, .hevc1080)
    }

    func testCompressJobDelayRuleMirrorsAgentRequestRule() {
        // Compress progress (250) holds the surface against notifications and
        // battery alerts, but quota alerts (300) still preempt it.
        XCTAssertTrue(IslandContentScheduler.shouldDelayNotification(
            agentRequestActive: false, compressActive: true, incoming: .alertNotification
        ))
        XCTAssertTrue(IslandContentScheduler.shouldDelayNotification(
            agentRequestActive: false, compressActive: true, incoming: .batteryAlert
        ))
        XCTAssertTrue(IslandContentScheduler.shouldDelayNotification(
            agentRequestActive: false, compressActive: true, incoming: .reminderNotification
        ))
        XCTAssertFalse(IslandContentScheduler.shouldDelayNotification(
            agentRequestActive: false, compressActive: true, incoming: .quotaAlert
        ))
        XCTAssertFalse(IslandContentScheduler.shouldDelayNotification(
            agentRequestActive: false, compressActive: false, incoming: .alertNotification
        ))
        XCTAssertTrue(IslandContentPriority.compressProgress.rawValue > IslandContentPriority.alertNotification.rawValue)
        XCTAssertTrue(IslandContentPriority.compressProgress.rawValue < IslandContentPriority.quotaAlert.rawValue)
    }

    func testFileDragDelaysAllNotifications() {
        // A drag targeting the dropzone owns the surface; presenting over it
        // would cancel the drag session before the drop lands.
        XCTAssertTrue(IslandContentScheduler.shouldDelayNotification(
            agentRequestActive: false, compressActive: false, dropTargeted: true, incoming: .reminderNotification
        ))
        XCTAssertTrue(IslandContentScheduler.shouldDelayNotification(
            agentRequestActive: false, compressActive: false, dropTargeted: true, incoming: .alertNotification
        ))
        XCTAssertTrue(IslandContentScheduler.shouldDelayNotification(
            agentRequestActive: false, compressActive: false, dropTargeted: true, incoming: .quotaAlert
        ))
        XCTAssertFalse(IslandContentScheduler.shouldDelayNotification(
            agentRequestActive: false, compressActive: false, dropTargeted: false, incoming: .reminderNotification
        ))
    }

    @MainActor
    func testPresenterPresentsAndClearsCompressCard() {
        let presenter = BannerPresenter()
        let job = VideoCompressJob(
            id: UUID(),
            source: url("/Movies/clip.mp4"),
            output: url("/Movies/clip-compressed.mov"),
            preset: .hevc1080,
            sourceBytes: 1_000
        )

        presenter.presentCompress(job)
        XCTAssertEqual(presenter.compressJob, job)
        XCTAssertTrue(presenter.hasImportantContent)
        XCTAssertEqual(presenter.activeContentDescriptor, IslandContentRegistry.compressProgress)
        XCTAssertEqual(presenter.presentationHeight, presenter.measuredCompressHeight ?? 190)

        presenter.updateMeasuredCompressHeight(240)
        XCTAssertEqual(presenter.presentationHeight, 240)

        // Click-outside must not dismiss a running job.
        presenter.clickOutside()
        XCTAssertEqual(presenter.compressJob, job)

        presenter.clearCompress()
        XCTAssertNil(presenter.compressJob)
        XCTAssertFalse(presenter.hasImportantContent)
        XCTAssertNil(presenter.activeContentDescriptor)
    }

    @MainActor
    func testPresenterKeepsCompressWhenAgentRequestClears() {
        let presenter = BannerPresenter()
        let job = VideoCompressJob(
            id: UUID(),
            source: url("/Movies/clip.mp4"),
            output: url("/Movies/clip-compressed.mov"),
            preset: .veryFast720,
            sourceBytes: 1_000
        )
        presenter.presentCompress(job)

        let request = PiAgentRequest(payload: PiRequestPayload(
            id: "req-1",
            sessionId: "s",
            kind: .question,
            title: "Pick",
            context: nil,
            questions: [PiQuestion(id: "q", prompt: "Which?", kind: .choice, options: ["A"], required: false)],
            toolName: nil,
            toolInput: nil,
            createdAt: Date()
        ))
        presenter.presentAgentRequest(request)
        XCTAssertNotNil(presenter.agentRequest)
        presenter.clearAgentRequest()

        XCTAssertNil(presenter.agentRequest)
        XCTAssertEqual(presenter.compressJob, job)
        XCTAssertEqual(presenter.state, .full)
    }
}
