import AppKit
import SwiftUI

/// Notch card for a drop-to-compress job: progress while running, before →
/// after sizes when finished, and the failure reason when it cannot run.
struct VideoCompressContentView: View {
    @ObservedObject var store: VideoCompressStore
    let job: VideoCompressJob
    var onFinished: () -> Void

    @ScaledMetric(relativeTo: .caption) private var smallSize = 11.0
    @ScaledMetric(relativeTo: .body) private var bodySize = 12.0
    @ScaledMetric(relativeTo: .headline) private var titleSize = 14.0

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            Text(job.source.lastPathComponent)
                .font(.system(size: bodySize, weight: .medium))
                .lineLimit(1)
                .truncationMode(.middle)
                .textSelection(.enabled)
                .help(job.source.path)
            statusSection
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Design.expandedContentPadding)
        .fixedSize(horizontal: false, vertical: true)
        .foregroundStyle(.white)
        .preferredColorScheme(.dark)
    }

    private var header: some View {
        HStack(spacing: 8) {
            Image(systemName: headerSymbol)
                .foregroundStyle(headerTint)
                .accessibilityHidden(true)
            Text(headerTitle)
                .font(.system(size: titleSize, weight: .semibold))
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            if store.pendingCount > 0 {
                Text("+\(store.pendingCount)")
                    .font(.system(size: smallSize, weight: .bold, design: .monospaced))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(.white.opacity(0.14), in: Capsule())
                    .accessibilityLabel("\(store.pendingCount) videos waiting")
            }
        }
    }

    /// Wrapped in `AnyView` to keep the outer island's type-check light; the
    /// card is small and rebuilt per progress tick.
    private var statusSection: AnyView {
        switch job.state {
        case .queued:
            return AnyView(
                Text("Waiting for the current job…")
                    .font(.system(size: smallSize))
                    .foregroundStyle(.white.opacity(0.75))
            )
        case .compressing:
            return AnyView(compressingSection)
        case .completed:
            return AnyView(completedSection)
        case .failed:
            return AnyView(failedSection)
        case .cancelled:
            return AnyView(cancelledSection)
        }
    }

    private var compressingSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(job.preset.label)
                .font(.system(size: smallSize))
                .foregroundStyle(.white.opacity(0.7))
            HStack(spacing: 10) {
                ProgressView(value: job.progress)
                    .progressViewStyle(.linear)
                    .tint(.white)
                    .frame(maxWidth: .infinity)
                Text("\(Int((job.progress * 100).rounded()))%")
                    .font(.mono(11, weight: .semibold))
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .accessibilityLabel("\(Int((job.progress * 100).rounded())) percent compressed")
            }
            HStack {
                Spacer()
                Button("Cancel", role: .destructive) {
                    store.cancel(jobID: job.id)
                }
            }
            .font(.system(size: bodySize, weight: .semibold))
            .buttonStyle(.bordered)
        }
    }

    private var completedSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            resultRow
            HStack {
                Button("Reveal in Finder") {
                    store.revealOutput(jobID: job.id)
                }
                Spacer()
                Button("Done") { onFinished() }
            }
            .font(.system(size: bodySize, weight: .semibold))
            .buttonStyle(.bordered)
        }
    }

    private var failedSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(job.error ?? "Compression failed.")
                .font(.system(size: smallSize))
                .foregroundStyle(.white.opacity(0.85))
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Done") { onFinished() }
            }
            .font(.system(size: bodySize, weight: .semibold))
            .buttonStyle(.bordered)
        }
    }

    private var cancelledSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Cancelled. The original file is untouched.")
                .font(.system(size: smallSize))
                .foregroundStyle(.white.opacity(0.75))
            HStack {
                Spacer()
                Button("Done") { onFinished() }
            }
            .font(.system(size: bodySize, weight: .semibold))
            .buttonStyle(.bordered)
        }
    }

    private var resultRow: some View {
        HStack(spacing: 6) {
            Text(formatBytes(job.sourceBytes))
                .foregroundStyle(.white.opacity(0.7))
            Image(systemName: "arrow.right")
                .font(.system(size: smallSize))
                .foregroundStyle(.white.opacity(0.6))
                .accessibilityHidden(true)
            Text(formatBytes(job.outputBytes ?? 0))
                .fontWeight(.semibold)
            if let saved = savedPercent {
                Text(saved)
                    .font(.mono(11, weight: .semibold))
                    .foregroundStyle(.green)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(.green.opacity(0.16), in: Capsule())
                    .accessibilityLabel("saved \(saved)")
            }
        }
        .font(.system(size: bodySize))
        .monospacedDigit()
        .textSelection(.enabled)
        .accessibilityElement(children: .combine)
    }

    private var savedPercent: String? {
        guard job.sourceBytes > 0, let outputBytes = job.outputBytes, outputBytes < job.sourceBytes else { return nil }
        let saved = 100 - Int((Double(outputBytes) / Double(job.sourceBytes) * 100).rounded())
        return saved > 0 ? "−\(saved)%" : nil
    }

    private var headerTitle: String {
        switch job.state {
        case .queued: "Compress Queued"
        case .compressing: "Compressing Video"
        case .completed: "Video Compressed"
        case .failed: "Compression Failed"
        case .cancelled: "Compression Cancelled"
        }
    }

    private var headerSymbol: String {
        switch job.state {
        case .queued, .compressing: "video.and.waveform"
        case .completed: "checkmark.circle.fill"
        case .failed: "exclamationmark.triangle.fill"
        case .cancelled: "xmark.circle"
        }
    }

    private var headerTint: Color {
        switch job.state {
        case .queued, .compressing: .white.opacity(0.85)
        case .completed: .green
        case .failed: .orange
        case .cancelled: .white.opacity(0.6)
        }
    }

    private func formatBytes(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}

extension VideoCompressStore {
    /// Reveals the compressed output next to its source in Finder.
    func revealOutput(jobID: UUID) {
        guard let job = current, job.id == jobID, job.state == .completed else { return }
        NSWorkspace.shared.activateFileViewerSelecting([job.output])
    }
}
