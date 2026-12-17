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
