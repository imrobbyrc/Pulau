import AppKit
import SwiftUI
import UniformTypeIdentifiers

// Gesture physics, haptics, and battery surface polish in this file are adapted
// from DynamicNotch (https://github.com/jackson-storm/DynamicNotch), GPL-3.0.
// See THIRD_PARTY_NOTICES.md.

private struct ExpandedContentTransitionModifier: ViewModifier {
    var blur: CGFloat
    var opacity: Double
    var scaleX: CGFloat
    var scaleY: CGFloat
    var anchor: UnitPoint

    func body(content: Content) -> some View {
        content
            .scaleEffect(x: scaleX, y: scaleY, anchor: anchor)
            .blur(radius: blur)
            .opacity(opacity)
    }
}

extension AnyTransition {
    static var dynamicExpandedInsertion: AnyTransition {
        .modifier(
            active: ExpandedContentTransitionModifier(blur: 20, opacity: 0, scaleX: 0.6, scaleY: 0.2, anchor: .center),
            identity: ExpandedContentTransitionModifier(blur: 0, opacity: 1, scaleX: 1, scaleY: 1, anchor: .center)
        )
    }

    static var dynamicExpandedRemoval: AnyTransition {
        .modifier(
            active: ExpandedContentTransitionModifier(blur: 20, opacity: 0, scaleX: 0.4, scaleY: 0.2, anchor: .center),
            identity: ExpandedContentTransitionModifier(blur: 0, opacity: 1, scaleX: 1, scaleY: 1, anchor: .center)
        )
    }
}

/// The rounded island grows from the notch and shrinks before the panel hides.
struct IslandBannerView: View {
    @ObservedObject var presenter: BannerPresenter
    @ObservedObject var glm: GLMUsageStore
    @ObservedObject var codex: CodexUsageStore
    @ObservedObject var claude: ClaudeUsageStore
    @ObservedObject var antigravity: AGYUsageStore
    @ObservedObject var devices: DeviceBatteryStore
    @ObservedObject var compress: VideoCompressStore
    @ObservedObject var imageCompress: ImageCompressStore
    @ObservedObject var shelf: FileShelfStore
    @ObservedObject var sessionCenter: PiSessionCenterStore
    @ObservedObject var vault: BitwardenVaultStore
    @ObservedObject var clipboard: ClipboardHistoryStore
    @ObservedObject var commands: CommandSnippetsStore
    @ObservedObject var keepAwake: KeepAwakeStore
    let notchWidth: CGFloat
    var isFloating: Bool = false
    let onPresentationSizeChange: () -> Void
    var onNotificationSwipeDown: (() -> Void)? = nil
    var onFileDropEnded: (() -> Void)? = nil
    var onCompressFinished: (() -> Void)? = nil
    var onImageCompressFinished: (() -> Void)? = nil
    var onOpenUsageSettings: (() -> Void)? = nil
    private enum DropHoverZone: Equatable {
        case shelf
        case compress
    }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var swipeEffect = IslandSwipeEffect()
    @State private var activeDropZone: DropHoverZone?
    @State private var dropExitTask: Task<Void, Never>?

    private var acceptsAnyFileDrop: Bool {
        shelf.isEnabled || compress.isEnabled || imageCompress.isEnabled
    }

    private var acceptsCompressDrop: Bool {
        compress.isEnabled || imageCompress.isEnabled
    }

    private var isAnyDropTargeted: Bool {
        acceptsAnyFileDrop && presenter.isFileDropTargeted
    }

    private var hasBatteryPage: Bool {
        (devices.isEnabled && (devices.macBattery != nil || !devices.devices.isEmpty)) || keepAwake.isEnabled
    }

    private var availableIdlePages: [IslandIdlePage] {
        var pages: [IslandIdlePage] = [.usage]
        if vault.isEnabled { pages.append(.vault) }
        if clipboard.isEnabled { pages.append(.clipboard) }
        if commands.isEnabled { pages.append(.commands) }
        if shelf.isEnabled { pages.append(.shelf) }
        if hasBatteryPage { pages.append(.battery) }
        return pages
    }

    private var maximumSurfaceWidth: CGFloat {
        Design.maximumSurfaceWidth(notchWidth: notchWidth)
    }
    private var islandWidth: CGFloat {
        presenter.presentationWidth(minimum: notchWidth, maximum: maximumSurfaceWidth)
    }
    private var contentTopClearance: CGFloat {
        isFloating ? 8 : Design.notchContentTopClearance
    }
    private var activeAllowsPressScale: Bool {
        presenter.activeContentDescriptor?.allowsPressScale ?? true
    }
    private var contentTransition: AnyTransition {
        reduceMotion
            ? .opacity
            : .asymmetric(
                insertion: .opacity.combined(with: .scale(scale: 0.98, anchor: .top)),
                removal: .opacity.combined(with: .scale(scale: 0.99, anchor: .top))
            )
    }

    private var expandedContentTransition: AnyTransition {
        reduceMotion
            ? .opacity
            : .asymmetric(
                insertion: .dynamicExpandedInsertion,
                removal: .dynamicExpandedRemoval
            )
    }

    var body: some View {
        ZStack(alignment: .top) {
            if let alert = presenter.quotaAlert {
                QuotaLiquidAlert(alert: alert, state: presenter.state, notchWidth: notchWidth)
                    .transition(.opacity)
            } else {
                surface
                    .blur(radius: swipeEffect.blurRadius)
                    .opacity(swipeEffect.opacity)
                    .scaleEffect(x: swipeEffect.scaleX, y: swipeEffect.scaleY, anchor: .top)
                    .transition(.opacity)
            }
        }
        .padding(.top, isFloating ? IslandDisplayMetrics.floatingTopInset : 0)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .onChange(of: activeDropZone) { _, zone in
            if zone != nil { IslandHaptics.trigger(.alignment) }
        }
        .onChange(of: presenter.isFileDropTargeted) { _, _ in
            onPresentationSizeChange()
        }
        .onChange(of: presenter.presentationHeight) { _, _ in onPresentationSizeChange() }
        .onChange(of: presenter.measuredExpandedContentWidth) { _, _ in onPresentationSizeChange() }
        .onChange(of: presenter.state) { _, newState in
            onPresentationSizeChange()
            // Leaving the expanded surface always lands back on the usage page.
            if newState != .full, presenter.activeIdlePage != .usage {
                presenter.setIdlePage(.usage)
            }
        }
        .onChange(of: vault.isEnabled) { _, enabled in
            if !enabled, presenter.activeIdlePage == .vault {
                presenter.setIdlePage(.usage)
            }
        }
        .onChange(of: clipboard.isEnabled) { _, enabled in
            if !enabled, presenter.activeIdlePage == .clipboard {
                presenter.setIdlePage(.usage)
            }
        }
        .onChange(of: commands.isEnabled) { _, enabled in
            if !enabled, presenter.activeIdlePage == .commands {
                presenter.setIdlePage(.usage)
            }
        }
        .onChange(of: shelf.isEnabled) { _, enabled in
            if !enabled, presenter.activeIdlePage == .shelf {
                presenter.setIdlePage(.usage)
            }
        }
        .onChange(of: hasBatteryPage) { _, available in
            if !available, presenter.activeIdlePage == .battery {
                presenter.setIdlePage(.usage)
            }
        }
        .onChange(of: presenter.quotaAlert) { _, _ in onPresentationSizeChange() }
    }

    @ViewBuilder
    private var surface: some View {
        let expanded = presenter.state == .full
        let minimal = presenter.state == .minimal
        let surfaceWidth = islandWidth
        let contentWidth = max(1, surfaceWidth - 2 * Design.islandShoulderInset)
        let compactNotificationHeight = max(
            1,
            presenter.presentationHeight - (Design.notchContentTopClearance - contentTopClearance)
        )
        let baseExpandedHeight = (isFloating && (presenter.note != nil || presenter.batteryAlert != nil || presenter.deviceConnectionAlert != nil))
            ? compactNotificationHeight
            : presenter.presentationHeight
        let surfaceHeight: CGFloat? = expanded
            ? (isAnyDropTargeted ? max(134, baseExpandedHeight) : baseExpandedHeight)
            : IslandState.collapsedDefaultHeight
        let baseTopRadius: CGFloat = isFloating
            ? (expanded ? 28 : IslandState.collapsedDefaultHeight / 2)
            : (expanded ? Design.expandedTopRadius : IslandState.compactTopRadius)
        let baseBottomRadius: CGFloat = isFloating
            ? (expanded ? 28 : IslandState.collapsedDefaultHeight / 2)
            : (expanded ? Design.expandedBottomRadius : IslandState.compactBottomRadius)
        let topRadius = baseTopRadius + swipeEffect.cornerRadiusExpansion
        let bottomRadius = baseBottomRadius + swipeEffect.cornerRadiusExpansion
        let shape = NotchSurfaceShape(topRadius: topRadius, bottomRadius: bottomRadius)
        VStack(spacing: 0) {
            if expanded {
                if isAnyDropTargeted {
                    dropZoneContent
                        .transition(contentTransition)
                } else {
                    if presenter.hasExpandedTransientContent {
                        // Keep interactive request/notification content below the physical notch.
                        Color.clear.frame(height: contentTopClearance)
                    }
                    IslandExpandedSurfaceContent(
                        presenter: presenter,
                        glm: glm,
                        codex: codex,
                        claude: claude,
                        antigravity: antigravity,
                        devices: devices,
                        compress: compress,
                        imageCompress: imageCompress,
                        shelf: shelf,
                        sessionCenter: sessionCenter,
                        vault: vault,
                        clipboard: clipboard,
                        commands: commands,
                        keepAwake: keepAwake,
                        surfaceWidth: surfaceWidth,
                        notchWidth: notchWidth,
                        contentWidth: contentWidth,
                        surfaceHeight: surfaceHeight,
                        contentTopClearance: contentTopClearance,
                        contentTransition: contentTransition,
                        expandedContentTransition: expandedContentTransition,
                        activeAllowsPressScale: activeAllowsPressScale,
                        pageContentTranslation: swipeEffect.pageContentTranslation,
                        isPageSwiping: swipeEffect.isPageSwipe,
                        availableIdlePages: availableIdlePages,
                        onStretch: updateSwipeEffect,
                        onStretchReset: resetSwipeEffect,
                        onPresentationSizeChange: onPresentationSizeChange,
                        onNotificationSwipeDown: onNotificationSwipeDown,
                        onCompressFinished: onCompressFinished,
                        onImageCompressFinished: onImageCompressFinished,
                        onOpenUsageSettings: onOpenUsageSettings
                    )
                }
            }
        }
        .frame(width: surfaceWidth, height: surfaceHeight, alignment: .top)
        .contentShape(Rectangle())
        .onDrop(
            of: [UTType.fileURL],
            delegate: IslandFileDropDelegate(
                isEnabled: acceptsAnyFileDrop,
                surfaceWidth: surfaceWidth,
                shelfEnabled: shelf.isEnabled,
                compressEnabled: acceptsCompressDrop,
                onEnterOrMove: { zone in handleDropHover(zone: zone) },
                onExit: { scheduleDropExit() },
                onPerform: { zone, providers in performRoutedDrop(zone: zone, providers: providers) }
            )
        )
        .background {
            IslandSwipeMonitor(config: swipeMonitorConfig).allowsHitTesting(false)
        }
        .clipShape(shape)
        .onPreferenceChange(IslandRequestContentHeightKey.self) {
            presenter.updateMeasuredRequestHeight($0 + contentTopClearance)
            onPresentationSizeChange()
        }
        .onPreferenceChange(IslandExpandedContentHeightKey.self) {
            // Usage already includes its own top/bottom padding; request and
            // notification content still need physical-notch clearance added.
            if presenter.note == nil, presenter.agentRequest == nil {
                presenter.updateMeasuredExpandedHeight($0)
            } else {
                presenter.updateMeasuredExpandedHeight($0 + contentTopClearance)
            }
            onPresentationSizeChange()
        }
        .onPreferenceChange(IslandExpandedContentWidthKey.self) { width in
            guard width > 0,
                  (presenter.measuredExpandedContentWidth ?? 0) < maximumSurfaceWidth else { return }
            presenter.updateMeasuredExpandedContentWidth(width)
            onPresentationSizeChange()
        }
        .overlay(alignment: .top) {
            let compactHeight = IslandState.collapsedDefaultHeight
            let pendingRequests = presenter.pendingAgentRequests
            Group {
                if minimal, let alert = presenter.batteryAlert, alert.isMinimalOnly {
                    chargingMinimalIndicator(alert)
                        .frame(width: islandWidth, height: compactHeight)
                } else {
                    Button(action: presenter.expandFromView) {
                        Group {
                            if minimal, !pendingRequests.isEmpty {
                                splitRequestStrip(for: pendingRequests)
                            } else {
                                HStack(spacing: 12) {
                                    minimalProvider(icon: "codex", name: "Codex", value: codex.error == nil ? codex.primaryRemaining : nil)
                                    Spacer(minLength: 12)
                                    minimalProvider(icon: "zai", name: "GLM", value: glm.error == nil ? glm.primaryRemaining : nil)
                                }
                            }
                        }
                        .padding(.leading, IslandState.compactLeadingInset)
                        .padding(.trailing, IslandState.compactTrailingInset)
                        .frame(width: islandWidth, height: compactHeight)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(pendingRequests.isEmpty && minimal ? "Show agent usage details" : "Show pending agent request")
                    .frame(width: islandWidth, height: compactHeight)
                    .contextMenu { IslandHistoryMenu(presenter: presenter) }
                }
            }
            .opacity(minimal ? 1 : 0)
            .allowsHitTesting(presenter.state != .full && presenter.note == nil)
            .accessibilityHidden(presenter.state == .full || presenter.note != nil)
            .clipped()
            .islandDragSwipe(
                isEnabled: canRestoreHiddenRequest,
                allowsDismiss: canRestoreHiddenRequest,
                onStretch: updateSwipeEffect,
                onStretchReset: resetSwipeEffect,
                onDismiss: {
                    IslandHaptics.trigger(.alignment)
                    presenter.expandFromView()
                }
            )
        }
        .background {
            if presenter.look != .systemExperimental {
                ZStack {
                    shape.fill(.black)
                        .shadow(color: .black.opacity(expanded ? 0.25 : 0), radius: 12, y: 12)
                    shape.fill(.black)
                        .shadow(color: .black.opacity(expanded ? 0.25 : 0), radius: 5, y: 4)
                    shape.blendMode(.destinationOut)
                }
                .compositingGroup()
            }
            switch presenter.look {
            case .glassy:
                GlassSurface(look: presenter.look, shape: shape, topRadius: topRadius, bottomRadius: bottomRadius)
                // Opaque through the notch band, then a seamless fade into the
                // native glass below — multi-stop S-curve so the transition
                // reads organic, not boxy.
                shape.fill(.black)
                    .mask(
                        LinearGradient(
                            stops: [
                                .init(color: .black, location: 0),
                                .init(color: .black, location: 0.31),
                                .init(color: .black.opacity(0.9), location: 0.4),
                                .init(color: .black.opacity(0.62), location: 0.5),
                                .init(color: .black.opacity(0.32), location: 0.6),
                                .init(color: .black.opacity(0.12), location: 0.7),
                                .init(color: .black.opacity(0), location: 0.8),
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
            case .solid:
                shape.fill(.black)
            case .systemExperimental:
                Color.clear.modifier(
                    AnimatablePrivateGlassBackdrop(
                        topRadius: topRadius,
                        bottomRadius: bottomRadius
                    )
                )
            }
            if presenter.look != .solid {
                shape.fill(.black)
                    .opacity(presenter.state == .minimal ? 1 : 0)
            }
        }
    }

    private var canRestoreHiddenRequest: Bool {
        presenter.isAgentRequestHidden
            && presenter.pendingAgentRequests.first != nil
            && presenter.state != .full
    }

    private var swipeMonitorConfig: IslandSwipeMonitorConfig {
        let request = presenter.agentRequest
        let note = presenter.note
        let deviceAlert = presenter.deviceConnectionAlert
        let expanded = presenter.state == .full && presenter.quotaAlert == nil
        let dismissable = expanded && (request != nil || note != nil || deviceAlert != nil)
        // Horizontal paging applies while the idle card (Usage / Vault /
        // Battery) owns the surface — requests, notifications, battery alerts,
        // device connect toasts, and compress cards keep their own swipe semantics.
        let idleOwnsSurface = expanded && request == nil && note == nil
            && presenter.batteryAlert == nil && deviceAlert == nil
            && presenter.compressJob == nil && presenter.imageCompressJob == nil
        let pages = availableIdlePages
        let currentIndex = pages.firstIndex(of: presenter.activeIdlePage) ?? 0
        let canPageNext = idleOwnsSurface && currentIndex + 1 < pages.count
        let canPagePrev = idleOwnsSurface && currentIndex > 0
        let restoreHidden = canRestoreHiddenRequest
        var config = IslandSwipeMonitorConfig()
        config.canSwipeUp = false
        config.canSwipeDown = dismissable || restoreHidden
        config.canSwipeHorizontal = dismissable || canPageNext || canPagePrev
        config.canPageSwipeLeft = dismissable || canPageNext
        config.canPageSwipeRight = dismissable || canPagePrev
        config.horizontalFeedback = dismissable ? .dismiss : .page
        config.onSwipeDown = { [presenter] in
            if dismissable {
                IslandHaptics.trigger(.generic)
                if request != nil {
                    presenter.hideAgentRequest()
                } else if deviceAlert != nil {
                    presenter.clearDeviceConnectionAlert()
                } else {
                    onNotificationSwipeDown?()
                }
            } else if restoreHidden {
                IslandHaptics.trigger(.alignment)
                presenter.expandFromView()
            }
        }
        config.onSwipeHorizontalDirectional = { [presenter] swipedLeft in
            if dismissable {
                IslandHaptics.trigger(.generic)
                if request != nil {
                    presenter.hideAgentRequest()
                } else if deviceAlert != nil {
                    presenter.clearDeviceConnectionAlert()
                } else {
                    onNotificationSwipeDown?()
                }
            } else if idleOwnsSurface {
                let delta = swipedLeft ? 1 : -1
                if presenter.stepIdlePage(delta: delta, availablePages: pages) {
                    IslandHaptics.trigger(.alignment)
                }
            }
        }
        config.onStretchChanged = { interaction, progress in
            updateSwipeEffect(interaction, progress)
        }
        config.onStretchReset = {
            resetSwipeEffect()
        }
        return config
    }

    private func updateSwipeEffect(_ interaction: SwipeInteraction, _ progress: CGFloat) {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            swipeEffect.interaction = interaction
            swipeEffect.progress = progress
        }
    }

    private func resetSwipeEffect() {
        guard swipeEffect.interaction != nil || swipeEffect.progress != 0 else { return }
        withAnimation(Motion.content) {
            swipeEffect = IslandSwipeEffect()
        }
    }

    nonisolated private static func extractFileURL(from item: (any NSSecureCoding)?) -> URL? {
        switch item {
        case let loaded as URL: loaded
        case let loaded as NSURL: loaded as URL
        case let data as Data: URL(dataRepresentation: data, relativeTo: nil)
        default: nil
        }
    }

    private func handleDropHover(zone: DropHoverZone?) {
        guard acceptsAnyFileDrop else { return }
        dropExitTask?.cancel()
        dropExitTask = nil
        if !presenter.isFileDropTargeted {
            presenter.setFileDropTargeted(true)
        }
        if activeDropZone != zone {
            activeDropZone = zone
        }
    }

    private func scheduleDropExit() {
        dropExitTask?.cancel()
        dropExitTask = Task { @MainActor in
            do { try await Task.sleep(for: .milliseconds(180)) } catch { return }
            guard !Task.isCancelled else { return }
            dropExitTask = nil
            activeDropZone = nil
            presenter.setFileDropTargeted(false)
            presenter.dismiss()
            onFileDropEnded?()
        }
    }

    private func performRoutedDrop(zone: DropHoverZone?, providers: [NSItemProvider]) -> Bool {
        guard acceptsAnyFileDrop else { return false }
        dropExitTask?.cancel()
        dropExitTask = nil
        activeDropZone = nil
        presenter.setFileDropTargeted(false)
        // Resume queued notifications after the drop lands; deferred to the
        // next runloop turn so compress jobs register first.
        DispatchQueue.main.async { onFileDropEnded?() }
        switch zone {
        case .shelf:
            return handleShelfDrop(providers)
        case .compress:
            return handleCompressDrop(providers)
        case nil:
            if shelf.isEnabled && !acceptsCompressDrop {
                return handleShelfDrop(providers)
            }
            if !shelf.isEnabled && acceptsCompressDrop {
                return handleCompressDrop(providers)
            }
            return handleSmartFallbackDrop(providers)
        }
    }

    /// Fallback drop handler when a file drops without a split zone selected:
    /// routes video/image files to compression and everything else to Shelf.
    private func handleSmartFallbackDrop(_ providers: [NSItemProvider]) -> Bool {
        let compress = self.compress
        let imageCompress = self.imageCompress
        let shelf = self.shelf
        let presenter = self.presenter
        var acceptedAny = false
        for provider in providers where provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            acceptedAny = true
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                guard let url = Self.extractFileURL(from: item) else { return }
                Task { @MainActor in
                    if compress.isEnabled && VideoCompressPlan.isAcceptedFile(url) {
                        compress.enqueue([url])
                    } else if imageCompress.isEnabled && ImageCompressPlan.isAcceptedFile(url) {
                        imageCompress.enqueue([url])
                    } else if shelf.isEnabled {
                        shelf.add([url])
                        presenter.expandFromView()
                        presenter.setIdlePage(.shelf)
                    }
                }
            }
        }
        return acceptedAny
    }

    /// Routes dropped video files to `VideoCompressStore` and image files to
    /// `ImageCompressStore`. Unrecognized files are ignored.
    private func handleCompressDrop(_ providers: [NSItemProvider]) -> Bool {
        guard acceptsCompressDrop else { return false }
        let compress = self.compress
        let imageCompress = self.imageCompress
        var acceptedAny = false
        for provider in providers where provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            acceptedAny = true
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                guard let url = Self.extractFileURL(from: item) else { return }
                Task { @MainActor in
                    if compress.isEnabled && VideoCompressPlan.isAcceptedFile(url) {
                        compress.enqueue([url])
                    } else if imageCompress.isEnabled && ImageCompressPlan.isAcceptedFile(url) {
                        imageCompress.enqueue([url])
                    }
                }
            }
        }
        return acceptedAny
    }

    /// Adds dropped files to the temporary File Shelf and surfaces the Shelf page.
    private func handleShelfDrop(_ providers: [NSItemProvider]) -> Bool {
        guard shelf.isEnabled else { return false }
        let shelf = self.shelf
        let presenter = self.presenter
        var acceptedAny = false
        for provider in providers where provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            acceptedAny = true
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                guard let url = Self.extractFileURL(from: item) else { return }
                Task { @MainActor in
                    shelf.add([url])
                    presenter.expandFromView()
                    presenter.setIdlePage(.shelf)
                }
            }
        }
        return acceptedAny
    }

    private var compressDropSubtitle: String {
        if compress.isEnabled && imageCompress.isEnabled { return "Video & images" }
        if compress.isEnabled { return "Video files" }
        return "Image files"
    }

    /// Native drop targets rendered directly inside Pulau's own notch surface
    /// (sharing the real Liquid Glass/solid silhouette, physical notch top
    /// clearance, and concentric inner corners). All drag hit-testing is owned
    /// by the single `IslandFileDropDelegate` on `surface` so moving across
    /// tiles never flickers.
    @ViewBuilder
    private var dropZoneContent: some View {
        Group {
            if shelf.isEnabled && acceptsCompressDrop {
                HStack(spacing: 10) {
                    dropTargetTile(
                        title: "File Shelf",
                        subtitle: "Park & drag out",
                        symbol: "tray.and.arrow.down",
                        tint: .mint,
                        isHovered: activeDropZone == .shelf,
                        accessibilityLabel: "Drop to File Shelf"
                    )

                    dropTargetTile(
                        title: "Compress",
                        subtitle: compressDropSubtitle,
                        symbol: "arrow.down.to.line.compact",
                        tint: .blue,
                        isHovered: activeDropZone == .compress,
                        accessibilityLabel: "Drop to Compress"
                    )
                }
            } else if shelf.isEnabled {
                dropTargetTile(
                    title: "Drop to File Shelf",
                    subtitle: "Park files and drag them out anytime",
                    symbol: "tray.and.arrow.down",
                    tint: .mint,
                    isHovered: isAnyDropTargeted,
                    accessibilityLabel: "Drop to File Shelf"
                )
            } else {
                dropTargetTile(
                    title: "Drop to Compress",
                    subtitle: compressDropSubtitle,
                    symbol: "arrow.down.to.line.compact",
                    tint: .blue,
                    isHovered: isAnyDropTargeted,
                    accessibilityLabel: "Drop to Compress"
                )
            }
        }
        .padding(.horizontal, 36)
        .padding(.top, isFloating ? 14 : Design.notchContentTopClearance)
        .padding(.bottom, 18)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .foregroundStyle(.white)
        .preferredColorScheme(.dark)
        .allowsHitTesting(false)
    }

    private struct IslandFileDropDelegate: DropDelegate {
        let isEnabled: Bool
        let surfaceWidth: CGFloat
        let shelfEnabled: Bool
        let compressEnabled: Bool
        let onEnterOrMove: (DropHoverZone?) -> Void
        let onExit: () -> Void
        let onPerform: (DropHoverZone?, [NSItemProvider]) -> Bool

        private func zone(for info: DropInfo) -> DropHoverZone? {
            guard isEnabled else { return nil }
            if shelfEnabled && compressEnabled {
                return info.location.x < surfaceWidth / 2 ? .shelf : .compress
            }
            if shelfEnabled { return .shelf }
            if compressEnabled { return .compress }
            return nil
        }

        func validateDrop(info: DropInfo) -> Bool {
            isEnabled && info.hasItemsConforming(to: [UTType.fileURL])
        }

        func dropEntered(info: DropInfo) {
            guard validateDrop(info: info) else { return }
            onEnterOrMove(zone(for: info))
        }

        func dropUpdated(info: DropInfo) -> DropProposal? {
            guard validateDrop(info: info) else { return DropProposal(operation: .forbidden) }
            onEnterOrMove(zone(for: info))
            return DropProposal(operation: .copy)
        }

        func dropExited(info: DropInfo) {
            onExit()
        }

        func performDrop(info: DropInfo) -> Bool {
            guard validateDrop(info: info) else { return false }
            let providers = info.itemProviders(for: [UTType.fileURL])
            return onPerform(zone(for: info), providers)
        }
    }

    private func dropTargetTile(
        title: String,
        subtitle: String,
        symbol: String,
        tint: Color,
        isHovered: Bool,
        accessibilityLabel: String
    ) -> some View {
        let tileShape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        return VStack(spacing: 4) {
            Image(systemName: symbol)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(isHovered ? tint : .white.opacity(0.85))
                .scaleEffect(isHovered && !reduceMotion ? 1.08 : 1)
                .offset(y: isHovered && !reduceMotion ? -2 : 0)
                .accessibilityHidden(true)
            Text(title)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(.white.opacity(isHovered ? 1 : 0.9))
                .lineLimit(1)
            Text(subtitle)
                .font(.system(size: 9.5))
                .foregroundStyle(.white.opacity(isHovered ? 0.72 : 0.48))
                .lineLimit(1)
        }
        .padding(.horizontal, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            tileShape.fill(.white.opacity(isHovered ? 0.11 : 0.055))
            if isHovered {
                tileShape.fill(tint.opacity(0.14))
            }
        }
        .overlay {
            if isHovered {
                tileShape.strokeBorder(tint.opacity(0.68), lineWidth: 1.25)
            } else {
                tileShape.strokeBorder(
                    .white.opacity(0.18),
                    style: StrokeStyle(lineWidth: 1, dash: [4, 3])
                )
            }
        }
        .contentShape(tileShape)
        .scaleEffect(isHovered && !reduceMotion ? 1.015 : 1)
        .animation(Motion.micro, value: isHovered)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityLabel)
    }

    /// Charging alert: a pulsing green bolt and current level in the compact
    /// trailing wing (or centered on notchless floating displays), with no
    /// expanded card.
    private func chargingMinimalIndicator(_ alert: BatteryAlert) -> some View {
        HStack(spacing: 0) {
            Spacer(minLength: 0)
            HStack(spacing: 4) {
                Image(systemName: alert.minimalSymbolName)
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(.green)
                    .symbolEffect(.pulse, options: .repeating, isActive: !reduceMotion)
                    .accessibilityHidden(true)
                Text("\(alert.percentage)%")
                    .font(.mono(11, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.92))
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .animation(Motion.value, value: alert.percentage)
                    .accessibilityHidden(true)
            }
            if isFloating { Spacer(minLength: 0) }
        }
        .padding(.trailing, isFloating ? 0 : IslandState.compactTrailingInset)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(alert.accessibilityLabel)
    }

    private func splitRequestStrip(for requests: [PiAgentRequest]) -> some View {
        let leading = requests.first
        let trailingCount = max(0, requests.count - 1)
        return HStack(spacing: 12) {
            if let leading {
                HStack(spacing: 6) {
                    Image(systemName: leading.kind == .approval
                        ? "hand.raised.fill"
                        : leading.kind == .credential ? "key.fill" : "questionmark.circle.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(leading.kind == .approval
                            ? Color.orange
                            : leading.kind == .credential ? Color.mint : Color.cyan)
                    Text(leading.title)
                        .font(.system(size: 10, weight: .semibold))
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }

            Spacer(minLength: 12)

            if trailingCount > 0 {
                Text("+\(trailingCount)")
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(.white.opacity(0.14), in: Capsule())
            }
        }
        .foregroundStyle(.white)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(requests.count) pending agent requests; first, \(leading?.title ?? "request")")
    }

    private func minimalProvider(icon: String, name: String, value: Double?) -> some View {
        HStack(spacing: 4) {
            ProviderIcon(name: icon, size: 14)
            Text(percentage(value))
                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                .lineLimit(1)
                .contentTransition(.numericText())
                .animation(Motion.value, value: value)
        }
        .foregroundStyle(.white)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(name), 5 hour remaining \(percentage(value))")
    }

    private func percentage(_ value: Double?) -> String {
        value.map { "\(Int($0.rounded()))%" } ?? "—"
    }

}

private struct PressScaleModifier: ViewModifier {
    var scale: CGFloat
    var isEnabled: Bool = true
    @GestureState private var isPressed = false

    func body(content: Content) -> some View {
        content
            .scaleEffect(isPressed && isEnabled ? scale : 1, anchor: .top)
            .animation(Motion.content, value: isPressed)
            .simultaneousGesture(
                DragGesture(minimumDistance: 0)
                    .updating($isPressed) { _, state, _ in
                        if isEnabled { state = true }
                    }
            )
    }
}

extension View {
    func islandPressScale(scale: CGFloat = 0.975, isEnabled: Bool = true) -> some View {
        modifier(PressScaleModifier(scale: scale, isEnabled: isEnabled))
    }
}

@MainActor
enum IslandHaptics {
    static func trigger(
        _ pattern: NSHapticFeedbackManager.FeedbackPattern = .generic,
        performanceTime: NSHapticFeedbackManager.PerformanceTime = .now
    ) {
        guard !Motion.reduce else { return }
        NSHapticFeedbackManager.defaultPerformer.perform(pattern, performanceTime: performanceTime)
    }
}

struct QuotaLiquidAlert: View {
    private let alert: QuotaAlert
    let state: IslandState
    let notchWidth: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var phaseStart = Date.now
    @State private var from: CGFloat = 0
    @State private var target: CGFloat = 0
    @State private var animationPaused = false

    init(alert: QuotaAlert, state: IslandState, notchWidth: CGFloat) {
        self.alert = alert
        self.state = state
        self.notchWidth = notchWidth
    }

    static let duration = 2.0
    static let diameter: CGFloat = 23.04
    static let bubbleWidth: CGFloat = 28
    static let bubbleHeight: CGFloat = 20
    static let bubbleRadius: CGFloat = 7

    private static var bubbleRect: CGRect {
        CGRect(x: 0, y: (32 - bubbleHeight) / 2, width: bubbleWidth, height: bubbleHeight)
    }

    private static func bubblePath(centerX: CGFloat) -> Path {
        var rect = bubbleRect
        rect.origin.x = centerX - bubbleWidth / 2
        return Path(roundedRect: rect, cornerSize: CGSize(width: bubbleRadius, height: bubbleRadius), style: .continuous)
    }
    static func progress(elapsed: TimeInterval, closing: Bool) -> CGFloat {
        let t = min(1, max(0, elapsed / duration))
        return CGFloat(closing ? 1 - t : t)
    }

    static func spread(_ progress: CGFloat) -> CGFloat {
        let t = min(1, max(0, (progress - 0.12) / 0.88))
        return t * t * (3 - 2 * t)
    }

    static func restingX(notchWidth: CGFloat) -> CGFloat {
        let edge = 220 + notchWidth / 2
        return edge - 20 + diameter / 2 + (55.5 - diameter / 2) * 0.7
    }

    static func outsideNotch(notchWidth: CGFloat) -> Path {
        var mask = Path(CGRect(x: 0, y: 0, width: 440, height: 72))
        mask.addPath(IslandShape(topRadius: 20, bottomRadius: 7).path(in: CGRect(x: 220 - notchWidth / 2, y: 0, width: notchWidth, height: 32)))
        return mask
    }

    static func bridge(circleX: CGFloat, notchWidth: CGFloat) -> Path {
        let start = 220 + notchWidth / 2 - 20
        let end = circleX - bubbleWidth / 2 + 6
        let gap = end - start
        let finalGap = restingX(notchWidth: notchWidth) - bubbleWidth / 2 + 6 - start
        let breakGap = finalGap * 0.88
        let pinchStart = breakGap * 0.75
        guard gap > 0, gap < breakGap else { return Path() }
        let t = min(1, max(0, (gap - pinchStart) / (breakGap - pinchStart)))
        let pinch = 1 - t * t * (3 - 2 * t)
        let halfBase = 15 * pinch
        let halfNeck = min(diameter / 2 - 0.5, 300.0 / 31.0) * pinch
        var path = Path()
        path.move(to: CGPoint(x: start, y: 16 - halfBase))
        path.addCurve(to: CGPoint(x: end, y: 16 - halfNeck),
                      control1: CGPoint(x: start + gap * 0.4, y: 16 - halfBase),
                      control2: CGPoint(x: end - gap * 0.35, y: 16 - halfNeck))
        path.addLine(to: CGPoint(x: end, y: 16 + halfNeck))
        path.addCurve(to: CGPoint(x: start, y: 16 + halfBase),
                      control1: CGPoint(x: end - gap * 0.35, y: 16 + halfNeck),
                      control2: CGPoint(x: start + gap * 0.4, y: 16 + halfBase))
        path.closeSubpath()
        return path
    }

    var body: some View {
        TimelineView(.animation(paused: animationPaused)) { timeline in
            let amount = Self.progress(elapsed: timeline.date.timeIntervalSince(phaseStart), closing: false)
            let progress = reduceMotion ? 1.0 : from + (target - from) * amount
            let spread = Self.spread(progress)
            let origin = 220 + notchWidth / 2 - 20 - Self.diameter / 2
            let restingX = Self.restingX(notchWidth: notchWidth)
            let circleX = origin + (restingX - origin) * spread
            ZStack(alignment: .topLeading) {
                Canvas { context, _ in
                    context.clip(to: Self.outsideNotch(notchWidth: notchWidth), style: FillStyle(eoFill: true))
                    if reduceMotion {
                        context.fill(Self.bubblePath(centerX: restingX), with: .color(.black))
                    } else if progress > 0 {
                        context.fill(Self.bridge(circleX: circleX, notchWidth: notchWidth), with: .color(.black))
                        context.fill(Self.bubblePath(centerX: circleX), with: .color(.black))
                    }
                }
                .accessibilityHidden(true)
                bubbleContent
                .foregroundStyle(.white)
                .frame(width: Self.bubbleWidth, height: Self.bubbleHeight)
                .offset(x: (reduceMotion ? restingX : circleX) - Self.bubbleWidth / 2, y: (32 - Self.bubbleHeight) / 2)
                .opacity(min(1, max(0, (spread - 0.8) / 0.15)))
            }
            .frame(width: 440, height: 72)
        }
        .opacity(reduceMotion && state != .full ? 0 : 1)
        .onAppear {
            from = 0
            target = state == .full ? 1 : 0
            phaseStart = .now
        }
        .onChange(of: state) { old, new in
            guard old != new else { return }
            let amount = Self.progress(elapsed: Date.now.timeIntervalSince(phaseStart), closing: false)
            from += (target - from) * amount
            target = new == .full ? 1 : 0
            phaseStart = .now
        }
        .task(id: state == .full) {
            animationPaused = false
            do { try await Task.sleep(for: .seconds(Self.duration + 0.05)) } catch { return }
            animationPaused = true
        }
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
    }

    private var bubbleContent: some View {
        VStack(spacing: 0) {
            ProviderIcon(name: alert.provider.iconAsset, size: 8)
            Text("\(alert.remaining)%")
                .font(.system(size: 7, weight: .bold, design: .monospaced))
        }
    }

    private var accessibilityText: String {
        "\(alert.provider.displayName), 5 hour remaining \(alert.remaining) percent"
    }
}

struct ProviderIcon: View {
    let name: String
    var size: CGFloat = 24

    var body: some View {
        Group {
            if let image = Self.image(named: name) {
                Image(nsImage: image).renderingMode(.template).resizable().scaledToFit()
            } else {
                Image(systemName: "circle.dashed").resizable().scaledToFit()
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    @MainActor
    private static var imageCache: [String: NSImage] = [:]

    @MainActor
    private static func image(named name: String) -> NSImage? {
        if let cached = imageCache[name] { return cached }
        guard let url = Bundle.module.url(forResource: name, withExtension: "svg", subdirectory: "ProviderIcons"),
              let image = NSImage(contentsOf: url) else { return nil }
        imageCache[name] = image
        return image
    }
}

/// Surface silhouette used by the live island: a top-anchored bridge with a
/// shallow top curve and a deeper bottom curve.
struct NotchSurfaceShape: Shape {
    var topRadius: CGFloat
    var bottomRadius: CGFloat
    var horizontalInset: CGFloat = 0
    var bottomInset: CGFloat = 0

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(topRadius, bottomRadius) }
        set {
            topRadius = newValue.first
            bottomRadius = newValue.second
        }
    }

    func path(in rect: CGRect) -> Path {
        let width = max(0, rect.width - horizontalInset * 2)
        let height = max(0, rect.height - bottomInset)
        let rect = CGRect(
            x: rect.minX + horizontalInset,
            y: rect.minY,
            width: width,
            height: height
        )
        guard width > 0, height > 0 else { return Path() }
        let top = min(max(topRadius, 0), width / 2, height)
        let bottom = min(max(bottomRadius, 0), width / 2 - top, height - top)
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addQuadCurve(
            to: CGPoint(x: rect.minX + top, y: rect.minY + top),
            control: CGPoint(x: rect.minX + top, y: rect.minY)
        )
        path.addLine(to: CGPoint(x: rect.minX + top, y: rect.maxY - bottom))
        path.addQuadCurve(
            to: CGPoint(x: rect.minX + top + bottom, y: rect.maxY),
            control: CGPoint(x: rect.minX + top, y: rect.maxY)
        )
        path.addLine(to: CGPoint(x: rect.maxX - top - bottom, y: rect.maxY))
        path.addQuadCurve(
            to: CGPoint(x: rect.maxX - top, y: rect.maxY - bottom),
            control: CGPoint(x: rect.maxX - top, y: rect.maxY)
        )
        path.addLine(to: CGPoint(x: rect.maxX - top, y: rect.minY + top))
        path.addQuadCurve(
            to: CGPoint(x: rect.maxX, y: rect.minY),
            control: CGPoint(x: rect.maxX - top, y: rect.minY)
        )
        return path
    }
}

/// A top-edge bridge with concave shoulders and continuous-looking lower corners.
struct IslandShape: InsettableShape {
    var topRadius: CGFloat
    var bottomRadius: CGFloat
    var shoulder: CGFloat = 18
    var flare: CGFloat = Design.islandShoulderInset
    var insetAmount: CGFloat = 0
    var animatableData: AnimatablePair<AnimatablePair<AnimatablePair<AnimatablePair<CGFloat, CGFloat>, CGFloat>, CGFloat>, CGFloat> {
        get {
            AnimatablePair(
                AnimatablePair(
                    AnimatablePair(AnimatablePair(topRadius, bottomRadius), shoulder),
                    flare
                ),
                insetAmount
            )
        }
        set {
            topRadius = newValue.first.first.first.first
            bottomRadius = newValue.first.first.first.second
            shoulder = newValue.first.first.second
            flare = newValue.first.second
            insetAmount = newValue.second
        }
    }

    init(
        topRadius: CGFloat = 20,
        bottomRadius: CGFloat,
        shoulder: CGFloat = 18,
        flare: CGFloat = Design.islandShoulderInset
    ) {
        self.topRadius = topRadius
        self.bottomRadius = bottomRadius
        self.shoulder = shoulder
        self.flare = flare
    }

    func inset(by amount: CGFloat) -> some InsettableShape {
        var shape = self
        shape.insetAmount += amount
        return shape
    }

    func path(in rect: CGRect) -> Path {
        let rect = rect.insetBy(dx: insetAmount, dy: insetAmount)
        let flare = min(max(flare, 0), rect.width / 2)
        let shoulder = min(max(shoulder, 0), rect.height)
        let left = rect.minX + flare, right = rect.maxX - flare
        let r = min(bottomRadius, rect.height - shoulder, (right - left) / 2)
        let topCurveX = min(max(topRadius, 0), flare)
        let topCurveY = min(max(topRadius, 0), shoulder)
        let k: CGFloat = 0.55228475
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        p.addCurve(to: CGPoint(x: right, y: rect.minY + shoulder),
                   control1: CGPoint(x: rect.maxX - topCurveX * k, y: rect.minY),
                   control2: CGPoint(x: right, y: rect.minY + shoulder - topCurveY * (1 - k)))
        p.addLine(to: CGPoint(x: right, y: rect.maxY - r))
        Self.addSmoothBottomCorner(to: &p, cornerCenterX: right - r, cornerCenterY: rect.maxY - r,
                                   radius: r, side: .right)
        p.addLine(to: CGPoint(x: left + r, y: rect.maxY))
        Self.addSmoothBottomCorner(to: &p, cornerCenterX: left + r, cornerCenterY: rect.maxY - r,
                                   radius: r, side: .left)
        p.addLine(to: CGPoint(x: left, y: rect.minY + shoulder))
        p.addCurve(to: CGPoint(x: rect.minX, y: rect.minY),
                   control1: CGPoint(x: left, y: rect.minY + shoulder - topCurveY * (1 - k)),
                   control2: CGPoint(x: rect.minX + topCurveX * k, y: rect.minY))
        p.closeSubpath()
        return p
    }

    enum BottomCornerSide {
        case right
        case left
    }

    /// A squircle quarter-corner. Unlike a circular arc, its curvature fades to
    /// zero where it meets the straight side and bottom edge, so the island's
    /// lower silhouette does not visibly change curvature at the corner joins.
    private static func addSmoothBottomCorner(
        to path: inout Path,
        cornerCenterX: CGFloat,
        cornerCenterY: CGFloat,
        radius: CGFloat,
        side: BottomCornerSide
    ) {
        guard radius.isFinite, radius > 0 else { return }
        let exponent = 2.6
        let segments = 28
        for step in 1...segments {
            let t = CGFloat(step) / CGFloat(segments)
            let angle: CGFloat
            switch side {
            case .right: angle = (.pi / 2) * t
            case .left: angle = (.pi / 2) * (1 - t)
            }
            let xScale = pow(cos(angle), 2 / exponent)
            let yScale = pow(sin(angle), 2 / exponent)
            let x: CGFloat
            switch side {
            case .right: x = cornerCenterX + radius * xScale
            case .left: x = cornerCenterX - radius * xScale
            }
            let y = cornerCenterY + radius * yScale
            path.addLine(to: CGPoint(x: x, y: y))
        }
    }
}
