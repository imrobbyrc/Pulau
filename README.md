# Pulau

Small macOS menu-bar app that brings incoming notifications to a notch-style banner.

## Build and run

```sh
./build-app.sh
open dist/Pulau.app
```

Choose **Minimal** under **Expand on hover** in Settings to show compact Codex and GLM usage on hover; click it for full details. **Full** opens full details on hover. Notifications always use the full banner.

Choose **Start notifications** from the menu-bar menu to enable notification banners. The setting, capture source, and Island Look are remembered after relaunch; choose **Stop notifications** to disable capture. In Settings → Notifications, choose **SQLite** (default; reads stored notifications and requires Full Disk Access) or **Accessibility** (reads only currently visible native banners and requires Accessibility permission; brief banners can be missed). Use **Test banner (visual only)** to check banner rendering without granting notification access. SQLite reads notifications delivered after capture starts; Accessibility can read banners still visible when enabled but cannot recover dismissed ones. Notifications older than two minutes are skipped after sleep or a backlog. Repeated notifications from the same app while its banner is showing are folded into one banner with a count. Right-click a banner to copy it or mute its app, or right-click the idle island panel to show or copy the most recent mirrored notification from a short in-memory history (last 10). Pulau never dismisses Notification Center entries.

While capture is listening, Pulau also hides the **native banner** of each mirrored app so it doesn't appear twice (once from macOS, once on the island). This needs **Accessibility** permission: check the Native Banners section in Settings → Notifications for live status and a grant button. Suppression is fail-open — without permission, or if Notification Center can't be reached, native banners keep showing normally and only the duplicate remains. Muted apps always keep their native banners. Apps without a Mac bundle ID, such as iPhone apps mirrored by iPhone Mirroring, are identified by their banner display name; they are mirrored and their native banner is hidden under that identity, and can be muted from Source Apps. macOS 26 can place several banners in one host window; if that window contains any muted, ambiguous, or unreadable app, Pulau leaves the entire window visible, so mirrored banners sharing it can still duplicate. Any parked native banner is restored to its original position when capture stops, the permission is revoked, or Pulau quits. Like capture, this uses undocumented Notification Center behavior (banner host windows and their Accessibility subroles) and may need updates after macOS releases.

The **System (Experimental)** island look uses undocumented Liquid Glass variant 11 and private shape/highlight APIs on macOS 27.0.1, falling back to the public HUD material on other versions. Private APIs can change or crash after system updates and are not suitable for Mac App Store distribution. The standalone tuning prototype is saved in `Experiments/notch-height-slider.swift`.

## GLM usage

Set a GLM API key from the Agent Usage menu to see your five-hour and weekly remaining limits. The key is stored in macOS Keychain and sent to Z.ai. GLM provider adapted from OpenUsage (MIT) by Robin Ebers.

## Codex usage

Sign in to Codex from the menu to see your five-hour remaining limit in the island. Use the menu to refresh or sign out. Codex provider adapted from [OpenUsage](https://github.com/robinebers/OpenUsage) (MIT) by Robin Ebers. Codex and Z.ai provider icons are sourced from OpenUsage; its MIT license is included with the icons. Provider marks remain trademarks of their respective owners.

## Device battery

When enabled in Settings → Island → Battery → **Device battery** (on by default), the expanded usage panel lists connected battery-powered devices — AirPods and Bluetooth accessories via `system_profiler SPBluetoothDataType`, and USB/Wi-Fi synced iPhone/iPad via `ioreg`'s `AppleDeviceManagement` entries. AirPods show the weakest earbud cell. Turning the toggle off clears the row immediately and stops polling. With nothing connected, the row is hidden entirely. The list refreshes every 30 seconds; both system sources are undocumented output shapes and may need updates after macOS releases.

## Drop-to-compress video

Drag a video file (`mp4`/`mov`/`m4v`) onto the island and Pulau compresses it in place, next to the source. The feature can be turned off in Settings → Island → **Video → Drop to compress video** (on by default); while off, drops are ignored and already-running jobs finish normally.

Quality follows HandBrake-style tiers in Settings → Island → **Video → Quality preset** (applies to future jobs). Bitrate is computed from a bits-per-pixel target at the source frame rate, so file size scales with resolution and motion; audio is re-encoded to AAC and always kept:

| Preset | Encoder | Height cap | Character |
| --- | --- | --- | --- |
| Highly Compressed · 480p HEVC | HEVC | 480p | Smallest possible files, for archiving |
| 480p · H.264 | H.264 | 480p | Small standard definition |
| 576p · H.264 | H.264 | 576p | PAL-height standard definition |
| Very Fast · 720p H.264 | H.264 | 720p | Fast encode, small HD files |
| Fast · 1080p H.264 | H.264 | 1080p | Standard HD, maximum compatibility |
| Balanced · 1080p HEVC | HEVC | 1080p | Same quality as Fast 1080p, smaller |
| High Quality · HEVC | HEVC | source | Keeps source resolution at best quality |

The notch shows live progress; a finished card shows before → after sizes with **Reveal in Finder**, and failures keep the original file untouched. Dropping more files queues them (up to 5); agent requests and quota alerts still preempt the surface, and cancelling is an explicit button — click-outside never cancels a running job. Export uses AVFoundation's hardware encoders; output never overwrites (a `-2`, `-3…` suffix is appended on name conflicts).

## Bitwarden vault

Swipe left on the expanded island to open the **vault page**: search logins and copy a password (tap the row), username, one-time TOTP code, or URL with the row icons. Favorites sort first; live TOTP codes are generated locally from the stored seed and show a per-code countdown. Swipe right, press `Esc`, or tap **‹ Usage** to return to the usage panel.

Pulau reads the vault through the **Bitwarden CLI**, not the desktop app (which exposes no API). Enable **Bitwarden vault** in Settings → Island → Vault; if the CLI is missing or signed out, the page shows the exact commands to run. Unlocking once stores the CLI session key in the login Keychain; the vault re-locks automatically after inactivity (default 10 minutes) or instantly from the header lock button, and the page's unlock field sends the master password to `bw` via an environment variable — never in argv or on disk. Copied values are scrubbed from the clipboard after 30 seconds (both timings configurable), and only if nothing else was copied meanwhile. Passwords are never rendered on the island, only copied.

**Touch ID unlock** (opt-in, Settings → Island → Vault or the checkbox on the locked card): after a successful typed unlock the master password is stored in the login Keychain as a device-only, unlocked-only item (`ThisDeviceOnly`). Pulau runs a Touch ID check (`LocalAuthentication`) before it reads or uses that item. Re-locks then offer **Unlock with Touch ID** — biometry releases the stored password, `bw` is re-unlocked, and the session resumes. If the stored password goes stale (master password changed on Bitwarden's side), it is dropped automatically and the next typed unlock re-stores it; turning the toggle off removes the stored password. (A `.userPresence` Keychain access control can't be used: on macOS it requires a `keychain-access-groups` entitlement that a locally signed app without a provisioning profile doesn't have.)

Opted-in Pi sessions can also request a credential with the `pulau_get_credential` tool: the request surfaces like any agent request, the user picks the exact vault item and field (with an inline unlock field when the vault is locked) and approves — the secret goes straight back to the Pi tool call and is never stored by Pulau.

## Permission and privacy

macOS has no public API for observing notifications from other apps. Pulau offers two capture sources. **SQLite** (default) reads the private `usernoted` database in read-only mode, so macOS updates may break capture; it requires **Full Disk Access**. **Accessibility** reads only visible Notification Center banner text through Accessibility; it can miss alerts that disappear before a scan and requires Accessibility permission.

1. Open **Full Disk Access Settings…** from Pulau's menu.
2. Add `dist/Pulau.app` and enable it.
3. Quit and relaunch Pulau. If notifications were enabled, capture resumes automatically.

Hiding native banners additionally requires **Accessibility** access: grant it from Settings → Notifications → Native Banners (or Privacy & Security → Accessibility). In SQLite mode, capture works without this permission and native banners simply stay visible. In Accessibility mode, native banners are the capture source; Pulau only hides a shared host window when every banner in it was successfully parsed and every app is enabled. Suppression is fail-open: on permission loss, unreadable banners, or unhealthy SQLite capture, native banners stay or are restored so notifications are not silently lost.

There is no permission prompt. The build script signs with the first available Apple Development identity, like drSim; no provisioning profile is needed because app is not sandboxed. Full Disk Access is broad and notification text may contain sensitive content, including authentication codes. Live database capture and live native-banner suppression have not yet been tested end to end on this machine.

## License

Pulau is licensed under the GNU General Public License v3.0. See `LICENSE`.
Some interaction and system-integration code is adapted from DynamicNotch (GPL-3.0); see `THIRD_PARTY_NOTICES.md`.
