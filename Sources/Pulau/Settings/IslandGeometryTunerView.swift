import SwiftUI

struct IslandGeometryTunerView: View {
    @Bindable private var preview: IslandGeometryPreviewStore
    private let watcher: NotificationWatcher

    init(preview: IslandGeometryPreviewStore, watcher: NotificationWatcher) {
        self.preview = preview
        self.watcher = watcher
    }

    var body: some View {
        Form {
            Section("Live notch preview") {
                Label(preview.status, systemImage: preview.isActive ? "dot.radiowaves.left.and.right" : "info.circle")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                Button {
                    if preview.isActive {
                        watcher.stopGeometryPreview()
                    } else {
                        watcher.startGeometryPreview()
                    }
                } label: {
                    Label(preview.isActive ? "Pause preview" : "Show sample in notch",
                          systemImage: preview.isActive ? "pause.fill" : "play.fill")
                }
                .buttonStyle(.borderedProminent)
                Picker("Preview state", selection: $preview.mode) {
                    ForEach(IslandGeometryPreviewMode.allCases) { mode in
                        Text(mode.label).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
            }

            if preview.mode == .expandedRequest {
                Section("Expanded look") {
                    Picker("Content", selection: $preview.expandedLook) {
                        ForEach(IslandExpandedPreviewLook.allCases) { look in
                            Text(look.label).tag(look)
                        }
                    }
                    Text("Width follows measured content. Long agent requests scroll when the height cap is reached.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Section(sizeSectionTitle) {
                if preview.mode == .expandedRequest {
                    slider("Maximum height", value: $preview.maximumHeight, range: 200...360, step: 4)
                    let naturalContentSize = preview.hasMeasuredContentWidth
                        ? "\(Int(preview.naturalContentWidth.rounded())) × \(Int(preview.naturalContentHeight.rounded())) pt"
                        : "Measuring width · \(Int(preview.naturalContentHeight.rounded())) pt"
                    LabeledContent("Natural content", value: naturalContentSize)
                    LabeledContent("Preview size", value: "\(Int(preview.previewWidth.rounded())) × \(Int((preview.previewHeight ?? 0).rounded())) pt")
                } else if preview.mode == .minimal {
                    slider("Width", value: $preview.minimalWidth, range: 160...640, step: 4)
                    slider("Height", value: $preview.minimalHeight, range: 24...48, step: 1)
                } else {
                    slider("Width", value: $preview.hiddenWidth, range: 80...260, step: 1)
                    slider("Height", value: $preview.hiddenHeight, range: 24...48, step: 1)
                }
            }

            Section("Shape") {
                if preview.mode == .expandedRequest {
                    slider("Top corner radius", value: $preview.topCornerRadius, range: 0...20, step: 1)
                    slider("Bottom corner radius", value: $preview.bottomCornerRadius, range: 0...60, step: 1)
                } else if preview.mode == .minimal {
                    slider("Corner radius", value: $preview.minimalCornerRadius, range: 0...30, step: 1)
                } else {
                    slider("Corner radius", value: $preview.hiddenCornerRadius, range: 0...30, step: 1)
                }
            }

            Section("Content padding") {
                if preview.mode == .expandedRequest {
                    slider("Horizontal", value: $preview.horizontalPadding, range: 0...48, step: 1)
                    slider("Top", value: $preview.topPadding, range: 0...48, step: 1)
                    slider("Bottom", value: $preview.bottomPadding, range: 0...48, step: 1)
                    Text("Top includes \(Int(Design.notchContentTopClearance.rounded())) pt physical notch clearance, plus configured padding.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else if preview.mode == .minimal {
                    slider("Horizontal inset", value: $preview.minimalHorizontalPadding, range: 0...60, step: 1)
                } else {
                    Text("No content in hidden state.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }

            Section("Preview icon") {
                slider("Icon size", value: $preview.iconSize, range: 8...40, step: 1)
                Text("Applies to Pi, Mail, and provider icons in preview; form controls stay unchanged.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Section {
                HStack {
                    Button("Reset values") { preview.reset() }
                    Button("Copy values") { preview.copyGeometry() }
                }
                Text("Values are temporary. Closing this window restores Pulau’s normal island; saved geometry stays unchanged.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .formStyle(.grouped)
        .padding()
        .frame(minWidth: 460, idealWidth: 500, minHeight: 480, idealHeight: 540)
    }

    private var sizeSectionTitle: String {
        switch preview.mode {
        case .expandedRequest: "Expanded island"
        case .minimal: "Minimal strip"
        case .hidden: "Hidden pill"
        }
    }

    private func slider(
        _ title: String,
        value: Binding<Double>,
        range: ClosedRange<Double>,
        step: Double
    ) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(title)
                Spacer()
                Text("\(Int(value.wrappedValue.rounded())) pt")
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            Slider(value: value, in: range, step: step)
                .accessibilityLabel(title)
                .accessibilityValue("\(Int(value.wrappedValue.rounded())) points")
        }
    }
}
