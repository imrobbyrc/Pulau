# Plan 004: Cancel the stale quota dismissal when the user click-dismisses the quota bubble

> **Executor instructions**: Follow this plan step by step. Run every
> verification command and confirm the expected result before moving to the
> next step. If anything in the "STOP conditions" section occurs, stop and
> report — do not improvise. When done, update the status row for this plan
> in `plans/README.md` — unless a reviewer dispatched you and told you they
> maintain the index.
>
> **Drift check (run first)**: `git diff --stat c999e0d..HEAD -- Sources/Pulau/Plugins/Notification/NotificationWatcher.swift Sources/Pulau/Core/BannerPresenter.swift`
> If any in-scope file changed since this plan was written, compare the
> "Current state" excerpts against the live code before proceeding; on a
> mismatch, treat it as a STOP condition.

## Status

- **Priority**: P1
- **Effort**: S
- **Risk**: LOW
- **Depends on**: none (execute AFTER plan 003 if both are done — same files,
  avoids merge friction)
- **Category**: bug
- **Planned at**: commit `c999e0d`, 2026-12-28

## Why this matters

When a quota bubble is showing and the user clicks outside, the watcher's
armed dwell `Task` (which would dismiss the bubble at the end of its ~6 s
dwell) is neither cancelled nor reset. If a low-battery or device-connect
alert presents within the leftover dwell window, the stale task fires, runs
`presenter.dismiss()` (collapsing the new alert) and `presenter.clear()`
(destroying it) — the user sees the alert for ~1–2 s instead of its full
5 s / 4.5 s dwell and can miss a low-battery warning entirely. The
swipe-down path already resets this state correctly; click-outside must
match it.

## Current state

- `Sources/Pulau/Plugins/Notification/NotificationWatcher.swift:1185-1188` —
  click-outside does nothing to the dwell state:

```swift
    private func handleClickOutside() {
        updatePointer()
        guard !pointerInside else { return }
        presenter.clickOutside()
    }
```

- `Sources/Pulau/Core/BannerPresenter.swift:629-638` —
  `presenter.clickOutside()` routes a visible quota bubble to `clear()`
  (`note != nil || quotaAlert != nil || ... → clear()`); `clear()` nils
  `quotaAlert` (BannerPresenter.swift:750 area) but never touches the
  watcher-owned `dismissTask`.
- `Sources/Pulau/Plugins/Notification/NotificationWatcher.swift:1657-1664` —
  the CORRECT pattern (swipe-down path) that resets everything:

```swift
    private func dismissCurrentNotificationFromUser() {
        dismissTask?.cancel()
        clearDismissalTiming()
        activeQuotaAlert = nil
        presenter.clear()
        updatePointer()
        DispatchQueue.main.async { [weak self] in
            self?.presentNextNotificationIfIdle()
            self?.presentPendingCompressIfIdle()
            self?.presentPendingImageCompressIfIdle()
            self?.presentNextBatteryAlertIfIdle()
            self?.presentNextDeviceConnectAlertIfIdle()
        }
    }
```

- Stale-task damage path: `beginDismissalTransition`
  (NotificationWatcher.swift:1610-1617) runs `presenter.dismiss(duration:)`
  then in its continuation `presenter.clear()` and the drain calls — the
  `presenter.generation == generation` guard does NOT save the new battery
  alert because `presentBatteryAlert`/`presentDeviceConnectionAlert` never
  bump `generation` (only the notification `present(...)` does,
  BannerPresenter.swift:247).

## Commands you will need

| Purpose | Command | Expected on success |
|---------|---------|---------------------|
| Build | `swift build` | exit 0, no warnings |
| Full suite | `swift test` | exit 0 |

## Scope

**In scope**:
- `Sources/Pulau/Plugins/Notification/NotificationWatcher.swift`

**Out of scope** (do NOT touch):
- `Sources/Pulau/Core/BannerPresenter.swift` — `clickOutside()`/`clear()` and
  the generation bumping rules stay as-is (notification `present` bumps;
  battery/device do not). The fix lives entirely in the watcher.
- `dismissCurrentNotificationFromUser` (already correct), quota dwell
  scheduling, queue ordering.

## Git workflow

- Branch: `advisor/004-click-outside-dwell-reset`
- Commit style: `fix(notifications): cancel stale quota dwell on click-outside`
- Do NOT push or open a PR unless the operator instructed it.

## Steps

### Step 1: Reset dwell state in handleClickOutside when a quota bubble was just cleared

`presenter.clickOutside()` clears the quota bubble synchronously, so after the
call the watcher can detect the transition. Replace `handleClickOutside` with:

```swift
    private func handleClickOutside() {
        updatePointer()
        guard !pointerInside else { return }
        let hadQuotaAlert = activeQuotaAlert != nil && presenter.quotaAlert != nil
        presenter.clickOutside()
        guard hadQuotaAlert, presenter.quotaAlert == nil else { return }
        // The bubble went away through presenter.clickOutside(); the armed
        // dwell task would otherwise fire later and dismiss whatever presents
        // next (battery/device alerts never bump generation).
        dismissTask?.cancel()
        clearDismissalTiming()
        activeQuotaAlert = nil
        DispatchQueue.main.async { [weak self] in
            self?.presentNextNotificationIfIdle()
            self?.presentPendingCompressIfIdle()
            self?.presentPendingImageCompressIfIdle()
            self?.presentNextBatteryAlertIfIdle()
            self?.presentNextDeviceConnectAlertIfIdle()
        }
    }
```

Keep the drain list identical to `dismissCurrentNotificationFromUser` so
queue-ordering behavior stays consistent between the two dismissal paths.

Note: the regular-notification click-outside path (`presenter.note != nil`)
intentionally keeps its armed dwell — `presenter.clickOutside()` clears the
note and the stale task's later dismiss/clear are harmless no-ops for it;
only the quota transition is fixed here. Do not broaden the cancel.

**Verify**: `swift build` → exit 0.

## Test plan

The scheduling lives in the watcher, which has no test file today (finding #6,
separate plan); do not invent a harness. Validation:

- `swift test` → exit 0 (full suite green).
- Manual check (document in commit message): present a quota bubble (or use
  the preview hooks), click outside, immediately trigger a battery alert
  (charge toggle with low-battery threshold configured), and confirm it shows
  for its full dwell and is not force-dismissed mid-way.

## Done criteria

- [ ] `swift build` exits 0 with no warnings
- [ ] `swift test` exits 0
- [ ] `handleClickOutside` cancels `dismissTask`, calls `clearDismissalTiming()`, nils `activeQuotaAlert`, and drains the same five present calls as `dismissCurrentNotificationFromUser` (grep-visible)
- [ ] No files outside the in-scope list are modified (`git status`)
- [ ] `plans/README.md` status row updated

## STOP conditions

Stop and report back (do not improvise) if:

- `handleClickOutside` or `dismissCurrentNotificationFromUser` no longer match
  the excerpts (drift — plan 003 may have touched this file; re-base the
  excerpt on the live code and confirm the pattern still applies).
- `activeQuotaAlert` is not an optional property on the watcher (name drift).
- `presenter.clickOutside()` turns out to be async or animated in a way that
  leaves `presenter.quotaAlert != nil` immediately after the call — report
  the observed timing instead of adding sleeps.

## Maintenance notes

- After plan 006 (characterization tests for NotificationWatcher) lands, add a
  regression test for this sequence: quota presented → click-outside →
  battery alert presents → no dismissal within 3 s.
- Reviewer: confirm the regular-notification path behavior is unchanged.
