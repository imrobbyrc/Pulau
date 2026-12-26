@preconcurrency import AVFoundation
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
        let naturalSize: CGSize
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
            naturalSize: naturalSize,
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
        let state = PipelineState(hasAudio: info.audioTrack.track != nil)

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

        let outcome = state.currentOutcome
        if case .completed = outcome {
            return outcome
        }
        if state.didStartWriting {
            try? FileManager.default.removeItem(at: job.output)
        }
        return outcome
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
                terminateEarly(
                    outcome: .failed(reader.error.map(Self.describe) ?? "Could not read the source video."),
                    cancelReader: false,
                    cancelWriter: false
                )
                return
            }
            guard writer.startWriting() else {
                terminateEarly(
                    outcome: .failed(writer.error.map(Self.describe) ?? "Could not write the compressed video."),
                    cancelReader: true,
                    cancelWriter: false
                )
                return
            }
            state.markWritingStarted()
            writer.startSession(atSourceTime: .zero)
            let pumpQueue = DispatchQueue(label: "pulau.compress.pump", qos: .userInitiated)
            videoInput.requestMediaDataWhenReady(on: pumpQueue) { [self] in pumpVideo() }
            if let audioInput {
                audioInput.requestMediaDataWhenReady(on: pumpQueue) { [self] in pumpAudio() }
            }
        }

        private func pumpVideo() {
            guard !state.isFinished else { return }
            if isCancelled() {
                terminateEarly(outcome: .cancelled)
                return
            }
            while videoInput.isReadyForMoreMediaData {
                if isCancelled() {
                    terminateEarly(outcome: .cancelled)
                    return
                }
                guard let sample = videoOutput.copyNextSampleBuffer() else {
                    if isCancelled() || reader.status == .cancelled || writer.status == .cancelled {
                        terminateEarly(outcome: .cancelled)
                    } else if reader.status == .failed {
                        terminateEarly(outcome: .failed(
                            reader.error.map(Self.describe) ?? "Could not read the source video."
                        ))
                    } else if writer.status == .failed {
                        terminateEarly(outcome: .failed(
                            writer.error.map(Self.describe) ?? "Compression failed."
                        ))
                    } else {
                        if writer.status == .writing {
                            videoInput.markAsFinished()
                        }
                        if state.markVideoDone() {
                            finishNormally()
                        }
                    }
                    return
                }
                let seconds = CMTimeGetSeconds(sample.presentationTimeStamp)
                if seconds.isFinite {
                    onProgress(min(1, max(0, seconds / totalSeconds)))
                }
                if !videoInput.append(sample) {
                    if isCancelled() {
                        terminateEarly(outcome: .cancelled)
                    } else {
                        let message = writer.error.map(Self.describe)
                            ?? reader.error.map(Self.describe)
                            ?? "Compression failed."
                        terminateEarly(outcome: .failed(message))
                    }
                    return
                }
            }
        }

        private func pumpAudio() {
            guard !state.isFinished else { return }
            if isCancelled() {
                terminateEarly(outcome: .cancelled)
                return
            }
            guard let audioOutput, let audioInput else {
                if state.markAudioDone() {
                    finishNormally()
                }
                return
            }
            while audioInput.isReadyForMoreMediaData {
                if isCancelled() {
                    terminateEarly(outcome: .cancelled)
                    return
                }
                guard let sample = audioOutput.copyNextSampleBuffer() else {
                    if isCancelled() || reader.status == .cancelled || writer.status == .cancelled {
                        terminateEarly(outcome: .cancelled)
                    } else if reader.status == .failed {
                        terminateEarly(outcome: .failed(
                            reader.error.map(Self.describe) ?? "Could not read the source video."
                        ))
                    } else if writer.status == .failed {
                        terminateEarly(outcome: .failed(
                            writer.error.map(Self.describe) ?? "Compression failed."
                        ))
                    } else {
                        if writer.status == .writing {
                            audioInput.markAsFinished()
                        }
                        if state.markAudioDone() {
                            finishNormally()
                        }
                    }
                    return
                }
                if !audioInput.append(sample) {
                    if isCancelled() {
                        terminateEarly(outcome: .cancelled)
                    } else {
                        let message = writer.error.map(Self.describe)
                            ?? reader.error.map(Self.describe)
                            ?? "Compression failed."
                        terminateEarly(outcome: .failed(message))
                    }
                    return
                }
            }
        }

        /// Aborts the pipeline immediately on cancellation or error without
        /// waiting for the other track's pump callback, preventing deadlocks
        /// when AVFoundation stops requesting data on a failed/cancelled writer.
        private func terminateEarly(
            outcome: Outcome,
            cancelReader: Bool = true,
            cancelWriter: Bool = true
        ) {
            guard state.claimFinish() else { return }
            if cancelReader {
                reader.cancelReading()
            }
            if cancelWriter, writer.status == .writing {
                writer.cancelWriting()
            }
            state.setOutcome(outcome)
            onFinished()
        }

        private func finishNormally() {
            if isCancelled() {
                reader.cancelReading()
                if writer.status == .writing {
                    writer.cancelWriting()
                }
                state.setOutcome(.cancelled)
                onFinished()
                return
            }
            guard writer.status == .writing else {
                reader.cancelReading()
                let message = writer.error.map(Self.describe) ?? "Compression failed."
                state.setOutcome(.failed(message))
                onFinished()
                return
            }
            writer.finishWriting { [self] in
                let outcome: Outcome
                if isCancelled() {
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

        // Scaling caps the display height while preserving aspect, never upscales,
        // and maps dimensions back to natural (pre-transform) orientation for the encoder.
        let encoded = VideoCompressPlan.encodedSize(
            naturalSize: info.naturalSize,
            preferredTransform: info.preferredTransform,
            targetHeight: job.preset.targetHeight
        )
        let bitrate = VideoCompressPlan.targetBitrate(
            bitsPerPixel: job.preset.bitsPerPixel,
            width: encoded.width,
            height: encoded.height,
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
            AVVideoWidthKey: encoded.width,
            AVVideoHeightKey: encoded.height,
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

    /// Mutable pipeline flags shared across the pump queue and completion handler.
    private final class PipelineState: @unchecked Sendable {
        private let lock = NSLock()
        private var videoDone = false
        private var audioDone: Bool
        private var finishClaimed = false
        private var writingStarted = false
        private var outcome: Outcome = .completed

        init(hasAudio: Bool) {
            self.audioDone = !hasAudio
        }

        var isFinished: Bool {
            lock.lock(); defer { lock.unlock() }
            return finishClaimed
        }

        func markWritingStarted() {
            lock.lock(); defer { lock.unlock() }
            writingStarted = true
        }

        var didStartWriting: Bool {
            lock.lock(); defer { lock.unlock() }
            return writingStarted
        }

        /// Atomically claims the single terminal transition so `onFinished`
        /// runs exactly once across normal completion, cancellation, and errors.
        func claimFinish() -> Bool {
            lock.lock(); defer { lock.unlock() }
            guard !finishClaimed else { return false }
            finishClaimed = true
            return true
        }

        /// Marks the video track finished; returns `true` if both tracks are
        /// done and this call claimed the finish transition.
        func markVideoDone() -> Bool {
            lock.lock(); defer { lock.unlock() }
            videoDone = true
            guard audioDone, !finishClaimed else { return false }
            finishClaimed = true
            return true
        }

        /// Marks the audio track finished; returns `true` if both tracks are
        /// done and this call claimed the finish transition.
        func markAudioDone() -> Bool {
            lock.lock(); defer { lock.unlock() }
            audioDone = true
            guard videoDone, !finishClaimed else { return false }
            finishClaimed = true
            return true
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
