import AVFoundation
import SwiftUI

/// Drop-to-compress video preset and hardware encoding settings.
struct VideoSettingsPane: View {
    @ObservedObject var compress: VideoCompressStore

    var body: some View {
        Form {
            dropToCompressSection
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
            Text("Drop to Compress")
        } footer: {
            Text("Output lands next to the source as “name-compressed”. Jobs queue one at a time; agent requests keep priority. Audio is kept and re-encoded to AAC.")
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
