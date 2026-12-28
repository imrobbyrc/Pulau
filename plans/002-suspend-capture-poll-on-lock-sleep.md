# Plan 002: Suspend the notification capture poll while the Mac is locked or asleep

> **Executor instructions**: Follow this plan step by step. Run every
> verification command and confirm the expected result before moving to the
> next step. If anything in the "STOP conditions" section occurs, stop and
> report — do not improvise. When done, update the status row for this plan
> in `plans/README.md` — unless a reviewer dispatched you and told you they
> maintain the index.
>
> **Drift check (run first)**: `git diff --stat c999e0d..HEAD -- Sources/Pulau/Plugins/Notification/NotificationWatcher.swift Sources/Pulau/Plugins/Clipboard/ClipboardHistoryStore.swift`
> If any in-scope file changed since this plan was written, compare the
> "Current state" excerpts against the live code before proceeding; on a
> mismatch, treat it as a STOP condition.

## Status

- **Priority**: P1
- **Effort**: S–M
- **Risk**: LOW
- **Depends on**: none
- **Category**: perf
- **Planned at**: commit `c999e0d`, 2026-12-28

## Why this matters

`NotificationWatcher` runs a 0.25 s SQLite polling timer whenever SQLite
capture mode is active. The timer keeps firing while the screen is locked and
while the Mac sleeps (timers fire immediately after wake for the missed
interval), burning CPU and waking the disk for notifications the user cannot
see. `AGENTS.md` invariant #8 requires background polling to suspend on
system sleep/screen lock and refresh on wake — `ClipboardHistoryStore` and
`DeviceBatteryStore` already do this; the watcher does not. Expected result:
zero polls while locked/asleep, an immediate poll + status refresh on wake.

## Current state

- `Sources/Pulau/Plugins/Notification/NotificationWatcher.swift:583-590` —
  where the poll timer is created (SQLite mode):

```swift
                await capture.start()
                guard isListening, generation == captureGeneration, !Task.isCancelled else { return }
                await poll(generation: generation)
                guard isListening, generation == captureGeneration, !Task.isCancelled else { return }
                timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
                    Task { @MainActor in await self?.poll(generation: generation) }
                }
```

- `Sources/Pulau/Plugins/Notification/NotificationWatcher.swift:987-1000` —
  the poll body; its guards check listening/generation but nothing about
  system suspension:

```swift
    private func poll(generation: Int) async {
        guard isListening, captureMode.usesSQLitePolling, generation == captureGeneration, !isPolling else { return }
        isPolling = true
        defer { isPolling = false }
        let notifications = await capture.poll()
        ...
    }
```

- **Exemplar to copy** — `Sources/Pulau/Plugins/Clipboard/ClipboardHistoryStore.swift`
  already implements the house pattern; read lines 230–240, 495–565 before
  writing anything. Key elements:
  - `private var isSleeping = false`, `isLocked = false`, and
    `private var isSystemSuspended: Bool { isSleeping || isLocked }` (:235)
  - `NSWorkspace.willSleepNotification` / `didWakeNotification` observers
    stored in a `workspaceObservers` array (:502-520) and removed on teardown
  - poll entry guards `guard isEnabled, !isSystemSuspended else { return }`
    (:275) and a wake handler that compares pre/post suspension state to
    refresh once (:561-564)

Match that pattern exactly — same notification names, same observer storage
and teardown style.

## Commands you will need

| Purpose | Command | Expected on success |
|---------|---------|---------------------|
| Build | `swift build` | exit 0, no warnings |
| Targeted tests | `swift test --filter "Notification|BannerSuppression"` | all pass |
| Full suite | `swift test` | exit 0 |

## Scope

**In scope** (the only files you should modify):
- `Sources/Pulau/Plugins/Notification/NotificationWatcher.swift`
- `Tests/PulauTests/` (only if you add a test; see test plan)

**Out of scope** (do NOT touch):
- `BannerSuppressor.swift` sweep timer — also runs while locked, but it is a
  separate finding; do not fold it in.
- `ClipboardHistoryStore.swift`, `DeviceBatteryStore.swift` — already correct,
  read-only exemplars.
- Capture mode switching, suppression names, any UI.

## Git workflow

- Branch: `advisor/002-poll-suspend`
- Commit style: `fix(notifications): suspend capture poll while locked or asleep`
- Do NOT push or open a PR unless the operator instructed it.

## Steps

### Step 1: Add suspension state to NotificationWatcher

Add `isSleeping`/`isLocked`/`isSystemSuspended` and the
`NSWorkspace` observers, copying `ClipboardHistoryStore.swift:230-240,495-565`
verbatim in structure (observer tokens stored in a property, removed in the
watcher's existing teardown path — find where `timer` is invalidated / `stop*`
runs; NotificationWatcher has explicit teardown for its timers, extend it,
plus `isolated deinit` if the class has one).

The wake handler must do what Clipboard's does: clear the flag, and if the
watcher was listening pre-sleep, run one immediate `poll(generation:)` so
notifications missed during sleep surface on wake.

**Verify**: `swift build` → exit 0.

### Step 2: Guard the poll

In `poll(generation:)` (NotificationWatcher.swift:987) extend the first guard:

```swift
guard isListening, captureMode.usesSQLitePolling, generation == captureGeneration, !isPolling, !isSystemSuspended else { return }
```

Do not stop/restart the timer on lock — the guard alone skips the work and
matches the house pattern (Clipboard does exactly this).

**Verify**: `swift build` → exit 0.

## Test plan

NotificationWatcher has no dedicated test file (that is finding #6, a
separate plan). This change is guard + observer wiring; the meaningful check
is the full suite staying green plus a manual check:

- Manual (document in the PR/commit): lock the screen for ~2 minutes with
  capture enabled, unlock, confirm the island still receives a notification
  posted right after unlock (wake poll works).

If the executor can add a small unit test, model after
`ClipboardHistoryTests.swift` suspension tests if they exist; otherwise skip
new tests — do not invent a harness for NSWorkspace notifications.

Verification: `swift test` → exit 0.

## Done criteria

- [ ] `swift build` exits 0 with no warnings
- [ ] `swift test` exits 0
- [ ] `grep -n "isSystemSuspended" Sources/Pulau/Plugins/Notification/NotificationWatcher.swift` matches at least the poll guard
- [ ] Observer tokens are removed in the watcher teardown (grep shows a removal call paired with the add)
- [ ] No files outside the in-scope list are modified (`git status`)
- [ ] `plans/README.md` status row updated

## STOP conditions

Stop and report back (do not improvise) if:

- `NotificationWatcher` is a struct or has no teardown path where the timer is
  invalidated — report the actual lifecycle instead of guessing.
- The exemplar lines in `ClipboardHistoryStore.swift` no longer match (drift).
- Adding observers would introduce a second workspace-center source — the
  watcher may already observe `NSWorkspace` somewhere; reuse ONE center
  instance and one observer array, do not duplicate.

## Maintenance notes

- Future BannerSuppressor sweep-suspension (finding #13) should reuse this
  exact state; keep `isSystemSuspended` named identically for greppability.
- Reviewer: confirm the wake path polls at most once (no timer restart).
