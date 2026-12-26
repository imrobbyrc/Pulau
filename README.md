# Pulau

Native macOS menu-bar app that turns your Mac's notch (or a clean top island on external displays) into a calm surface for notifications, AI agent requests, usage quotas, and everyday developer tools.

## Build, test, and install

```sh
# Run the full XCTest + Swift Testing suite
swift test

# Build dist/Pulau.app (signed with your local Apple Development identity)
./build-app.sh

# Build, replace /Applications/Pulau.app, and launch it
./build-app.sh --install
```

`build-app.sh` bundles the custom macOS squircle icon from `Assets/AppIcon.icns` (`CFBundleIconFile = AppIcon`) and signs with the first available Apple Development identity (no provisioning profile needed because Pulau is not sandboxed).

## Island navigation and shortcuts

Hovering or toggling the expanded island cycles horizontally across enabled pages using two-finger trackpad swipe, mouse drag, or the top wing chevrons aligned beside the physical notch:

`Usage` ↔ `Vault` ↔ `Clipboard` ↔ `Commands` ↔ `Shelf` ↔ `Battery`

Choose **Minimal** under **Expand on hover** in Settings → Island to show compact Codex and GLM usage on hover (click to expand); **Full** opens directly. Transient alerts (notifications, Pi requests, quota alerts, Bluetooth connect toasts, and active compression jobs) always use the appropriate expanded or compact presentation.

Global shortcuts (toggleable in Settings → System):

| Shortcut | Action |
| --- | --- |
| `⌃⌥I` | Toggle island |
| `⌃⌥S` | Open Pi Session Center |
| `⌃⌥V` | Open Clipboard History |
| `⌃⌥K` | Open Command Snippets |

## Notifications and native banner suppression

Enable notification mirroring from Settings → Notifications (or pause/resume from the menu bar). Settings, capture source, and Island Look persist across relaunches.

- **Capture sources**: **SQLite** (default; reads stored notifications and requires Full Disk Access) or **Accessibility** (reads currently visible native banners and requires Accessibility permission; brief banners can be missed). Use **Test banner (visual only)** to verify rendering without permissions.
- **Calm folding & history**: Notifications older than two minutes are skipped after sleep or backlog. Repeated notifications from the same app while its banner is showing fold into one banner with a count. Right-click a banner to copy or mute its app, or right-click the idle island for a short in-memory history (last 10) with replay. Pulau never dismisses Notification Center entries.
- **Native banner suppression**: While listening, Pulau hides the native macOS banner of each mirrored app (requires Accessibility permission, live status in Settings → Notifications → Native Banners). Suppression is fail-open — muted apps keep their native banners, ambiguous shared host windows stay visible, and parked banners are restored when capture stops, permission is revoked, or Pulau quits.
- **Island Look**: **Glassy** (default Liquid Glass), **Solid**, and **System (Experimental)** (uses private Liquid Glass variant 11 APIs on macOS 27.x with public HUD fallback).

## Agent usage (Codex & GLM)

Configure credentials in **Settings → Usage**:

- **GLM**: Set a Z.ai / GLM API key (stored in macOS Keychain) to monitor five-hour and weekly remaining limits.
- **Codex**: Sign in to monitor five-hour remaining limits, refresh, or sign out.

Quota alerts temporarily surface on the island when remaining limits cross thresholds. Both providers and their icons are adapted from [OpenUsage](https://github.com/robinebers/OpenUsage) (MIT) by Robin Ebers.

## Device battery, Keep Awake, and Bluetooth connect toast

- **Battery page**: Enabled in Settings → Island → Battery → **Device battery** (on by default), Pulau dedicates an idle page to Mac battery status (updated live via IOKit + wake notifications) alongside connected AirPods, Bluetooth accessories (`system_profiler SPBluetoothDataType`), and USB/Wi-Fi synced iPhone/iPad (`ioreg`). AirPods show individual `L` / `R` / `Case` cell levels when reported.
- **Keep Awake (manual + Rex & Pi agent-aware)**: Toggleable in Settings → Keep Awake (on by default), with quick presets (`15m`, `30m`, `1h`, `2h`, `∞`) in the Battery notch page and menu bar. Uses native macOS IOKit power assertions (`IOPMAssertionCreateWithName`, system-only by default so the display can still sleep) with an automatic low-battery cutoff (`≤ 20%` unplugged). When **Auto keep awake** is enabled, Pulau monitors connected Pi Bridge sessions and running Rex terminal agents (`com.superlogical.terminal.program_status` via `--autostart=false`) — keeping your Mac awake while agents work, then counting down a configurable idle timeout (`2m`–`30m`) once all agents go idle so your Mac can sleep normally.
- **iOS-style Bluetooth connect toast**: Enabled in Settings → Island → Battery → **Bluetooth connect pop-up** (on by default). Detects newly connected audio accessories instantly via CoreAudio (`kAudioHardwarePropertyDevices`, zero Bluetooth TCC permission prompt) and briefly expands the notch (~4.5s) showing the device icon, green connected indicator, and L/R/Case pills or a circular battery ring. Already-connected devices at launch are suppressed by a baseline tracker, with a 20-second reconnect cooldown.

## Bitwarden vault

Swipe to the **Vault** page to search logins and copy a password, username, live RFC 6238 TOTP code (with per-code countdown), or URL. Favorites sort first; passwords are never displayed, only copied.

Pulau talks to the **Bitwarden CLI** (`bw`). Enable **Bitwarden vault** in Settings → Vault. Unlocking stores the CLI session key in the login Keychain, auto-locks after inactivity (default 10 minutes), sends the master password via `BW_PASSWORD` (never argv/disk), and scrubs copied values from the pasteboard after 30 seconds (tagged as concealed so Clipboard History skips them).

- **Touch ID unlock** (opt-in): Stores the master password as a `ThisDeviceOnly` Keychain item gated by a `LocalAuthentication` Touch ID check.
- **Pi credential tool**: Opted-in Pi sessions can call `pulau_get_credential`; the user picks the exact item and field at the notch or Session Center and approves explicitly.

## Clipboard history (`⌃⌥V`)

Toggleable in Settings → Clipboard (on by default). Stores up to 5 recent text, image/screenshot, or hex color clips in memory with the icon of the source app they were copied from, keyboard navigation (`↑`/`↓`, `↵` re-copy, `⌫` remove), hex color swatches, and automatic skipping of concealed password-manager pasteboard entries. Turning the toggle off clears history immediately.

## Command snippets (`⌃⌥K`)

Toggleable in Settings → Commands (on by default). A keyboard-first CLI cheat-sheet stored as plain Markdown files — **1 file per tool** in `~/.config/pulau/commands/*.md` (auto-reloaded when edited externally):

```markdown
# CrowdSec

## Ban IP sementara
`sudo cscli decisions add --ip {{ip}} -d {{duration|4h}} -r "{{reason|manual}}"`
note: Format durasi bisa 1h, 4h, 24h
pin: true
```

- **Search-first & tool chips**: Filter by tool or type multi-word queries across tool name, title, command, and notes (`crowd ban`, `caddy log`, etc.).
- **Inline parameters (`{{param}}` and `{{param|default}}`)**: Commands without parameters copy on `↵`; commands with parameters open a compact inline Fill Params view with defaults pre-filled, session recall, live rendered preview, and `⇧↵` for raw copy.
- **Quick Add & Starter Pack**: Add commands from the notch (`+`) or Settings → Commands, or click **Load Dev Starter Pack** to seed non-destructive starter files (`crowdsec.md`, `nginx.md`, `caddy.md`, `logs.md`, `crontab.md`, `python.md`).

## File shelf & drop-to-compress (video and image)

Dragging files over the island transforms the native notch surface into an integrated dropzone:

- **File Shelf** (Settings → Shelf): Park up to 12 files temporarily in the Shelf idle page, inspect size/type metadata, and drag them straight out into other apps.
- **Drop-to-Compress Video** (Settings → Compress): Drop `mp4`/`mov`/`m4v` files to compress in place via AVFoundation hardware encoders using HandBrake-style tiers (`480p HEVC`, `480p/576p/720p/1080p H.264`, `1080p HEVC`, `High Quality HEVC`), preserving portrait orientation and audio, queueing up to 5 files, and never overwriting existing files.
- **Drop-to-Compress Image** (Settings → Compress): Drop images to compress natively via ImageIO (`JPEG`, `HEIC`, or `PNG`) with configurable quality and optional EXIF metadata stripping.

## Permissions and privacy

macOS exposes no public API for observing other apps' notifications. Grant permissions in **Settings → Permissions** (with live polling status):

- **Full Disk Access**: Required for SQLite notification capture.
- **Accessibility**: Required for Accessibility capture and native banner suppression.
- **Pi Bridge**: Localhost bridge (`127.0.0.1`) for Pi session approvals, questions, and credential requests.

Clipboard clips stay strictly in memory. Command snippets live locally in `~/.config/pulau/commands/` and are never uploaded.

## License

Pulau is licensed under the GNU General Public License v3.0. See `LICENSE`.
Some interaction and system-integration code is adapted from DynamicNotch and Atoll (GPL-3.0); see `THIRD_PARTY_NOTICES.md`.
