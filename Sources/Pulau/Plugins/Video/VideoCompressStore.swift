import AVFoundation
import AppKit
import Foundation

/// Export presets for drop-to-compress, named after HandBrake's quality
/// tiers. Bitrate is derived from a bits-per-pixel target at the source frame
/// rate (see `VideoCompressionPlan.targetBitrate`), which is what makes the
/// Highly Compressed tier genuinely tiny.
enum VideoCompressPreset: String, CaseIterable, Identifiable, Sendable {
    case highlyCompressed480
    case p480
    case p576
    case veryFast720
    case fast1080
    case hevc1080
    case hevcHQ

    var id: String { rawValue }

    var codec: AVVideoCodecType {
        switch self {
        case .highlyCompressed480, .hevc1080, .hevcHQ: .hevc
        case .p480, .p576, .veryFast720, .fast1080: .h264
        }
    }

    /// Output height cap in pixels; `nil` keeps the source resolution.
    var targetHeight: Int? {
        switch self {
        case .highlyCompressed480, .p480: 480
        case .p576: 576
        case .veryFast720: 720
        case .fast1080, .hevc1080: 1080
        case .hevcHQ: nil
        }
    }

    /// Compression target, in bits per pixel per frame (HandBrake-style RF
    /// approximation: H.264 RF≈22 ≈ 0.062 bpp, RF≈24 ≈ 0.05 bpp; HEVC needs
    /// ~60% of H.264's bpp for the same quality). The 480 tiers were raised
    /// from their original RF-approx values (0.02 / 0.05) after the tiny
    /// ~250–600 kbps outputs showed heavy blockiness.
    var bitsPerPixel: Double {
        switch self {
        case .highlyCompressed480: 0.04
        case .p480: 0.062
        case .p576: 0.05
        case .veryFast720: 0.042
        case .fast1080: 0.05
        case .hevc1080: 0.031
        case .hevcHQ: 0.052
        }
    }

    var audioBitRate: Int {
        self == .highlyCompressed480 ? 96_000 : 128_000
    }

    var label: String {
        switch self {
        case .highlyCompressed480: "Highly Compressed · 480p HEVC"
        case .p480: "480p · H.264"
        case .p576: "576p · H.264"
        case .veryFast720: "Very Fast · 720p H.264"
        case .fast1080: "Fast · 1080p H.264"
        case .hevc1080: "Balanced · 1080p HEVC"
        case .hevcHQ: "High Quality · HEVC"
        }
    }

    var summary: String {
        switch self {
        case .highlyCompressed480: "Smallest possible files — low-bitrate 480p for archiving."
        case .p480: "Small standard-definition file, easy to share."
        case .p576: "PAL-height standard definition."
        case .veryFast720: "Fast encode, small HD files."
        case .fast1080: "Standard HD with maximum player compatibility."
        case .hevc1080: "Same quality as Fast 1080p at a smaller size."
        case .hevcHQ: "Keeps the source resolution at the encoder's best quality."
        }
    }

    var shortLabel: String {
        switch self {
        case .highlyCompressed480: "Highly Compressed"
        case .p480: "480p"
        case .p576: "576p"
        case .veryFast720: "Very Fast"
        case .fast1080: "Fast"
        case .hevc1080: "Balanced"
        case .hevcHQ: "High Quality"
        }
    }

    /// Every tier muxes into MP4 (H.264/HEVC + AAC are both valid MP4 tracks).
    var fileExtension: String { "mp4" }
    var outputFileType: AVFileType { .mp4 }
}

struct VideoCompressJob: Identifiable, Equatable, Sendable {
    enum State: Equatable, Sendable {
        case queued
        case compressing
        case completed
        case failed
        case cancelled
    }

    let id: UUID
    let source: URL
    let output: URL
    let preset: VideoCompressPreset
    let sourceBytes: Int64
    var state: State = .queued
    /// 0...1 while compressing; 1 once completed.
    var progress: Double = 0
    var outputBytes: Int64?
    var error: String?

    var isTerminal: Bool {
        switch state {
        case .completed, .failed, .cancelled: true
        case .queued, .compressing: false
        }
    }
}

/// Pure helpers for deciding which dropped files become jobs and where their
/// outputs land, so the rules stay unit-testable without AVFoundation.
enum VideoCompressPlan {
    static let acceptedExtensions: Set<String> = ["mp4", "mov", "m4v"]
    static let maximumQueuedJobs = 5

    static func isAcceptedFile(_ url: URL) -> Bool {
        acceptedExtensions.contains(url.pathExtension.lowercased())
    }

    /// Outputs land next to the source as `<name>-compressed.<ext>`; a
    /// conflicting file bumps a numeric suffix instead of overwriting.
    static func outputURL(
        for source: URL,
        preset: VideoCompressPreset,
        fileExists: (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path) }
    ) -> URL {
        let directory = source.deletingLastPathComponent()
        let stem = source.deletingPathExtension().lastPathComponent
        let base = stem + "-compressed"
        var candidate = directory.appendingPathComponent("\(base).\(preset.fileExtension)")
        var suffix = 2
        while fileExists(candidate), suffix <= 50 {
            candidate = directory.appendingPathComponent("\(base)-\(suffix).\(preset.fileExtension)")
            suffix += 1
        }
        return candidate
    }

    /// Jobs that can still be started (queued) beyond the currently running
    /// one are capped so a runaway folder drop cannot flood the queue.
    static func acceptedQueuedURLs(_ urls: [URL], preset: VideoCompressPreset) -> [URL] {
        urls
            .filter { isAcceptedFile($0) }
            .prefix(maximumQueuedJobs)
            .map { $0.standardizedFileURL }
    }

    /// Scales the source down to a preset height while preserving aspect and
    /// never upscaling; portrait sources are limited by width (16:9 frame) so
    /// `720p` portrait stays 720 wide, not 720 tall. Dimensions come out even,
    /// as video encoders require.
    static func scaledSize(
        sourceWidth: CGFloat,
        sourceHeight: CGFloat,
        targetHeight: Int?
    ) -> (width: Int, height: Int) {
        let sourceWidth = max(2, sourceWidth)
        let sourceHeight = max(2, sourceHeight)
        var scale = CGFloat(1)
        if let targetHeight {
            let maxWidth = CGFloat(targetHeight) * 16 / 9
            scale = min(CGFloat(targetHeight) / sourceHeight, maxWidth / sourceWidth, 1)
        }
        func even(_ value: CGFloat) -> Int {
            max(2, Int(value.rounded(.down)) / 2 * 2)
        }
        return (even(sourceWidth * scale), even(sourceHeight * scale))
    }

    /// Computes the pixel dimensions for `AVAssetWriterInput`
    /// (`AVVideoWidthKey` / `AVVideoHeightKey`) in natural (pre-transform)
    /// orientation. `AVAssetReaderTrackOutput` yields raw frames in
    /// `naturalSize` orientation while `videoInput.transform` carries
    /// `preferredTransform` to the player, so 90°/270° rotated clips swap the
    /// scaled display dimensions back into natural orientation.
    static func encodedSize(
        naturalSize: CGSize,
        preferredTransform: CGAffineTransform,
        targetHeight: Int?
    ) -> (width: Int, height: Int) {
        let displaySize = naturalSize.applying(preferredTransform)
        let scaled = scaledSize(
            sourceWidth: abs(displaySize.width),
            sourceHeight: abs(displaySize.height),
            targetHeight: targetHeight
        )
        let isQuarterTurn = abs(preferredTransform.b) > abs(preferredTransform.a)
        return isQuarterTurn
            ? (width: scaled.height, height: scaled.width)
            : scaled
    }

    /// HandBrake-style average bitrate: bits-per-pixel target × frame area ×
    /// frame rate, clamped to encoder-safe bounds.
    static func targetBitrate(
        bitsPerPixel: Double,
        width: Int,
        height: Int,
        frameRate: Double
    ) -> Int {
        let fps = max(1, min(frameRate, 120))
        let raw = bitsPerPixel * Double(width) * Double(height) * fps
        return Int(min(60_000_000, max(350_000, raw)))
    }
}

/// Sequential drop-to-compress queue. One export runs at a time; the notch
/// card mirrors `current` (the running job, then its terminal card until the
/// watcher dismisses it) and `queue` (upcoming jobs).
/// Thread-safe cancellation flags the compression engine polls from its
/// background queue.
final class CancelledJobBox: @unchecked Sendable {
    private let lock = NSLock()
    private var ids = Set<UUID>()

    func insert(_ id: UUID) {
        lock.lock(); defer { lock.unlock() }
        ids.insert(id)
    }

    func removeAll() {
        lock.lock(); defer { lock.unlock() }
        ids.removeAll()
    }

    func contains(_ id: UUID) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return ids.contains(id)
    }
}

@MainActor
final class VideoCompressStore: ObservableObject {
    @Published private(set) var current: VideoCompressJob?
    @Published private(set) var queue: [VideoCompressJob] = []
    @Published var isEnabled: Bool {
        didSet { defaults.set(isEnabled, forKey: Self.enabledKey) }
    }
    @Published var selectedPreset: VideoCompressPreset {
        didSet { defaults.set(selectedPreset.rawValue, forKey: Self.presetKey) }
    }

    private let defaults: UserDefaults
    private let cancelledJobs = CancelledJobBox()

    static let enabledKey = "videoCompressEnabled"
    static let presetKey = "videoCompressPreset"

    var isBusy: Bool { current != nil }
    var pendingCount: Int { queue.count }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if defaults.object(forKey: Self.enabledKey) == nil {
            defaults.set(true, forKey: Self.enabledKey)
        }
        isEnabled = defaults.bool(forKey: Self.enabledKey)
        selectedPreset = defaults.string(forKey: Self.presetKey).flatMap(VideoCompressPreset.init(rawValue:)) ?? .hevc1080
    }

    /// Accepts dropped video files. Non-video files are ignored, extra files
    /// beyond the queue cap are dropped rather than queued unboundedly, and a
    /// disabled store ignores drops entirely (already-running jobs finish).
    func enqueue(_ urls: [URL]) {
        guard isEnabled else { return }
        let accepted = VideoCompressPlan.acceptedQueuedURLs(urls, preset: selectedPreset)
        guard !accepted.isEmpty else { return }
        let remainingCapacity = max(0, VideoCompressPlan.maximumQueuedJobs - queue.count)
        guard remainingCapacity > 0 else { return }
        var reservedOutputs = Set(queue.map { $0.output.standardizedFileURL })
        if let currentOutput = current?.output.standardizedFileURL {
            reservedOutputs.insert(currentOutput)
        }
        for url in accepted.prefix(remainingCapacity) {
            let output = VideoCompressPlan.outputURL(
                for: url,
                preset: selectedPreset,
                fileExists: { candidate in
                    FileManager.default.fileExists(atPath: candidate.path)
                        || reservedOutputs.contains(candidate.standardizedFileURL)
                }
            )
            reservedOutputs.insert(output.standardizedFileURL)
            queue.append(VideoCompressJob(
                id: UUID(),
                source: url,
                output: output,
                preset: selectedPreset,
                sourceBytes: Self.fileSize(at: url)
            ))
        }
        startNextIfNeeded()
    }

    func cancel(jobID: UUID) {
        if let index = queue.firstIndex(where: { $0.id == jobID }) {
            queue.remove(at: index)
            return
        }
        guard current?.id == jobID else { return }
        cancelledJobs.insert(jobID)
    }

    /// Called by the watcher after the terminal card's dwell so the next
    /// queued job can start on a clean surface.
    func beginNextAfterDismissal() {
        current = nil
        cancelledJobs.removeAll()
        startNextIfNeeded()
    }

    private func startNextIfNeeded() {
        guard current == nil, !queue.isEmpty else { return }
        var job = queue.removeFirst()
        job.state = .compressing
        current = job
        startExport(job)
    }

    private func startExport(_ job: VideoCompressJob) {
        let onProgress: @Sendable (Double) -> Void = { [weak self] progress in
            Task { @MainActor [weak self] in
                self?.updateProgress(jobID: job.id, progress: progress)
            }
        }
        let box = cancelledJobs
        let isCancelled: @Sendable () -> Bool = { box.contains(job.id) }
        Task { [weak self] in
            let outcome = await VideoCompressionEngine.run(
                job: job, onProgress: onProgress, isCancelled: isCancelled
            )
            guard let self, self.current?.id == job.id else { return }
            switch outcome {
            case .completed:
                self.finish(state: .completed, error: nil)
            case .cancelled:
                self.finish(state: .cancelled, error: nil)
            case .failed(let message):
                self.finish(state: .failed, error: message)
            }
        }
    }

    private func updateProgress(jobID: UUID, progress: Double) {
        guard let current, current.id == jobID, current.state == .compressing else { return }
        let clamped = min(1, max(0, progress))
        guard abs(current.progress - clamped) >= 0.004 else { return }
        self.current?.progress = clamped
    }

    private func finish(state: VideoCompressJob.State, error: String?) {
        guard var job = current else { return }
        job.state = state
        if state == .completed {
            job.progress = 1
            job.outputBytes = Self.fileSize(at: job.output)
        }
        if state == .failed {
            job.error = error ?? "Compression failed."
        }
        current = job
    }

    static func fileSize(at url: URL) -> Int64 {
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        return (attributes?[.size] as? Int64) ?? 0
    }
}
