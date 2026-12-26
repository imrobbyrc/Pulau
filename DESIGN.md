---
name: Pulau
description: A quiet macOS notch island for notifications, AI agent requests, usage quotas, and developer utilities.
colors:
  island-carbon: "#000000"
  island-white: "#FFFFFF"
  secondary-label: "#FFFFFF9E"
  hairline: "#FFFFFF29"
  bright-edge: "#FFFFFF40"
  question-wash: "#FFFFFF0F"
  tool-wash: "#FFFFFF14"
  connected-emerald: "#34D399"
  param-cyan: "#73E0F5"
typography:
  ui-title:
    fontFamily: "-apple-system, BlinkMacSystemFont, system-ui, sans-serif"
    fontSize: "15px"
    fontWeight: 600
  ui-body:
    fontFamily: "-apple-system, BlinkMacSystemFont, system-ui, sans-serif"
    fontSize: "12px"
    fontWeight: 400
  ui-label:
    fontFamily: "-apple-system, BlinkMacSystemFont, system-ui, sans-serif"
    fontSize: "11px"
    fontWeight: 500
  code:
    fontFamily: "JetBrainsMono-Regular"
    fontSize: "10px"
    fontWeight: 400
rounded:
  island-expanded-top: "23px"
  island-expanded-bottom: "37px"
  island-compact-top: "6.5px"
  island-compact-bottom: "10.5px"
  floating-panel: "28px"
  card: "12px"
  question: "9px"
  code: "8px"
spacing:
  small: "8px"
  medium: "12px"
  large: "16px"
  xlarge: "20px"
  expanded-horizontal: "55px"
  notch-clearance: "40px"
  shoulder-inset: "20px"
  request: "16px"
  stack: "10px"
  question: "9px"
  code: "8px"
motion:
  open-spring: "spring(response: 0.42, dampingFraction: 1.0, blendDuration: 0)"
  close-spring: "spring(response: 0.45, dampingFraction: 1.0, blendDuration: 0)"
  page-slide: "spring(response: 0.36, dampingFraction: 0.94, blendDuration: 0.08)"
  content-swap: "smooth(duration: 0.28)"
  value-update: "smooth(duration: 0.25)"
  micro: "snappy(duration: 0.18, extraBounce: 0)"
  reduce-motion: "easeInOut(0.10-0.18s) with opacity-only transitions"
components:
  expanded-island:
    backgroundColor: "{colors.island-carbon}"
    textColor: "{colors.island-white}"
    typography: "{typography.ui-body}"
    rounded: "23pt top / 37pt bottom (28pt pill on floating displays)"
    width: "physical notch + 196pt default (base + 16pt + 180pt); measured-content capped at 3x notch width"
    height: "measured content (usage fallback: 32pt + 60pt; notifications: 110pt; battery/bluetooth toast: 70pt body + clearance)"
  compact-island:
    backgroundColor: "{colors.island-carbon}"
    textColor: "{colors.island-white}"
    rounded: "{rounded.island-compact}"
    width: "notch width + 16pt"
    height: "32pt"
  minimal-island:
    backgroundColor: "{colors.island-carbon}"
    textColor: "{colors.island-white}"
    rounded: "{rounded.island-compact}"
    width: "notch width + 141pt (base + 125pt content extension)"
    height: "32pt"
    leadingInset: "14pt"
    trailingInset: "16pt"
  hidden-island:
    backgroundColor: "{colors.island-carbon}"
    textColor: "{colors.island-white}"
    rounded: "{rounded.island-compact}"
    width: "185pt fallback"
    height: "32pt"
  request-content:
    typography: "{typography.ui-body}"
    padding: "16pt 24pt (Session Center only)"
    width: "400pt"
  question-surface:
    backgroundColor: "{colors.question-wash}"
    textColor: "{colors.island-white}"
    rounded: "{rounded.question}"
    padding: "9px (Session Center only)"
  tool-input-surface:
    backgroundColor: "{colors.tool-wash}"
    textColor: "{colors.island-white}"
    typography: "{typography.code}"
    rounded: "{rounded.code}"
    padding: "8px (Session Center only)"
  native-control:
    typography: "{typography.ui-body}"
---

# Design System: Pulau

## 1. Overview

**Creative North Star: "The Quiet Island"**

Pulau is a personal macOS product surface anchored to the display notch. It brings together notifications, Pi agent requests, usage quotas, and keyboard-first developer utilities (Bitwarden Vault, Clipboard History, Command Snippets, File Shelf, Drop-to-Compress, and Device Battery / Bluetooth toasts) without stealing focus or cluttering the desktop.

Liquid Glass belongs only to the island. Settings and Session Center use native macOS materials and controls. This system rejects generic dashboards and marketing layouts in favor of a clear preview, legible values, and controls that stay out of the way.

**Key Characteristics:**
- The island is the single focal surface; controls stay secondary.
- Liquid Glass belongs only to the island, with native macOS settings surfaces around it.
- System typography and critically damped motion keep the tool calm, responsive, and direct.

**The Quiet Island Rule.** Keep the island the single focal surface; controls stay secondary.

## 2. Colors

The island palette is monochrome at rest. Liquid Glass supplies depth on the island, while restrained semantic accents signal state only when meaningful:

### Primary & Neutral (Island)
- **Liquid Glass Carbon** (`colors.island-carbon`): the black island fill anchors the system and keeps white content legible across wallpapers.
- **Island White** (`colors.island-white`): primary labels, controls, and high-priority values inside the island.
- **Secondary Label** (`colors.secondary-label`): lower-priority metadata and captions (`0.62` opacity).
- **Question Wash** and **Tool Wash** (`colors.question-wash`, `colors.tool-wash`): quiet translucent surfaces separating interactive rows, answer choices, and code/command previews.
- **Hairline** (`0.16`) and **Bright Edge** (`0.25`): subtle structural separation and focused-row borders.

### Semantic Accents (Earned Only)
- **Emerald (`connected-emerald`)**: copy confirmation checkmarks, active Bluetooth connected dot, and healthy battery rings.
- **Cyan (`param-cyan`)**: inline `{{param}}` / `{{param|default}}` tokens inside Command Snippets so dynamic arguments scan instantly.
- **Amber / Red**: low-battery warnings, pinned stars, and destructive/error states.
- **Settings & Session Center**: SwiftUI semantic `.primary`, `.secondary`, and System-Settings-style colored icon tiles (distinct per sidebar neighbor).

**The Island-Only Liquid Glass Rule.** Keep Liquid Glass on the island; use native system surfaces everywhere else.

## 3. Typography

**Interface Font:** macOS system font (`-apple-system`, with system fallbacks)
**Code and Numeric Font:** `JetBrainsMono-Regular` via `Font.mono(_:weight:)`

**Character:** The system face keeps labels familiar and easy to scan. JetBrains Mono is reserved for code, CLI commands, TOTP codes, numeric counters, keyboard hints, and section micro-headers (`8pt` uppercase tracking). All numeric surfaces apply `.monospacedDigit()`.

**The System Voice Rule.** Use the system face for interface text; reserve JetBrains Mono for code, commands, and aligned values.

## 4. Motion & Tactile Feedback

All motion lives in `Motion` (`BannerPresenter.swift`) and uses **critically damped** curves with zero elastic bounce:

- **Macro open/close**: `Motion.spring` (`response: 0.42, dampingFraction: 1.0`) and `Motion.close` (`response: 0.45, dampingFraction: 1.0`).
- **Idle page slide**: `Motion.page` (`response: 0.36, dampingFraction: 0.94, blendDuration: 0.08`) with directional horizontal offset (`pageSlideDirection`).
- **Content & value swaps**: `Motion.content` (`.smooth(duration: 0.28)`) and `Motion.value` (`.smooth(duration: 0.25)`) with `.contentTransition(.numericText())`.
- **Micro-interactions**: `Motion.micro` (`.snappy(duration: 0.18, extraBounce: 0)`) and `IslandMicroPressButtonStyle` (`pressedScale: 0.93`, opacity `0.82`) for wing chevrons, chips, copy checkmarks, and icon actions.
- **Haptics**: `IslandHaptics.trigger(.alignment)` on page flips, copies, drops, and selections.
- **Reduce Motion**: Every curve degrades to short eases (`0.10–0.18s`) and opacity-only transitions.

## 5. Elevation

Depth is state-driven, not spread across the interface. The expanded island alone receives two black shadow layers (`.shadow(color: .black.opacity(0.25), radius: 12, y: 12)` and `.shadow(color: .black.opacity(0.25), radius: 5, y: 4)`). Settings and Session Center stay native and flat.

**The Island-Only Elevation Rule.** Shadows appear only while the island is expanded; surrounding windows stay native and flat.

## 6. Components

### Expanded Island & Geometry
- **Notched Macs**: Attached directly to the top edge via `NotchSurfaceShape(topRadius: 23, bottomRadius: 37)`. Base bridge width is `physicalNotch + 16pt`; expanded width is `base + 180pt` (`physicalNotch + 196pt`), capped at `3× physicalNotch`. Idle pages use `55pt` horizontal padding and `36pt` top clearance (below the 32pt wing bar); transient content reserves `40pt` top clearance (`Design.notchContentTopClearance`) + `Design.expandedContentPadding`.
- **Floating / External Displays**: `28pt` continuous pill corners (`16pt` collapsed pill) with top floating inset.
- **Three Looks**: `.glassy` (default Liquid Glass + dark fade), `.solid` (pure black), and `.systemExperimental` (private macOS 27 Liquid Glass variant 11 with public HUD fallback).
- **Panel Frame Lock**: `NotificationWatcher` hosts `IslandBannerView` in `NSHostingView` with `sizingOptions = []` and locks `panel.minSize`/`panel.maxSize` centered on the active screen so the island never drifts off-center.

### Idle Pages & Top-Wing Chrome
Six toggleable pages share the expanded idle surface: `Usage`, `Vault`, `Clipboard`, `Commands`, `Shelf`, and `Battery`.
- **Wing Chevrons**: Previous/next page arrows sit inside the top `32pt` wings flanking the physical notch, keeping the content body uncluttered.
- **Transient Page Dots**: Subtle indicator pills appear only while switching pages and fade out at rest.
- **Keyboard-First Pages**: `Vault`, `Clipboard`, and `Commands` activate keyboard focus automatically (`↑`/`↓`, `↵`, `⇧↵`, `Esc`) with deterministic scroll heights so the island stays compact.

### Transient Cards & Toasts
- **Priority Scheduler**: `agentRequest (400)` > `quotaAlert (300)` > `compressProgress (250)` > `alertNotification (200)` > `batteryAlert / deviceConnected (150)` > `reminderNotification (100)` > `usage (0)`.
- **Notifications**: Fixed `110pt` expanded height (`340pt` body width) so consecutive banners stay calm.
- **Bluetooth Connect Toast**: Compact `70pt` content card showing the smart device SF Symbol (`airpodspro`/`airpodsmax`/`airpods`/etc.), emerald connected dot, device name, and either multi-cell `L`/`R`/`Case` pills or a `34×34pt` circular battery ring for `4.5s`.
- **Integrated File Dropzone**: Dragging files over the island morphs the native `NotchSurfaceShape` itself (driven by a single `IslandFileDropDelegate`) into a split **File Shelf** / **Compress** drop target — never a detached overlay window.

### Settings & Session Center
Native `NavigationSplitView` (`700×590` minimum) + grouped `Form` panes arranged into four sidebar sections:
- **Core**: Island, Usage, Notifications
- **Tools**: Vault, Clipboard, Commands, Keep Awake, Shelf, Compress
- **System**: Permissions, System
- **Info**: About

### App Icon
`Assets/AppIcon.icns` uses a native macOS squircle silhouette in deep obsidian-midnight slate with a Liquid Glass rim highlight, cyan-mint aurora accent, top-anchored Pulau notch silhouette, and frosted bottom page pill.

## 7. Do's and Don'ts

### Do:
- **Do** keep Liquid Glass, critically damped motion, and elevation on the island surface.
- **Do** use native macOS controls, semantic colors, and grouped `Form` layout in Settings and Session Center.
- **Do** keep labels concise, keyboard shortcuts visible, and code/commands/values in JetBrains Mono.
- **Do** preserve fixed island geometry in code and single-delegate drop routing.

### Don't:
- **Don't** build generic dashboards or marketing chrome.
- **Don't** spread dark blur, black fills, or custom elevation into Settings and Session Center.
- **Don't** add elastic bounce, decorative motion, or geometry sliders in Settings.
- **Don't** reintroduce agent working-state notch UI.
