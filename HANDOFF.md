# Handoff — Pulau

## Context
Pulau is a native macOS notch/island app built with SwiftPM + SwiftUI/AppKit. It mirrors notifications, shows Codex/GLM usage, and surfaces Pi agent requests/approvals.

Current branch: `main`  
Latest commit: `991f036 fix(island): remove agent working-state activity`  
Remote: `origin/main` is up to date.  
Untracked: `.impeccable/` only; do not commit unless intentional.

The recent phase matched the island closer to DynamicNotch and added the high-priority interaction/queue foundation.

## Latest implemented behavior

### Island geometry
- Expanded canvas:
  - Base bridge width = physical notch width + `16pt`.
  - Expanded width = base + `180pt`, so total = physical notch + `196pt`.
  - Expanded corners: `23pt` top, `37pt` bottom.
- Expanded usage height follows measured content.
  - Fallback before measurement = base height + `60pt`.
  - Usage uses `55pt` horizontal padding and starts `25pt` from the top.
  - Bottom padding is `16pt`.
- Compact/hidden bridge:
  - width = physical notch width + `16pt`
  - height = `32pt`
  - top radius `6.5pt`, bottom radius `10.5pt`
- Minimal hover:
  - width = physical notch width + `16pt + 125pt`
  - height = `32pt`
  - compact insets: `14pt` leading, `16pt` trailing
- Pulau intentionally remains attached to the notch on notched Macs. It is not a floating pill.
- Geometry controls were removed from Settings. Geometry is fixed in code.

### Motion and transitions
- Expanded motion uses the DynamicNotch-like reference spring:
  - response `0.46`
  - damping `0.76`
  - blend duration `0.3`
- Collapse uses a softer close spring.
- Content swaps use blur + scale.
- Reduce Motion switches to short eases/opacity-only transitions.
- Pressing supported content applies a subtle press scale.

### Priority queue
New canonical priority lives in:

- `Sources/Pulau/Core/IslandContentPriority.swift`

Order:

1. Pi agent request/approval — `.agentRequest`
2. Quota alert — `.quotaAlert`
3. Alert notification — `.alertNotification`
4. Reminder notification — `.reminderNotification`
5. Usage/hover — `.usage`

`IslandContentScheduler` contains pure rules for interruption and notification delay.

### Pi request lifecycle
- Pi requests are surfaced through `PiSessionCenterStore`.
- `pendingRequests` is published oldest-first.
- The notch shows one active request; if multiple exist, minimal hover can render a split strip with the first request plus a `+N` badge.
- Click outside or swipe down **only hides** the request from the notch.
  - It does **not** delete it.
  - It does **not** defer it.
  - `PiAgentRequest.state` stays `.pending`.
  - `isDeferred` stays `false`.
  - Session Center remains the source of truth.
- Hidden request state is `BannerPresenter.isAgentRequestHidden`.
- Minimal strip can reveal a hidden pending request.
- Session Center can still answer or defer it.

Important: the user explicitly asked that the pending/working request state must not be deleted or deferred by hide gestures.

### Custom answer keyboard fix
The notch panel previously could not become key because it used a non-activating `NSPanel`. That made the custom answer `TextField` unable to take first responder.

Now:

- `NotificationWatcher.makePanel` returns a `PulauPanel`.
- `PulauPanel` overrides `canBecomeKey` to `true`.
- When a Pi agent request is active and the panel becomes key, Pulau calls:
  - `NSApp.activate(ignoringOtherApps: true)`
- The panel also accepts mouse moved events.

### Settings
Settings now uses a DynamicNotch-style card/sidebar layout.

Files:

- `Sources/Pulau/Settings/SettingsView.swift`
- `Sources/Pulau/Settings/SettingsComponents.swift`
- `Sources/Pulau/Settings/IslandSettingsPane.swift`
- `Sources/Pulau/Settings/NotificationSettingsPane.swift`
- `Sources/Pulau/Settings/PermissionsSettingsPane.swift`
- `Sources/Pulau/Settings/AboutSettingsPane.swift`
- `Sources/Pulau/Settings/SettingsWindowController.swift`

Settings tabs:

1. Island
2. Notifications
3. Permissions
4. About

Window target size is roughly `760 × 590`.

Permissions tab covers:

- Accessibility status + grant/open Settings buttons
- Full Disk Access practical check by reading the Notification Center SQLite DB
- Pi Bridge status
- Pi extension opt-in command with copy button

### Removed
The agent working-state UI was removed intentionally.

Removed pieces include:

- `AgentProgressActivity`
- `AgentProgressContentView`
- `BannerPresenter.agentProgresses`
- `PiSessionCenterStore.agentProgressActivities`
- `.agentProgress` priority case
- agent progress height calculation
- progress subscription in `NotificationWatcher`

Do not reintroduce it unless the user changes direction.

## Important file map

### Island core
- `Sources/Pulau/Core/BannerPresenter.swift`
  - island state machine
  - width/height calculation
  - hidden Pi request state
  - motion tokens in `Motion`
- `Sources/Pulau/Core/IslandBannerView.swift`
  - notch surface rendering
  - compact/minimal/full layouts
  - usage content
  - Pi request content host
  - quota liquid alert
  - press/swipe modifiers
  - `NotchSurfaceShape`
- `Sources/Pulau/Core/Design.swift`
  - shared geometry/design tokens
- `Sources/Pulau/Core/IslandContentPriority.swift`
  - content priority and scheduling rules

### Notifications
- `Sources/Pulau/Plugins/Notification/NotificationWatcher.swift`
  - panel creation
  - pointer/hover handling
  - click-outside monitoring
  - notification queue orchestration
  - native banner suppression activation
  - Pi request presentation wiring
- `Sources/Pulau/Plugins/Notification/BannerSuppressor.swift`
  - native banner hiding/restoring
- `Sources/Pulau/Plugins/Notification/NotificationCapture.swift`
  - SQLite capture
- `Sources/Pulau/Plugins/Notification/AccessibilityNotificationParser.swift`
  - Accessibility capture parsing

### Vault page (Bitwarden)
The expanded surface has two pages: usage and Bitwarden vault, switched by
horizontal swipe (trackpad via `IslandSwipeMonitor.onSwipeHorizontalDirectional`,
mouse drag via `IslandPageSwipeModifier`). Page state lives in
`BannerPresenter.isVaultPageVisible`; it resets whenever other content takes
the surface or the island collapses.

- `Sources/Pulau/Plugins/Bitwarden/BitwardenVaultStore.swift`
  - CLI session state machine (checking/cliMissing/loggedOut/locked/ready)
  - session key in the Keychain (`BitwardenSessionKeychain`), auto-lock timer
  - Touch ID unlock (`BitwardenBiometry` LAContext check + device-only Keychain master password)
  - copy with clipboard auto-clear (`PasteboardClearer`), search filtering
- `Sources/Pulau/Plugins/Bitwarden/BitwardenCLI.swift`
  - `bw status/unlock/list items/sync` runner; password via `BW_PASSWORD`
    env var, session via `BW_SESSION`; 25 s timeout
- `Sources/Pulau/Plugins/Bitwarden/TOTPGenerator.swift`
  - RFC 6238 codes from the stored seed (`otpauth://` or raw Base32)
- `Sources/Pulau/Plugins/Bitwarden/BitwardenVaultView.swift`
  - island vault page: search, rows, TOTP chips, unlock field, setup states
- The vault page reports its height through `IslandExpandedContentHeightKey`
  like the usage card; the panel activates the app for text input while
  `presenter.isVaultPageVisible` is true.

If `bw` is missing or signed out, the page renders setup instructions with
copyable commands instead of the list.

### Pi bridge
- `Sources/Pulau/Resources/PiBridge/pulau-bridge.ts`
  - Pi extension tool implementation
  - `ask_user_question`
  - `pulau_request_approval`
  - `pulau_get_credential` — agent requests a vault secret; the user picks
    the exact item and field at the notch/Session Center and approves; the
    value is returned to the tool call and never stored by Pulau. Requires
    the vault to be unlocked (inline unlock field on the request card).
- `Sources/Pulau/Plugins/PiBridge/PiBridgeServer.swift`
  - local bridge server
- `Sources/Pulau/Plugins/PiBridge/PiSessionCenterStore.swift`
  - session/request state
  - pending request projection
  - answers/approvals
  - credential resolution (`submitCredential`/`denyCredential`) through the
    Bitwarden vault store (`credentialValueResolver`, injectable for tests)
- `Sources/Pulau/Plugins/PiBridge/PiRequestContentView.swift`
  - shared notch/Session Center request UI
  - `CredentialRequestControls` for credential requests
- `Sources/Pulau/Settings/SessionCenterView.swift`
  - full Session Center UI

If `pulau-bridge.ts` changes, the installed copy must stay in sync at:

```sh
~/.pi/agent/extensions/pulau-bridge.ts
```

The repo copy and the installed copy were identical as of the credential
tool; re-copy after edits and have Pi reload the extension (new session).

## Build and test

```sh
swift test
./build-app.sh
open dist/Pulau.app
```

Latest status:

- XCTest: 86 passed
- Swift Testing: 93 passed
- production build: succeeds
- app is signed with Apple Development identity

## Useful debug hooks

- `--open-settings`
  - opens the Settings window shortly after launch
- `--e2e-expand`
  - expands usage island after launch
- `--e2e-hover`
  - triggers hover expansion after launch
- `--e2e-vault`
  - expands onto the Bitwarden vault page after launch
- `--snapshot-vault`
  - renders the vault page offscreen to `/tmp/pulau_vault_*.png` without
    Screen Recording permission; disables pointer/click-outside monitoring so
    the live mouse cannot collapse the surface mid-capture. Combine with a
    fake `bw` on `PATH` (status/list JSON) to preview the ready state.
- `--e2e-shots <dir>`
  - captures visible windows periodically
- `--test-banner`
  - shows a test notification
- `--snapshot-banner`
  - renders banner to `/tmp/pulau_banner.png`
- `--plain`
  - debug red rectangle instead of island view

## Design/product constraints

- Product personality: native, calm, clear.
- Settings should use native-feeling controls and semantic macOS colors.
- Liquid Glass belongs only to the island.
- Settings uses cards/sidebar, but should stay familiar and not become marketing UI.
- Avoid decorative motion.
- Geometry is fixed in code; Settings persists only look/hover preference.
- No agent working-state notch UI.

See:

- `PRODUCT.md`
- `DESIGN.md`
- `README.md`

## Current possible next tasks

### 1. Polish request gesture behavior
Current swipe detection is simple simultaneous drag. It may need tuning around nested `ScrollView`, text selection, and button taps.

Potential improvement:
- distinguish vertical swipe from scroll more precisely
- add rubber-band feedback
- add visual hint for swipe-to-hide
- only activate gesture on non-input areas

### 2. Better minimal split behavior
Multiple Pi requests can show a split strip, but interaction is basic.

Potential next:
- left chip selects first request
- right `+N` opens Session Center
- cycle between requests on click
- explicit deferred filter in Session Center

### 3. Permissions hardening
Permissions tab exists, but Full Disk Access detection is heuristic based on file readability.

Potential next:
- clearer SQLite vs Accessibility mode guidance
- direct refresh after user returns from System Settings
- permission state debouncing
- bridge restart action

### 4. Multi-display support
DynamicNotch supports selecting the notch display. Pulau currently uses main screen assumptions in places.

Potential next:
- detect all built-in notch displays
- persist selected display UUID
- reposition island when display changes
- avoid external monitor centering bugs

### 5. Pi request robustness
Potential areas to audit:
- stale/snapshot reconciliation
- request timeout behavior
- withdrawn requests
- disconnected delivery state
- multiple simultaneous Pi sessions
- retry/copy answer for `deliveryUnknown`

### 6. Settings persistence cleanup
Old geometry defaults are cleaned on init, but there may be leftover preferences from earlier builds. Could add a small migration audit.

## Known intentional decisions
Do not undo these without asking the user:

1. Island geometry controls were removed.
2. Expanded usage follows content height.
3. Minimal hover uses DynamicNotch-like width.
4. Agent working-state notch UI was removed.
5. Click outside/swipe down only hides Pi requests; it must not mutate their pending state.
6. DynamicNotch source is GPL-3.0. Pulau uses independently written behavior inspired by reverse-engineered visual/measurement cues, not copied GPL code.

## Suggested handoff prompt

Use this if continuing in a fresh session:

```text
Continue work on Pulau at /Users/robby/Development/macOS/Pulau.

Read HANDOFF.md first. Main is current and pushed. Latest commit is 991f036.

The app is a SwiftUI/AppKit macOS notch island. Recent work added a DynamicNotch-inspired geometry/motion system, DynamicNotch-style settings chrome, priority queue, gestures, minimal split Pi request strip, and Permissions tab.

Important:
- Do not reintroduce the agent working-state notch UI.
- Do not copy GPL DynamicNotch code.
- Click outside/swipe down must only hide a Pi request; do not defer/delete/withdraw it.
- PiSessionCenterStore remains the source of truth for Pi request state.
- Geometry is fixed in code; do not restore geometry sliders.

Before handing back:
1. Run `swift test`.
2. Run `./build-app.sh`.
3. Relaunch `dist/Pulau.app` if UI changed.
4. Commit and push with a focused conventional commit message.
```
