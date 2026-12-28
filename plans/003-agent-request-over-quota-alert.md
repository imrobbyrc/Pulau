# Plan 003: Surface pending Pi agent requests over an active quota alert

> **Executor instructions**: Follow this plan step by step. Run every
> verification command and confirm the expected result before moving to the
> next step. If anything in the "STOP conditions" section occurs, stop and
> report — do not improvise. When done, update the status row for this plan
> in `plans/README.md` — unless a reviewer dispatched you and told you they
> maintain the index.
>
> **Drift check (run first)**: `git diff --stat c999e0d..HEAD -- Sources/Pulau/Core/BannerPresenter.swift Sources/Pulau/Core/IslandBannerView.swift Sources/Pulau/Plugins/Notification/NotificationWatcher.swift Tests/PulauTests/BannerPresenterTests.swift`
> If any in-scope file changed since this plan was written, compare the
> "Current state" excerpts against the live code before proceeding; on a
> mismatch, treat it as a STOP condition.

## Status

- **Priority**: P1
- **Effort**: M
- **Risk**: MED
- **Depends on**: none (execute before plan 004 — both touch BannerPresenter)
- **Category**: bug
- **Planned at**: commit `c999e0d`, 2026-12-28

## Why this matters

Canonical priority (`IslandContentPriority.swift`) ranks agent requests (400)
above quota alerts (300), and `PRODUCT.md` states Pi requests must never be
hidden behind lower-priority content. But when a quota alert is on screen and
a Pi request arrives, the request is stored in the presenter yet the notch
keeps showing only the quota bubble for the full quota dwell (~6 s + transition)
because the view branches on `quotaAlert` first. The user misses the highest
priority surface content. Fix: suspend the quota alert while the request is
up, restore it when the request clears, and re-arm the quota dwell.

## Current state

- `Sources/Pulau/Core/IslandBannerView.swift:130-137` — the view branch that
  hides the surface (and thus the request card) while any quota alert exists:

```swift
    var body: some View {
        ZStack(alignment: .top) {
            if let alert = presenter.quotaAlert {
                QuotaLiquidAlert(alert: alert, state: presenter.state, notchWidth: notchWidth)
                    .transition(.opacity)
            } else {
                surface
```

- `Sources/Pulau/Core/BannerPresenter.swift:471-497` —
  `presentAgentRequest(_:)`; the `else` branch (quotaAlert != nil) stores the
  request but leaves `quotaAlert` up, so the view never shows it:

```swift
    func presentAgentRequest(_ request: PiAgentRequest) {
        guard !(isAgentRequestHidden && agentRequest?.id == request.id) else { return }
        resetVaultPage()
        if agentRequest?.id == request.id {
            agentRequest = request
            return
        }
        if quotaAlert == nil {
            withAnimation(Motion.spring) {
                ...
                agentRequest = request
                state = .full
            }
        } else {
            withAnimation(Motion.content) {
                measuredRequestHeight = nil
                ...
            }
        }
    }
```

- `Sources/Pulau/Core/BannerPresenter.swift` — quota is set only via the
  `present(...)` path (`quotaAlert = quotaAlert` at :242, `generation = UUID()`
  at :247). `clearAgentRequest()` is at :647; its `shouldCollapse` computation
  checks `quotaAlert == nil` (line ~650).
- `Sources/Pulau/Plugins/Notification/NotificationWatcher.swift:1607-1617` —
  the quota dwell dismissal (`beginDismissalTransition`): sleeps until the
  dwell deadline, then `presenter.dismiss(duration:)` + `presenter.clear()`.
  `presenter.dismiss()` (:717-724) early-returns while `agentRequest != nil`,
  but the continuation still calls `presenter.clear()`, which nils
  `quotaAlert` (:750 area) — i.e. the stale dwell would kill the suspended
  bubble mid-request.
- `Sources/Pulau/Core/BannerPresenter.swift:142` — `generation` is
  `@Published private(set) var generation = UUID()`.
- Presenter callback convention: `BannerPresenter` exposes optional closures
  the watcher wires (see `presenter.onOpenSourceApp = ...` in
  `NotificationWatcher.swift` near the `onFileDropEnded` wiring). Follow it.
- Test exemplar: `Tests/PulauTests/BannerPresenterTests.swift` — pure
  presenter state-machine tests; model new tests after it.

## Commands you will need

| Purpose | Command | Expected on success |
|---------|---------|---------------------|
| Build | `swift build` | exit 0, no warnings |
| Presenter tests | `swift test --filter BannerPresenterTests` | all pass incl. new |
| Full suite | `swift test` | exit 0 |

## Scope

**In scope**:
- `Sources/Pulau/Core/BannerPresenter.swift`
- `Sources/Pulau/Plugins/Notification/NotificationWatcher.swift`
- `Tests/PulauTests/BannerPresenterTests.swift`

**Out of scope** (do NOT touch):
- `Sources/Pulau/Core/IslandBannerView.swift` — with the suspension design the
  ZStack branch becomes correct without edits (quotaAlert is nil while the
  request is up). Do not "also fix it" in the view.
- Quota alert acquisition/queueing logic in the watcher's
  `presentNextNotificationIfIdle`.
- `clearNotification` / hide-only semantics for Pi requests (AGENTS.md #5 —
  hide must never delete or defer the request; this plan must not change it).

## Git workflow

- Branch: `advisor/003-request-over-quota`
- Commit style: `fix(island): surface Pi agent request over active quota alert`
- Do NOT push or open a PR unless the operator instructed it.

## Steps

### Step 1: Suspend the quota alert in the presenter

In `BannerPresenter`:

1. Add `@Published private(set) var suspendedQuotaAlert: <same type as
   quotaAlert>` next to the existing `quotaAlert` property. Copy the exact
   type from the `quotaAlert` declaration.
2. In `presentAgentRequest(_:)`'s `else` branch (quotaAlert != nil), replace
   the current body with: move the bubble aside and present the request with
   the same layout resets the `if` branch performs:

```swift
} else {
    withAnimation(Motion.spring) {
        suspendedQuotaAlert = quotaAlert
        quotaAlert = nil
        measuredRequestHeight = nil
        measuredCompressHeight = nil
        measuredImageCompressHeight = nil
        measuredExpandedContentWidth = nil
        batteryAlert = nil
        deviceConnectionAlert = nil
        isAgentRequestHidden = false
        agentRequest = request
        state = .full
    }
}
```

3. Immediately after suspending, fire a new optional callback
   `onQuotaSuspended: (() -> Void)?` (add it next to the other presenter
   callbacks) so the watcher can disarm the quota dwell.

**Verify**: `swift build` → exit 0.

### Step 2: Restore the bubble in `clearAgentRequest`

At the end of `clearAgentRequest()` (after the withAnimation blocks), restore:

```swift
if let suspended = suspendedQuotaAlert {
    suspendedQuotaAlert = nil
    withAnimation(Motion.content) { quotaAlert = suspended }
    onQuotaRestored?()
}
```

Add the matching `onQuotaRestored: (() -> Void)?` callback. Note: the
`shouldCollapse`/target computations inside `clearAgentRequest` run while
`quotaAlert == nil` — leave them as-is; the restored bubble renders over
whatever state remains (the ZStack shows `QuotaLiquidAlert` whenever
`quotaAlert != nil`).

**Verify**: `swift build` → exit 0.

### Step 3: Wire the watcher dwell to suspension

In `NotificationWatcher` where the presenter callbacks are assigned (near the
`onFileDropEnded` wiring):

1. `onQuotaSuspended`: cancel the armed dwell — `dismissTask?.cancel()`,
   `clearDismissalTiming()`. Keep `activeQuotaAlert` set (it tracks which
   alert owns the current dismissal timing).
2. `onQuotaRestored`: re-arm the dwell by calling the same private function
   the watcher uses when it first presents a quota alert (search for the
   caller of `beginDismissalTransition` that computes the dwell deadline —
   grep `dismissalDeadline` in NotificationWatcher.swift). Pass the same
   quota alert that is live again.

**Verify**: `swift build` → exit 0.

## Test plan

Add to `Tests/PulauTests/BannerPresenterTests.swift` (pure presenter tests;
the callbacks are plain closures — assert they fire):

- `testAgentRequestSuspendsQuotaAlertAndRestoresOnClear`: present a quota
  alert via `present(...)`, then `presentAgentRequest(_)`; assert
  `presenter.quotaAlert == nil`, `presenter.suspendedQuotaAlert != nil`,
  `presenter.agentRequest != nil`; then `clearAgentRequest()`; assert
  `quotaAlert == suspended` value, `suspendedQuotaAlert == nil`,
  `agentRequest == nil`, and that both callbacks fired exactly once.
- `testAgentRequestUpdateDuringSuspensionKeepsBubbleSuspended`: republish the
  same request id (the `agentRequest?.id == request.id` early path) while
  suspended; assert the bubble stays suspended.

Verification: `swift test --filter BannerPresenterTests` → all pass, incl. 2 new.

## Done criteria

- [ ] `swift build` exits 0 with no warnings
- [ ] `swift test` exits 0; the 2 new tests exist and pass
- [ ] While a request is up with a suspended bubble, `presenter.quotaAlert == nil` (so the view renders the request card) — provable from the new tests
- [ ] `clearAgentRequest` never deletes or defers the pending request (AGENTS.md #5 unchanged)
- [ ] No files outside the in-scope list are modified (`git status`)
- [ ] `plans/README.md` status row updated

## STOP conditions

Stop and report back (do not improvise) if:

- The live `presentAgentRequest` / `clearAgentRequest` no longer match the
  excerpts above (drift from the drag-fix work, commit 1ab5bdb).
- The type of `quotaAlert` is not a plain value type usable in a second
  `@Published` property as-is (e.g. it is generic or reference-owned).
- Re-arming the dwell in Step 3 requires touching
  `IslandContentPriority.swift` or the queue logic — report what you found.
- `presenter.clear()` in the live code would delete a pending
  `agentRequest` (it must not — verify the `clear()` branch at
  BannerPresenter.swift:727 preserves `agentRequest`).

## Maintenance notes

- If a third high-priority content type is ever added, extend the
  suspend/restore pattern rather than newting lower-priority content —
  suspension keeps dwell state consistent.
- Reviewer: confirm quota alerts arriving while a request is already up still
  queue (the `present(...)` guard at :252 already blocks overlap; do not
  change it).
