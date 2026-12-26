import AVFoundation
import SwiftUI

/// Drop-to-compress video and image presets and encoding settings.
struct VideoSettingsPane: View {
    @ObservedObject var compress: VideoCompressStore
    @ObservedObject var imageCompress: ImageCompressStore

    var body: some View {
        Form {
            dropToCompressSection
            imageCompressionSection
        }
        .formStyle(.grouped)
    }

    private var dropToCompressSection: some View {
        Section {
            Toggle(isOn: $compress.isEnabled) {
                SettingsRowLabel(
                    "Drop to compress video",
                    "Drag a video onto the island to compress it locally with hardware encoding."
                )
            }

            Picker("Quality preset", selection: $compress.selectedPreset) {
                ForEach(VideoCompressPreset.allCases) { preset in
                    Text(preset.label).tag(preset)
                }
            }
            .disabled(!compress.isEnabled)

            Text(compress.selectedPreset.summary)
                .font(.caption)
                .foregroundStyle(.secondary)

            LabeledContent("Codec") {
                Text(codecLabel)
                    .foregroundStyle(.secondary)
            }
            .opacity(compress.isEnabled ? 1 : 0.5)

            LabeledContent("Max Resolution") {
                Text(resolutionLabel)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            .opacity(compress.isEnabled ? 1 : 0.5)

            LabeledContent("Audio Bitrate") {
                Text(audioBitrateLabel)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            .opacity(compress.isEnabled ? 1 : 0.5)
        } header: {
            Text("Video Compression")
        } footer: {
            Text("Output lands next to the source as “name-compressed”. Jobs queue one at a time; agent requests keep priority. Audio is kept and re-encoded to AAC.")
        }
    }

    private var imageCompressionSection: some View {
        Section {
            Toggle(isOn: $imageCompress.isEnabled) {
                SettingsRowLabel(
                    "Drop to compress images",
                    "Drag PNG, JPEG, HEIC, or WebP images onto the island to compress them locally."
                )
            }

            Picker("Quality preset", selection: $imageCompress.selectedPreset) {
                ForEach(ImageCompressPreset.allCases) { preset in
                    Text(preset.label).tag(preset)
                }
            }
            .disabled(!imageCompress.isEnabled)

            Text(imageCompress.selectedPreset.summary)
                .font(.caption)
                .foregroundStyle(.secondary)

            Toggle(isOn: $imageCompress.stripMetadata) {
                SettingsRowLabel(
                    "Strip EXIF & location metadata",
                    "Remove camera, GPS, and EXIF tags from compressed images."
                )
            }
            .disabled(!imageCompress.isEnabled)

            LabeledContent("Format") {
                Text(imageCompress.selectedPreset.formatLabel)
                    .foregroundStyle(.secondary)
            }
            .opacity(imageCompress.isEnabled ? 1 : 0.5)

            LabeledContent("Max Size") {
                Text(imageCompress.selectedPreset.resolutionLabel)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            .opacity(imageCompress.isEnabled ? 1 : 0.5)
        } header: {
            Text("Image Compression")
        } footer: {
            Text("Output lands next to the source as “name-compressed”. Original files are never modified.")
        }
    }

    // MARK: - Helpers

    private var codecLabel: String {
        switch compress.selectedPreset.codec {
        case .hevc: "HEVC (H.265)"
        case .h264: "H.264"
        default: compress.selectedPreset.codec.rawValue.uppercased()
        }
    }

    private var resolutionLabel: String {
        if let height = compress.selectedPreset.targetHeight {
            return "\(height)p"
        }
        return "Source resolution"
    }

    private var audioBitrateLabel: String {
        "\(compress.selectedPreset.audioBitRate / 1000) kbps AAC"
    }
}
