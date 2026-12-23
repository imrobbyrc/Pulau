import AVFoundation
import Foundation

/// HandBrake-style compression pipeline built on AVAssetReader/AVAssetWriter.
/// Track inspection happens with the async load API, then the read/write graph
/// runs off the main thread; progress and cancellation flow through sendable
/// callbacks so the notch card stays responsive.
///
/// Video: re-encoded with the preset's codec, capped height (never upscaled),
/// and an average bitrate derived from the preset's bits-per-pixel target.
/// Audio: re-encoded to AAC at the preset's bitrate so any source audio
/// survives. Orientation follows the source track's preferred transform.
@preconcurrency import AVFoundation

nonisolated enum VideoCompressionEngine {
    enum Outcome: Sendable {
        case completed
        case cancelled
        case failed(String)
    }

    /// Everything the synchronous pipeline needs, resolved up front via the
    /// async AVFoundation load API. Tracks/asset ride in unchecked boxes: they
    /// are read-only after loading and only touched on the pump queue.
    private struct SourceInfo: Sendable {
        struct TrackBox: @unchecked Sendable {
            let track: AVAssetTrack?
        }

        struct AssetBox: @unchecked Sendable {
            let asset: AVAsset
        }

        let duration: CMTime
        let frameRate: Double
        let displaySize: CGSize
        let preferredTransform: CGAffineTransform
        let audioFormat: (sampleRate: Double, channels: Int)
        let asset: AssetBox
        let videoTrack: TrackBox
        let audioTrack: TrackBox
    }

    static func run(
        job: VideoCompressJob,
        onProgress: @escaping @Sendable (Double) -> Void,
        isCancelled: @escaping @Sendable () -> Bool
    ) async -> Outcome {
        let asset = AVURLAsset(url: job.source)
        guard let duration = try? await asset.load(.duration),
              duration.isValid, duration.seconds > 0 else {
            return .failed("Could not read the video duration.")
        }
        guard let videoTrack = try? await asset.loadTracks(withMediaType: .video).first else {
            return .failed("No video track found in this file.")
        }
        let audioTrack = try? await asset.loadTracks(withMediaType: .audio).first

        let naturalSize = (try? await videoTrack.load(.naturalSize)) ?? .zero
        let preferredTransform = (try? await videoTrack.load(.preferredTransform)) ?? .identity
        let displaySize = naturalSize.applying(preferredTransform)
        let nominalFrameRate = (try? await videoTrack.load(.nominalFrameRate)) ?? 0
        let frameRate = max(1, min(Double(nominalFrameRate), 120))

        var audioFormat = (sampleRate: 48_000.0, channels: 2)
        if let audioTrack,
           let descriptions = try? await audioTrack.load(.formatDescriptions),
           let description = descriptions.first,
           let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(description)?.pointee {
            audioFormat = (
                sampleRate: asbd.mSampleRate > 0 ? asbd.mSampleRate : 48_000,
                channels: max(1, Int(asbd.mChannelsPerFrame))
            )
        }

        let info = SourceInfo(
            duration: duration,
            frameRate: frameRate,
            displaySize: displaySize,
            preferredTransform: preferredTransform,
            audioFormat: audioTrack != nil ? audioFormat : (sampleRate: 48_000, channels: 2),
            asset: SourceInfo.AssetBox(asset: asset),
            videoTrack: SourceInfo.TrackBox(track: videoTrack),
            audioTrack: SourceInfo.TrackBox(track: audioTrack)
        )

        return await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(returning: runSync(
                    job: job,
                    info: info,
                    onProgress: onProgress,
                    isCancelled: isCancelled
                ))
            }
        }
    }

    private static func describe(_ error: Error) -> String {
        let message = (error as NSError).localizedDescription
        return message.isEmpty ? "Compression failed." : message
    }

    private static func runSync(
        job: VideoCompressJob,
        info: SourceInfo,
        onProgress: @escaping @Sendable (Double) -> Void,
        isCancelled: @escaping @Sendable () -> Bool
    ) -> Outcome {
        let semaphore = DispatchSemaphore(value: 0)
        let state = PipelineState()

        do {
            let context = try buildContext(
                job: job, info: info, onProgress: onProgress,
                isCancelled: isCancelled, state: state
            ) { semaphore.signal() }
            context.start()
        } catch {
            return .failed(Self.describe(error))
        }
        semaphore.wait()
        return state.currentOutcome
    }

    /// Mutable reader/writer graph shared across the two pump queues. All
    /// pumping happens on one serial queue, so the `@unchecked Sendable` only
    /// covers crossing into `requestMediaDataWhenReady`'s `@Sendable` closure.
    private final class PipelineContext: @unchecked Sendable {
        let reader: AVAssetReader
        let writer: AVAssetWriter
        let videoOutput: AVAssetReaderTrackOutput
        let videoInput: AVAssetWriterInput
        let audioOutput: AVAssetReaderTrackOutput?
        let audioInput: AVAssetWriterInput?
        let state: PipelineState
        let totalSeconds: Double
        let onProgress: @Sendable (Double) -> Void
        let isCancelled: @Sendable () -> Bool
        let onFinished: () -> Void

        init(
            reader: AVAssetReader, writer: AVAssetWriter,
            videoOutput: AVAssetReaderTrackOutput, videoInput: AVAssetWriterInput,
            audioOutput: AVAssetReaderTrackOutput?, audioInput: AVAssetWriterInput?,
            state: PipelineState, totalSeconds: Double,
            onProgress: @escaping @Sendable (Double) -> Void,
            isCancelled: @escaping @Sendable () -> Bool,
            onFinished: @escaping () -> Void
        ) {
            self.reader = reader
            self.writer = writer
            self.videoOutput = videoOutput
            self.videoInput = videoInput
            self.audioOutput = audioOutput
            self.audioInput = audioInput
            self.state = state
            self.totalSeconds = totalSeconds
            self.onProgress = onProgress
            self.isCancelled = isCancelled
            self.onFinished = onFinished
        }

        func start() {
            guard reader.startReading() else {
                finish(failure: reader.error.map(Self.describe) ?? "Could not read the source video.")
                return
            }
            guard writer.startWriting() else {
                reader.cancelReading()
                finish(failure: writer.error.map(Self.describe) ?? "Could not write the compressed video.")
                return
            }
            writer.startSession(atSourceTime: .zero)
            let pumpQueue = DispatchQueue(label: "pulau.compress.pump", qos: .userInitiated)
            videoInput.requestMediaDataWhenReady(on: pumpQueue) { [self] in pumpVideo() }
            if let audioInput {
                audioInput.requestMediaDataWhenReady(on: pumpQueue) { [self] in pumpAudio() }
            } else {
                state.markAudioDone { [self] in finish() }
            }
        }

        private func pumpVideo() {
            while videoInput.isReadyForMoreMediaData {
                if isCancelled() {
                    beginCancel()
                    videoInput.markAsFinished()
                    state.markVideoDone(audioTriviallyDone: audioInput == nil) { [self] in finish() }
                    return
                }
                guard let sample = videoOutput.copyNextSampleBuffer() else {
                    videoInput.markAsFinished()
                    state.markVideoDone(audioTriviallyDone: audioInput == nil) { [self] in finish() }
                    return
                }
                let seconds = CMTimeGetSeconds(sample.presentationTimeStamp)
                if seconds.isFinite {
                    onProgress(min(1, max(0, seconds / totalSeconds)))
                }
                if !videoInput.append(sample) {
                    // Writer refused the buffer (e.g. mid-cancel); wind down.
                    beginCancel()
                    videoInput.markAsFinished()
                    state.markVideoDone(audioTriviallyDone: audioInput == nil) { [self] in finish() }
                    return
                }
            }
        }

        private func pumpAudio() {
            guard let audioOutput, let audioInput else {
                state.markAudioDone { [self] in finish() }
                return
            }
            while audioInput.isReadyForMoreMediaData {
                if isCancelled() {
                    beginCancel()
                    audioInput.markAsFinished()
                    state.markAudioDone { [self] in finish() }
                    return
                }
                guard let sample = audioOutput.copyNextSampleBuffer() else {
                    audioInput.markAsFinished()
                    state.markAudioDone { [self] in finish() }
                    return
                }
                if !audioInput.append(sample) {
                    beginCancel()
                    audioInput.markAsFinished()
                    state.markAudioDone { [self] in finish() }
                    return
                }
            }
        }

        private func beginCancel() {
            guard !state.wasCancelled() else { return }
            state.markCancelled()
            reader.cancelReading()
        }

        private func finish(failure: String? = nil) {
            if let failure, !state.wasCancelled() {
                // Synchronous failure before any pumping: surface immediately.
                state.setOutcome(.failed(failure))
                onFinished()
                return
            }
            writer.finishWriting { [self] in
                let outcome: Outcome
                if state.wasCancelled() {
                    outcome = .cancelled
                } else if writer.status == .completed {
                    outcome = .completed
                } else {
                    outcome = .failed(writer.error.map(Self.describe) ?? "Compression failed.")
                }
                state.setOutcome(outcome)
                self.onFinished()
            }
        }

        static func describe(_ error: Error) -> String {
            let message = (error as NSError).localizedDescription
            return message.isEmpty ? "Compression failed." : message
        }
    }

    private static func buildContext(
        job: VideoCompressJob,
        info: SourceInfo,
        onProgress: @escaping @Sendable (Double) -> Void,
        isCancelled: @escaping @Sendable () -> Bool,
        state: PipelineState,
        onFinished: @escaping () -> Void
    ) throws -> PipelineContext {
        guard let videoTrack = info.videoTrack.track else {
            throw CompressionError.badSource("No video track found in this file.")
        }
        let audioTrack = info.audioTrack.track

        // Scaling caps the preset height while preserving aspect, never upscales.
        let scaled = VideoCompressPlan.scaledSize(
            sourceWidth: abs(info.displaySize.width),
            sourceHeight: abs(info.displaySize.height),
            targetHeight: job.preset.targetHeight
        )
        let bitrate = VideoCompressPlan.targetBitrate(
            bitsPerPixel: job.preset.bitsPerPixel,
            width: scaled.width,
            height: scaled.height,
            frameRate: info.frameRate
        )

        // Same asset instance the tracks came from — an AVAssetReader rejects
        // outputs whose tracks belong to a different instance.
        let reader = try AVAssetReader(asset: info.asset.asset)
        // Normalizes sample timestamps to start at zero so the writer session
        // can begin at .zero even when audio carries priming offsets.
        reader.timeRange = CMTimeRange(start: .zero, duration: info.duration)

        let videoOutput = AVAssetReaderTrackOutput(track: videoTrack, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
        ])
        videoOutput.alwaysCopiesSampleData = false
        reader.add(videoOutput)

        var audioOutput: AVAssetReaderTrackOutput?
        if let audioTrack {
            let output = AVAssetReaderTrackOutput(track: audioTrack, outputSettings: [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVLinearPCMBitDepthKey: 16,
                AVLinearPCMIsFloatKey: false,
                AVLinearPCMIsBigEndianKey: false,
                AVLinearPCMIsNonInterleaved: false,
            ])
            output.alwaysCopiesSampleData = false
            reader.add(output)
            audioOutput = output
        }

        let writer = try AVAssetWriter(outputURL: job.output, fileType: job.preset.outputFileType)
        let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: job.preset.codec,
            AVVideoWidthKey: scaled.width,
            AVVideoHeightKey: scaled.height,
            AVVideoScalingModeKey: AVVideoScalingModeResize,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: bitrate,
                AVVideoMaxKeyFrameIntervalKey: 240,
            ],
        ])
        videoInput.expectsMediaDataInRealTime = false
        videoInput.transform = info.preferredTransform
        writer.add(videoInput)

        var audioInput: AVAssetWriterInput?
        if audioOutput != nil {
            let input = AVAssetWriterInput(mediaType: .audio, outputSettings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: info.audioFormat.sampleRate,
                AVNumberOfChannelsKey: info.audioFormat.channels,
                AVEncoderBitRateKey: job.preset.audioBitRate,
            ])
            input.expectsMediaDataInRealTime = false
            writer.add(input)
            audioInput = input
        }

        return PipelineContext(
            reader: reader, writer: writer,
            videoOutput: videoOutput, videoInput: videoInput,
            audioOutput: audioOutput, audioInput: audioInput,
            state: state,
            totalSeconds: max(0.1, info.duration.seconds),
            onProgress: onProgress, isCancelled: isCancelled, onFinished: onFinished
        )
    }

    private enum CompressionError: LocalizedError {
        case badSource(String)

        var errorDescription: String? { switch self { case .badSource(let message): message } }
    }

    /// Mutable pipeline flags shared across the pump queues.
    private final class PipelineState: @unchecked Sendable {
        private let lock = NSLock()
        private var cancelled = false
        private var videoDone = false
        private var audioDone = false
        private var finishCalled = false
        private var outcome: Outcome = .completed

        func markCancelled() {
            lock.lock(); defer { lock.unlock() }
            cancelled = true
        }

        func wasCancelled() -> Bool {
            lock.lock(); defer { lock.unlock() }
            return cancelled
        }

        func markVideoDone(audioTriviallyDone: Bool, finish: @escaping () -> Void) {
            lock.lock()
            videoDone = true
            let ready = audioTriviallyDone || audioDone
            lock.unlock()
            if ready { finishIfBothDone(finish: finish) }
        }

        func markAudioDone(finish: @escaping () -> Void) {
            lock.lock()
            audioDone = true
            let ready = videoDone
            lock.unlock()
            if ready { finishIfBothDone(finish: finish) }
        }

        private func finishIfBothDone(finish: @escaping () -> Void) {
            lock.lock()
            guard !finishCalled else { lock.unlock(); return }
            finishCalled = true
            lock.unlock()
            finish()
        }

        func setOutcome(_ value: Outcome) {
            lock.lock(); defer { lock.unlock() }
            outcome = value
        }

        var currentOutcome: Outcome {
            lock.lock(); defer { lock.unlock() }
            return outcome
        }
    }
}
