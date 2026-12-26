import AppKit
import Foundation
import UniformTypeIdentifiers

/// Export presets for drop-to-compress images, powered by native ImageIO.
enum ImageCompressPreset: String, CaseIterable, Identifiable, Sendable {
    case jpegBalanced
    case web1920
    case heicCompact
    case pngLossless

    var id: String { rawValue }

    var label: String {
        switch self {
        case .jpegBalanced: "Balanced · JPEG"
        case .web1920: "Web · 1920px JPEG"
        case .heicCompact: "Smallest · HEIC"
        case .pngLossless: "Lossless · PNG"
        }
    }

    var summary: String {
        switch self {
        case .jpegBalanced: "High-compatibility JPEG at 80% quality, keeping the original resolution."
        case .web1920: "Resizes large images to 1920 px max for fast web and chat sharing."
        case .heicCompact: "Smallest file size using Apple HEIC at 70% quality."
        case .pngLossless: "Re-encodes cleanly as lossless PNG without quality loss."
        }
    }

    var shortLabel: String {
        switch self {
        case .jpegBalanced: "Balanced"
        case .web1920: "Web 1920px"
        case .heicCompact: "Smallest HEIC"
        case .pngLossless: "Lossless PNG"
        }
    }

    var fileExtension: String {
        switch self {
        case .jpegBalanced, .web1920: "jpg"
        case .heicCompact: "heic"
        case .pngLossless: "png"
        }
    }

    var utTypeIdentifier: CFString {
        switch self {
        case .jpegBalanced, .web1920: UTType.jpeg.identifier as CFString
        case .heicCompact: UTType.heic.identifier as CFString
        case .pngLossless: UTType.png.identifier as CFString
        }
    }

    var compressionQuality: Double? {
        switch self {
        case .jpegBalanced: 0.80
        case .web1920: 0.75
        case .heicCompact: 0.70
        case .pngLossless: nil
        }
    }

    var maxPixelDimension: Int? {
        switch self {
        case .web1920: 1920
        case .jpegBalanced, .heicCompact, .pngLossless: nil
        }
    }

    var formatLabel: String {
        switch self {
        case .jpegBalanced: "JPEG (80%)"
        case .web1920: "JPEG (75%)"
        case .heicCompact: "HEIC (70%)"
        case .pngLossless: "PNG (Lossless)"
        }
    }

    var resolutionLabel: String {
        switch self {
        case .web1920: "Up to 1920 px"
        case .jpegBalanced, .heicCompact, .pngLossless: "Original"
        }
    }
}

struct ImageCompressJob: Identifiable, Equatable, Sendable {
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
    let preset: ImageCompressPreset
    let sourceBytes: Int64
    var state: State = .queued
    var outputBytes: Int64?
    var error: String?

    var isTerminal: Bool {
        switch state {
        case .completed, .failed, .cancelled: true
        case .queued, .compressing: false
        }
    }
}

/// Pure helpers for deciding which dropped image files become jobs and where
/// their outputs land, keeping queue planning unit-testable without ImageIO.
enum ImageCompressPlan {
    static let acceptedExtensions: Set<String> = [
        "png", "jpg", "jpeg", "heic", "heif", "tiff", "tif", "webp", "bmp",
    ]
    static let maximumQueuedJobs = 10

    static func isAcceptedFile(_ url: URL) -> Bool {
        acceptedExtensions.contains(url.pathExtension.lowercased())
    }

    /// Outputs land next to the source as `<name>-compressed.<ext>`; a
    /// conflicting file bumps a numeric suffix instead of overwriting.
    static func outputURL(
        for source: URL,
        preset: ImageCompressPreset,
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

    /// Caps accepted drops so a large folder drop cannot flood the queue.
    static func acceptedQueuedURLs(_ urls: [URL]) -> [URL] {
        urls
            .filter { isAcceptedFile($0) }
            .prefix(maximumQueuedJobs)
            .map { $0.standardizedFileURL }
    }
}

/// Sequential drop-to-compress image queue. One conversion runs at a time;
/// the notch card mirrors `current` (running job, then its terminal card until
/// dismissed) and `queue` (upcoming jobs).
@MainActor
final class ImageCompressStore: ObservableObject {
    @Published private(set) var current: ImageCompressJob?
    @Published private(set) var queue: [ImageCompressJob] = []
    @Published var isEnabled: Bool {
        didSet { defaults.set(isEnabled, forKey: Self.enabledKey) }
    }
    @Published var selectedPreset: ImageCompressPreset {
        didSet { defaults.set(selectedPreset.rawValue, forKey: Self.presetKey) }
    }
    @Published var stripMetadata: Bool {
        didSet { defaults.set(stripMetadata, forKey: Self.stripMetadataKey) }
    }

    private let defaults: UserDefaults
    private let cancelledJobs = CancelledJobBox()

    static let enabledKey = "imageCompressEnabled"
    static let presetKey = "imageCompressPreset"
    static let stripMetadataKey = "imageCompressStripMetadata"

    var isBusy: Bool { current != nil }
    var pendingCount: Int { queue.count }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if defaults.object(forKey: Self.enabledKey) == nil {
            defaults.set(true, forKey: Self.enabledKey)
        }
        if defaults.object(forKey: Self.stripMetadataKey) == nil {
            defaults.set(true, forKey: Self.stripMetadataKey)
        }
        isEnabled = defaults.bool(forKey: Self.enabledKey)
        selectedPreset = defaults.string(forKey: Self.presetKey)
            .flatMap(ImageCompressPreset.init(rawValue:)) ?? .jpegBalanced
        stripMetadata = defaults.bool(forKey: Self.stripMetadataKey)
    }

    /// Accepts dropped image files. Non-image files are ignored, extra files
    /// beyond the queue cap are dropped rather than queued unboundedly, and a
    /// disabled store ignores drops entirely (already-running jobs finish).
    func enqueue(_ urls: [URL]) {
        guard isEnabled else { return }
        let accepted = ImageCompressPlan.acceptedQueuedURLs(urls)
        guard !accepted.isEmpty else { return }
        let remainingCapacity = max(0, ImageCompressPlan.maximumQueuedJobs - queue.count)
        guard remainingCapacity > 0 else { return }

        var reservedOutputs = Set(queue.map { $0.output.standardizedFileURL })
        if let currentOutput = current?.output.standardizedFileURL {
            reservedOutputs.insert(currentOutput)
        }

        for url in accepted.prefix(remainingCapacity) {
            let output = ImageCompressPlan.outputURL(
                for: url,
                preset: selectedPreset,
                fileExists: { candidate in
                    FileManager.default.fileExists(atPath: candidate.path)
                        || reservedOutputs.contains(candidate.standardizedFileURL)
                }
            )
            reservedOutputs.insert(output.standardizedFileURL)
            queue.append(ImageCompressJob(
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

    /// Reveals the compressed output next to its source in Finder.
    func revealOutput(jobID: UUID) {
        guard let job = current, job.id == jobID, job.state == .completed else { return }
        NSWorkspace.shared.activateFileViewerSelecting([job.output])
    }

    private func startNextIfNeeded() {
        guard current == nil, !queue.isEmpty else { return }
        var job = queue.removeFirst()
        job.state = .compressing
        current = job
        startExport(job)
    }

    private func startExport(_ job: ImageCompressJob) {
        let stripMetadata = self.stripMetadata
        let box = cancelledJobs
        let isCancelled: @Sendable () -> Bool = { box.contains(job.id) }
        Task { [weak self] in
            let outcome = await ImageCompressionEngine.run(
                job: job,
                stripMetadata: stripMetadata,
                isCancelled: isCancelled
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

    private func finish(state: ImageCompressJob.State, error: String?) {
        guard var job = current else { return }
        job.state = state
        if state == .completed {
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
