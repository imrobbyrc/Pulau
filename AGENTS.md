# AGENTS.md — Pulau Engineering Guide

Authoritative instructions for AI coding agents working in `/Users/robby/Development/macOS/Pulau`.

## 1. Project Snapshot

- **Stack**: Native macOS Swift 6.2 (`swift-tools-version: 6.2`), SwiftPM, SwiftUI + AppKit, targeting macOS 26+ (Apple Silicon).
- **Bundle**: `dist/Pulau.app`, installed to `/Applications/Pulau.app` via `./build-app.sh --install`.
- **Quality bar**: Zero compiler warnings under Swift 6 strict concurrency, full XCTest + Swift Testing pass before handoff, no leaked timers/observers/file descriptors.

## 2. Build, Test, and Install Commands

```sh
# Full test suite (XCTest + Swift Testing)
swift test

# Release build + codesign + replace /Applications/Pulau.app + relaunch
./build-app.sh --install

# Verify code signature and live process
codesign --verify --deep --strict /Applications/Pulau.app
pgrep -fl Pulau
```

**Environment notes**:
- `swift test` and `./build-app.sh --install` require unsandboxed execution on macOS because Clang/SwiftPM write to `/var/folders/.../ModuleCache`, tests bind localhost TCP (`PiBridgeTests`, `PiSessionCenterStoreTests`), access `NSPasteboard` (`BitwardenVaultTests`, `ClipboardHistoryTests`), query LaunchServices (`NotificationTests`), and `build-app.sh --install` signs with the Apple Development certificate in Keychain and installs into `/Applications/Pulau.app`.
- App icon source is `Assets/AppIcon.icns`, copied into `Contents/Resources/AppIcon.icns` by `build-app.sh`.
- **Never commit `.impeccable/`** (intentionally untracked).

## 3. Repository Architecture

```text
Assets/
  AppIcon.icns                      # Multi-resolution macOS squircle icon
Sources/Pulau/
  PulauApp.swift                    # @main app, SharedStores, MenuBarExtra, E2E flags
  Core/
    BannerPresenter.swift           # State machine, IslandIdlePage, Motion tokens, geometry
    Design.swift                    # Shared spacing/radii/type tokens, GlassSurface, IslandMicroPressButtonStyle
    GlobalShortcutController.swift  # Carbon hotkeys: ⌃⌥I, ⌃⌥S, ⌃⌥V, ⌃⌥K
    IslandBannerView.swift          # Surface chrome, dropzone routing, swipe monitor, minimal strip
    IslandExpandedCards.swift       # Request/Notification/Compress/Battery/Bluetooth/Usage/Idle pages
    IslandContentModel.swift        # IslandContentKind & IslandContentRegistry descriptors
    IslandContentPriority.swift     # Canonical priority ranks & IslandContentScheduler
    IslandDisplay.swift             # Multi-display notch detection & floating display metrics
    IslandPreferences.swift         # UserDefaults-backed app preferences
    IslandSwipeSupport.swift        # Trackpad scroll/swipe monitor & drag-swipe modifiers
    IslandVisibility.swift          # Fullscreen & visibility evaluation per display
    BatteryAlert.swift / BatteryGlyphView.swift / MenuBarStatus.swift / NotificationIconSource.swift
    NotificationPause.swift / LaunchAtLoginController.swift / ResetCountdown.swift
    PrivateGlassBackdrop.swift / SystemBackdrop.swift
  Plugins/
    Agents/                         # Codex & GLM (Z.ai) usage polling, Keychain auth, QuotaThresholdTracker
    Bitwarden/                      # bw CLI runner, Touch ID biometry, RFC 6238 TOTP, vault UI
    Clipboard/                      # 5-item in-memory text/image/hex history + source app icons
    Commands/                       # ~/.config/pulau/commands/*.md codec, {{param|default}} engine, watcher, UI
    Devices/                        # Mac IOKit + Bluetooth/iOS battery store, CoreAudio connect detection
    Image/                          # Native ImageIO drop-to-compress (JPEG/HEIC/PNG + strip EXIF)
    Notification/                   # NotificationWatcher (NSPanel host), SQLite/AX capture, BannerSuppressor
    PiBridge/                       # Localhost bridge server, PiSessionCenterStore, RexSessionOpener
    Shelf/                          # 12-item temporary drag-out file tray
    System/                         # BatteryMonitor (low/charging alerts), KeepAwake (IOKit + Rex/Pi agent-aware)
    Video/                          # AVFoundation hardware video compression engine & store
  Settings/
    SettingsView.swift              # NavigationSplitView sidebar (Core / Tools / System / Info)
    *SettingsPane.swift             # Island, Usage, Notifications, Vault, Clipboard, Commands, KeepAwake, Shelf, Video, Permissions, System, About
    SessionCenterView.swift / SessionCenterWindowController.swift / SettingsWindowController.swift
  Resources/PiBridge/pulau-bridge.ts
Tests/PulauTests/                   # XCTest + Swift Testing suites
```

## 4. Non-Negotiable Architectural & UX Invariants

Do **not** break or undo these without explicit user direction:

1. **Panel Centering & Sizing (`NotificationWatcher.swift`)**:
   - The island `NSPanel` MUST host `IslandBannerView` via `NSHostingView` with `sizingOptions = []` and lock `panel.minSize` / `panel.maxSize` inside `applyPanelFrame(width:height:screen:)`.
   - Never replace this with `NSHostingController` — `NSHostingController` auto-resizes the panel from SwiftUI's collapsed width and causes the island to drift off-center.
2. **Single Dropzone Delegate (`IslandBannerView.swift`)**:
   - File drops MUST be handled by one `IslandFileDropDelegate` attached to the outer `surface`, driving `presenter.isFileDropTargeted`.
   - Never attach nested `.onDrop` modifiers inside the dropzone children or toggle `ignoresMouseEvents` while dragging (causes rapid open/close flicker).
3. **Keyboard Focus on Interactive Idle Pages (`NotificationWatcher.swift`)**:
   - `PulauPanel.shouldActivateForKeyboard` MUST return `true` for any surface or idle page that accepts keyboard input (currently `agentRequest != nil`, `.vault`, `.clipboard`, `.commands`).
   - Any global shortcut opening a keyboard-first page should call `panel?.orderFrontRegardless()`, `panel?.makeKey()`, and `NSApp.activate(ignoringOtherApps: true)`.
4. **Canonical Content Priority (`IslandContentPriority.swift`)**:
   - `agentRequest (400)` > `quotaAlert (300)` > `compressProgress (250)` > `alertNotification (200)` > `batteryAlert / deviceConnected (150)` > `reminderNotification (100)` > `usage (0)`.
   - Never silently discard or replace pending Pi requests with lower-priority notifications.
5. **Pi Request Hide-Only Semantics**:
   - Click-outside or swipe-down MUST only hide the request from the notch (`isAgentRequestHidden = true`). It MUST NOT delete, withdraw, or defer the request; `PiSessionCenterStore` remains the single source of truth.
6. **Removed / Forbidden Features**:
   - Do NOT reintroduce agent working-state notch UI (`AgentProgressActivity` etc.).
   - Do NOT add geometry sliders or geometry overrides to Settings; island geometry is fixed in code (`Design.swift` & `BannerPresenter.swift`).
   - Do NOT copy GPL code directly; follow `THIRD_PARTY_NOTICES.md` attribution rules.
7. **Idle Page Ordering & Transitions**:
   - `IslandIdlePage` order: `.usage`, `.vault`, `.clipboard`, `.commands`, `.shelf`, `.battery`.
   - Keep wing navigation chevrons aligned in the top 32pt notch row, transient page dots, and directional horizontal slides (`Motion.page`).
8. **Swift 6 Concurrency & Resource Lifecycle**:
   - All stores/presenters are `@MainActor`.
   - Every timer, `NotificationCenter` observer, `NSWorkspace` observer, `CFRunLoopSource`, `DispatchSource` FD, and `CoreAudio` property listener MUST be torn down cleanly in `stop*()` and `isolated deinit` / `deinit`.
   - Suspend background polling timers on system sleep/screen lock and refresh on wake.
   - Keep Bluetooth connect detection on `CoreAudio` (`kAudioHardwarePropertyDevices`) — do NOT introduce `CoreBluetooth` / `IOBluetooth` prompts that trigger macOS Bluetooth TCC dialogs.
9. **Pi Bridge Extension Sync**:
   - Whenever `Sources/Pulau/Resources/PiBridge/pulau-bridge.ts` changes, remember the installed copy lives at `~/.pi/agent/extensions/pulau-bridge.ts`.

## 5. Design System & Motion

Read [DESIGN.md](DESIGN.md) and [PRODUCT.md](PRODUCT.md) before changing UI:

- Brand personality: *native, calm, clear*.
- Liquid Glass and dark elevation belong **only** to the island surface; Settings and Session Center use native macOS grouped `Form`, `NavigationSplitView`, and semantic system colors.
- Use shared `Motion` tokens in `BannerPresenter.swift` (`spring`, `close`, `content`, `value`, `page`, `micro`) and `IslandMicroPressButtonStyle` — critically damped, zero elastic bounce, always respecting `accessibilityDisplayShouldReduceMotion`.

## 6. Debug & E2E Launch Flags

- `--open-settings`: Opens the Settings window after launch.
- `--e2e-expand` / `--e2e-hover`: Expands the island after launch.
- `--e2e-vault`: Enables and expands directly onto the Bitwarden vault page.
- `--snapshot-vault` / `--snapshot-banner`: Offscreen PNG snapshots to `/tmp/pulau_*.png`.
- `--test-banner`: Displays a visual-only test notification banner.
- `--e2e-shots <dir>`: Captures visible app windows periodically.
- `--plain`: Replaces island content with a red debug rectangle.
