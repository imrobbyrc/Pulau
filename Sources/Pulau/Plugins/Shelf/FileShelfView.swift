import AppKit
import ImageIO
import SwiftUI

/// Bounded main-actor thumbnail cache for image files parked on the shelf.
@MainActor
private enum ShelfThumbnailCache {
    private static let supportedExtensions: Set<String> = [
        "png", "jpg", "jpeg", "heic", "webp", "tiff", "gif",
    ]
    private static let maxEntries = 24
    private static var images: [String: NSImage] = [:]
    private static var insertionOrder: [String] = []

    static func thumbnail(for url: URL) -> NSImage? {
        guard supportedExtensions.contains(url.pathExtension.lowercased()) else {
            return nil
        }
        let key = url.path
        if let cached = images[key] {
            return cached
        }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else {
            return nil
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: 96,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return nil
        }
        let image = NSImage(
            cgImage: cgImage,
            size: NSSize(width: cgImage.width, height: cgImage.height)
        )
        if images.count >= maxEntries, let evictedKey = insertionOrder.first {
            insertionOrder.removeFirst()
            images.removeValue(forKey: evictedKey)
        }
        images[key] = image
        insertionOrder.append(key)
        return image
    }
}

/// The File Shelf / Drop Tray page rendered inside the expanded island.
/// Parked files can be dragged directly out into other apps or clicked to
/// reveal in Finder.
struct FileShelfView: View {
    @ObservedObject var store: FileShelfStore
    let width: CGFloat
    let canSwipeLeft: Bool
    let canSwipeRight: Bool
    let onSwipeLeft: () -> Void
    let onSwipeRight: () -> Void
    let onBackToUsage: () -> Void
    let onStretch: (SwipeInteraction, CGFloat) -> Void
    let onStretchReset: () -> Void

    @State private var isClearHovered = false

    private var gridColumns: [GridItem] {
        [
            GridItem(.flexible(), spacing: 8),
            GridItem(.flexible(), spacing: 8),
            GridItem(.flexible(), spacing: 8),
        ]
    }

    init(
        store: FileShelfStore,
        width: CGFloat,
        canSwipeLeft: Bool,
        canSwipeRight: Bool,
        onSwipeLeft: @escaping () -> Void,
        onSwipeRight: @escaping () -> Void,
        onBackToUsage: @escaping () -> Void,
        onStretch: @escaping (SwipeInteraction, CGFloat) -> Void,
        onStretchReset: @escaping () -> Void
    ) {
        self.store = store
        self.width = width
        self.canSwipeLeft = canSwipeLeft
        self.canSwipeRight = canSwipeRight
        self.onSwipeLeft = onSwipeLeft
        self.onSwipeRight = onSwipeRight
        self.onBackToUsage = onBackToUsage
        self.onStretch = onStretch
        self.onStretchReset = onStretchReset
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
                .contentShape(Rectangle())
                .islandPageSwipe(
                    isEnabled: canSwipeLeft || canSwipeRight,
                    canSwipeLeft: canSwipeLeft,
                    canSwipeRight: canSwipeRight,
                    onSwipeLeft: onSwipeLeft,
                    onSwipeRight: onSwipeRight,
                    onStretch: onStretch,
                    onStretchReset: onStretchReset
                )

            if store.items.isEmpty {
                Text("Drop files onto the island to park them here")
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.55))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 6)
                    .contentShape(Rectangle())
                    .islandPageSwipe(
                        isEnabled: canSwipeLeft || canSwipeRight,
                        canSwipeLeft: canSwipeLeft,
                        canSwipeRight: canSwipeRight,
                        onSwipeLeft: onSwipeLeft,
                        onSwipeRight: onSwipeRight,
                        onStretch: onStretch,
                        onStretchReset: onStretchReset
                    )
            } else {
                if store.items.count > 6 {
                    ScrollView(.vertical, showsIndicators: true) {
                        fileGrid
                    }
                    .frame(maxHeight: 164)
                } else {
                    fileGrid
                }

                Text("Drag any file out · click to reveal")
                    .font(.mono(8))
                    .foregroundStyle(.white.opacity(0.42))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                    .islandPageSwipe(
                        isEnabled: canSwipeLeft || canSwipeRight,
                        canSwipeLeft: canSwipeLeft,
                        canSwipeRight: canSwipeRight,
                        onSwipeLeft: onSwipeLeft,
                        onSwipeRight: onSwipeRight,
                        onStretch: onStretch,
                        onStretchReset: onStretchReset
                    )
            }
        }
        .padding(.horizontal, Design.expandedHorizontalPadding)
        .padding(.top, 36)
        .padding(.bottom, Design.expandedUsageBottomPadding)
        .frame(width: width, alignment: .topLeading)
        .background {
            GeometryReader { geometry in
                Color.clear.preference(key: IslandExpandedContentHeightKey.self, value: geometry.size.height)
            }
        }
        .foregroundStyle(.white)
        .monospacedDigit()
        .preferredColorScheme(.dark)
        .onAppear {
            store.pruneMissing()
        }
        .onDisappear {
            isClearHovered = false
        }
        .onExitCommand { onBackToUsage() }
        .contextMenu {
            if !store.items.isEmpty {
                Button("Clear Shelf") {
                    IslandHaptics.trigger(.alignment)
                    store.clearAll()
                }
                Divider()
            }
            Button("Back to Usage") { onBackToUsage() }
        }
    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: 6) {
            Image(systemName: "tray.and.arrow.down")
                .font(.system(size: 11))
                .foregroundStyle(.white.opacity(0.8))
                .accessibilityHidden(true)
            Text("SHELF")
                .font(.mono(8, weight: .semibold))
                .foregroundStyle(.white.opacity(0.7))
            Text("\(store.items.count)")
                .font(.mono(8))
                .foregroundStyle(.white.opacity(0.45))
                .contentTransition(.numericText())
                .animation(Motion.value, value: store.items.count)

            Spacer(minLength: 8)

            if !store.items.isEmpty {
                Button {
                    IslandHaptics.trigger(.alignment)
                    store.clearAll()
                } label: {
                    Text("Clear")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.white.opacity(isClearHovered ? 0.96 : 0.6))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(
                            .white.opacity(isClearHovered ? 0.1 : 0),
                            in: RoundedRectangle(cornerRadius: 5, style: .continuous)
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(IslandMicroPressButtonStyle(pressedScale: 0.9))
                .onHover { isClearHovered = $0 }
                .animation(Motion.micro, value: isClearHovered)
                .help("Clear shelf")
                .accessibilityLabel("Clear shelf")
            }
        }
    }

    // MARK: - Grid

    private var fileGrid: some View {
        LazyVGrid(columns: gridColumns, spacing: 8) {
            ForEach(store.items) { item in
                ShelfFileTile(
                    item: item,
                    onReveal: { store.revealInFinder(item) },
                    onOpen: { store.openItem(item) },
                    onCopyFile: { store.copyFile(item) },
                    onRemove: { store.remove(item) },
                    onClearAll: { store.clearAll() }
                )
            }
        }
        .animation(Motion.content, value: store.items.map(\.id))
    }
}

// MARK: - File tile

private struct ShelfFileTile: View {
    let item: ShelfFileItem
    let onReveal: () -> Void
    let onOpen: () -> Void
    let onCopyFile: () -> Void
    let onRemove: () -> Void
    let onClearAll: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false
    @State private var isRemoveHovered = false

    private var accessibilityDescription: String {
        if let formattedSize = item.formattedSize {
            return "\(item.name), \(formattedSize)"
        }
        return item.name
    }

    var body: some View {
        VStack(spacing: 4) {
            previewIcon

            VStack(spacing: 1) {
                Text(item.name)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .truncationMode(.middle)

                Text(item.formattedSize ?? " ")
                    .font(.mono(8))
                    .foregroundStyle(.white.opacity(0.5))
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity)
        .background(
            .white.opacity(isHovered ? 0.12 : 0.06),
            in: RoundedRectangle(cornerRadius: 9, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(.white.opacity(isHovered ? 0.12 : 0), lineWidth: 1)
        }
        .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        .onTapGesture {
            IslandHaptics.trigger(.alignment)
            onReveal()
        }
        .onDrag {
            NSItemProvider(object: item.url as NSURL)
        }
        .overlay(alignment: .topTrailing) {
            ZStack {
                if isHovered {
                    Button {
                        IslandHaptics.trigger(.alignment)
                        onRemove()
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(.white.opacity(isRemoveHovered ? 0.96 : 0.58))
                            .scaleEffect(isRemoveHovered && !reduceMotion ? 1.08 : 1)
                            .frame(width: 18, height: 18)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(IslandMicroPressButtonStyle(pressedScale: 0.88))
                    .onHover { isRemoveHovered = $0 }
                    .animation(Motion.micro, value: isRemoveHovered)
                    .padding(3)
                    .transition(.scale(scale: reduceMotion ? 1 : 0.85).combined(with: .opacity))
                    .help("Remove from shelf")
                    .accessibilityLabel("Remove \(item.name) from shelf")
                }
            }
            .animation(Motion.micro, value: isHovered)
        }
        .onHover { hovering in
            isHovered = hovering
            if !hovering {
                isRemoveHovered = false
            }
        }
        .animation(Motion.micro, value: isHovered)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityDescription)
        .accessibilityHint("Click to reveal in Finder or drag out to another app")
        .contextMenu {
            Button("Open") {
                IslandHaptics.trigger(.alignment)
                onOpen()
            }
            Button("Reveal in Finder") {
                IslandHaptics.trigger(.alignment)
                onReveal()
            }
            Button("Copy File") {
                IslandHaptics.trigger(.alignment)
                onCopyFile()
            }
            Divider()
            Button("Remove") {
                IslandHaptics.trigger(.alignment)
                onRemove()
            }
            Button("Clear Shelf") {
                IslandHaptics.trigger(.alignment)
                onClearAll()
            }
        }
    }

    @ViewBuilder
    private var previewIcon: some View {
        if !item.isDirectory, let thumbnail = ShelfThumbnailCache.thumbnail(for: item.url) {
            Image(nsImage: thumbnail)
                .resizable()
                .interpolation(.high)
                .scaledToFill()
                .frame(width: 32, height: 32)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                .accessibilityHidden(true)
        } else {
            Image(nsImage: AppIconCache.icon(for: item.url))
                .resizable()
                .interpolation(.high)
                .scaledToFit()
                .frame(width: 32, height: 32)
                .accessibilityHidden(true)
        }
    }
}
