---
name: Pulau
description: A quiet macOS notification and agent-request island.
colors:
  island-carbon: "#000000"
  island-white: "#FFFFFF"
  secondary-label: "#FFFFFF9E"
  hairline: "#FFFFFF29"
  bright-edge: "#FFFFFF40"
  question-wash: "#FFFFFF0F"
  tool-wash: "#FFFFFF14"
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
  island-expanded-top: "34px"
  island-expanded-bottom: "44px"
  island-compact-top: "6.5px"
  island-compact-bottom: "10.5px"
  floating-panel: "22px"
  card: "12px"
  question: "9px"
  code: "8px"
spacing:
  small: "8px"
  medium: "12px"
  large: "16px"
  xlarge: "20px"
  request: "16px"
  stack: "10px"
  question: "9px"
  code: "8px"
components:
  expanded-island:
    backgroundColor: "{colors.island-carbon}"
    textColor: "{colors.island-white}"
    typography: "{typography.ui-body}"
    rounded: "{rounded.island-expanded}"
    width: "one measured-content policy for Usage/Notification/Agent (native-notch minimum, visible-screen cap)"
    height: "content + 40pt physical notch clearance (no minimum)"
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
    width: "185pt"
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

Pulau is a personal macOS product surface for notifications and agent requests. The island is the single focal moment; surrounding settings remain familiar, calm, and direct.

Liquid Glass belongs only to the island. Settings and Session Center use native macOS materials and controls. This system rejects Dashboard generik dan layout marketing in favor of a clear preview, legible values, and controls that stay out of the way.

Design read: product utility for one Pulau user. ENERGY 1 / RHYTHM 1 / MOTION 1.

**Key Characteristics:**
- The island is the one focal preview; controls stay secondary.
- Liquid Glass belongs only to the island, with native settings surfaces around it.
- System typography and native controls keep the tool calm and direct.

**The Quiet Island Rule.** Keep the request island the single focal surface; controls stay secondary.

## 2. Colors

The island palette is monochrome at rest. Liquid Glass supplies depth on the island; system semantic colors supply the surrounding macOS surfaces.

### Primary
- **Liquid Glass Carbon** (`colors.island-carbon`): the black island fill anchors the system and keeps the white request content legible.

### Neutral
- **Island White** (`colors.island-white`): request text, controls, and high-priority information inside the island.
- **Secondary Label** (`colors.secondary-label`): lower-priority island labels, using the source opacity token.
- **Question Wash** and **Tool Wash** (`colors.question-wash`, `colors.tool-wash`): quiet translucent surfaces that distinguish answer choices from code or tool input.
- **Hairline** and **Bright Edge** (`colors.hairline`, `colors.bright-edge`): subtle separation and emphasis within the island, not decoration around every panel.
- Settings and Session Center use SwiftUI semantic `.primary`, `.secondary`, and system status colors; do not replace these with a separate hard-coded palette.

**The Island-Only Liquid Glass Rule.** Keep Liquid Glass on the island; use native system surfaces everywhere else.

## 3. Typography

**Interface Font:** macOS system font (`-apple-system`, with system fallbacks)
**Code and Numeric Font:** `JetBrainsMono-Regular`

**Character:** The system face keeps labels familiar and easy to scan. Monospaced text is reserved for code and values that benefit from fixed-width alignment.

### Hierarchy
- **Title** (`typography.ui-title`): one clear heading inside a request.
- **Body** (`typography.ui-body`): question text and supporting explanation.
- **Label** (`typography.ui-label`): compact metadata and control labels.
- **Code** (`typography.code`): tool input and numeric/code detail only.

**The System Voice Rule.** Use the system face for interface text; reserve JetBrains Mono for code and aligned values.

## 4. Elevation

Depth is state-driven, not spread across the interface. The expanded island alone receives two black shadow layers (`.shadow(color: .black.opacity(0.25), radius: 12, y: 12)` and `.shadow(color: .black.opacity(0.25), radius: 5, y: 4)`). Settings and Session Center rely on native materials and flat form structure.

**The Island-Only Elevation Rule.** Shadows appear only while the island is expanded; surrounding panels stay native and flat.

## 5. Components

### Expanded Island
The island is the primary live surface. Its expanded canvas follows the live DynamicNotch reference: physical-notch width +16pt is the base bridge, and expanded width is that base +180pt (physical notch +196pt total). Expanded height follows content like DynamicNotch; usage uses a `base +60pt` fallback before measurement, then animates to the measured padded content height. Expanded corners are 23pt top / 37pt bottom; usage uses 55pt horizontal padding and starts 25pt from the canvas top. Compact bridges and hover behavior retain the dimensions below. The `.glassy` look uses the system glass effect with a black fade; `.solid` and `.systemExperimental` remain explicit alternatives. Expanded motion uses the reference elastic spring (`0.46 / 0.76 / 0.30`) and a blur-scale content transition; Reduce Motion swaps these for short eases and opacity-only transitions.

### Compact Island
The compact state uses `components.compact-island`. It stays narrow and low, with no additional card chrome.

### Request Content
Reserve the physical notch area for request/notification content. The expanded canvas is physical-notch width +196pt (`base notch +16pt +180pt`). Expanded height follows measured content like DynamicNotch; usage falls back to `base +60pt` before measurement. Usage uses 55pt horizontal padding and starts 25pt from the canvas top; compact hover uses physical-notch width +141pt × 32pt with 14pt leading / 16pt trailing content insets; hidden is physical-notch width +16pt × 32pt. Compact corners are 6.5pt top / 10.5pt bottom; expanded corners are 23pt top / 37pt bottom. Agent requests still grow vertically from measured content, while notifications retain the fixed 110pt banner height under the same expanded canvas and 3× notch surface cap. Question/tool cards retain inner padding (`8pt`/`9pt`). Keep question copy readable and keep actions close to the question they answer. Geometry is fixed in code; Settings persists look and hover preference only, with no geometry preview overrides.

### Settings and Session Center
Use native `NavigationSplitView`, `Form`, sliders, segmented pickers, bordered buttons, and semantic status colors. These controls remain direct and system-shaped; Liquid Glass does not spread to settings.

**The Native Control Rule.** Use familiar macOS controls with visible labels and clear state; do not redraw standard controls for novelty.

## 6. Do's and Don'ts

### Do:
- **Do** keep Liquid Glass and the expanded-island shadow on the island.
- **Do** use native, direct controls and semantic macOS colors in Settings.
- **Do** keep labels brief, values visible, and code/numeric text in JetBrains Mono.

### Don't:
- **Don't** use Dashboard generik dan layout marketing.
- **Don't** spread blur, black fill, or custom elevation into Settings and Session Center.
- **Don't** add decorative motion or new accent colors.
