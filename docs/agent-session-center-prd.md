# Pulau agent sessions and requests

| Field | Value |
|---|---|
| Status | MVP implementation in progress |
| Prepared | 2026-11-27 |
| Design collaboration | Codex GPT-6.1 Terra |
| Review | GLM 5.3 Flash High complete |
| Implementation | Approved for MVP; global Pi settings and Rex Remote Control changes remain out of scope |

## Confirmed MVP choices

- **First target:** Pi agent running in Rex terminal sessions. Read-only feasibility check confirms session/status monitoring is supported; actionable questions and approvals require a companion Pi extension and local bridge.
- **Restart recovery:** re-query the integration; Pulau must not persist prompts, commands, or answer drafts. The extension re-reports live in-memory requests after Pulau reconnects; if it cannot, show unknown rather than claiming resolution. Pi may retain the tool response in its own session transcript as normal Pi behavior.
- **Concurrent requests:** FIFO by arrival. A new request never replaces the request currently displayed. When the current request is answered or deferred with `Later`, show the oldest non-deferred request. A deferred request stays pending in Session Center and returns only when the user opens it there; it is not auto-presented again.

## Product context

Pulau is a macOS menu-bar app that brings notifications to a notch-style banner and shows Codex and GLM quota. The current island expands to 360 × 130 pt. The app has no terminal-session or agent-request integration today. `NotificationPresentationTiming` in `Sources/Pulau/Plugins/Notification/NotificationQueue.swift` gives ordinary notifications a 6-second solo dwell or 2.5-second burst dwell. `Sources/Pulau/Core/IslandBannerView.swift` keeps notification text compact and opens its source app on tap. Agent questions and approvals need a separate request queue and lifecycle so they do not expire with ordinary notifications.

The previous agent-monitoring UI was removed because its design was poor. This PRD keeps the feature goal and replaces the old presentation.

**Current implementation basis:** `Sources/Pulau/Core/IslandBannerView.swift` fixes the island at 360 pt wide and truncates compact notification text. `Sources/Pulau/Plugins/Notification/NotificationWatcher.swift` owns the 440 pt notification panel and timed dismissal. `Sources/Pulau/Plugins/Notification/NotificationQueue.swift` handles notification priority and deduplication. `Sources/Pulau/PulauApp.swift` currently exposes Settings and Quit in the menu. `Package.swift` has no terminal or agent integration dependency, and `Sources/Pulau` has no terminal-session integration.

## Pi + Rex feasibility

**Verdict: feasible with a companion Pi extension; basic monitoring already works, but full request handling is not plug-and-play.** Read-only check used Pi 1.6.1 and Rex server 0.1.0-preview.25 (API revision 24). No processes, settings, or app code were changed.

- **Session discovery and status:** Rex exposes stable session/window/block identifiers and terminal methods `process` and `program_status`, plus `program_status_changed` events. Pi's default interactive TUI emits OSC 7501 status: working/done/error/idle, or blocked with a kind and the first line of a dialog title. It does not expose the full question, options, approval scope, or assistant output through this channel. See `/Users/robby/.pi/agent/install/releases/1.6.1/node_modules/@earendil-works/pi-coding-agent/dist/modes/interactive/program-status-reporter.js:3-13,80-100` and `/Users/robby/.pi/agent/install/releases/1.6.1/node_modules/@earendil-works/pi-coding-agent/dist/modes/interactive/interactive-mode.js:363-364,2300-2321`.
- **Open/focus session:** Rex provides `session.focus_block` and a client `session.select` action. Calling the Rex app to switch sessions uses `client.perform`; client actions require Rex Remote Control, which is off by default. Pulau must not enable it silently. Rex's `process` method intentionally omits complete command arguments; `com.superlogical.terminal.write` only queues typed text and provides no read/ack, so neither is a safe request-response channel.
- **Questions and approvals:** Pi has no universal question/request registry. Its `ui_prompt_start/end` events report only kind/title. Extensions can issue select/confirm/input/editor prompts; `tool_call` can block a tool, and `ctx.abort()` can stop the active operation. A purpose-built Pi extension can own the request and tool-gating flow, expose exact request identity/content/options to Pulau over local IPC, wait for a correlated response, and report an explicit acknowledgement/withdrawal. Arbitrary prompts from unrelated extensions are not supported by the event metadata alone. See `/Users/robby/.pi/agent/install/releases/1.6.1/node_modules/@earendil-works/pi-coding-agent/docs/extensions.md:697-715,973-1010,1255-1258` and `/Users/robby/.pi/agent/install/releases/1.6.1/node_modules/@earendil-works/pi-coding-agent/dist/core/extensions/types.d.ts:260-267`.
- **RPC alternative:** Pi's `--mode rpc` has a correlated extension UI request/response protocol for select/confirm/input/editor, but it is a separate managed process; it cannot attach to an already-running interactive TUI. `ctx.ui.custom()` is unavailable in RPC mode. RPC and extension APIs expose abort/stop, not pause. See `/Users/robby/.pi/agent/install/releases/1.6.1/node_modules/@earendil-works/pi-coding-agent/docs/rpc-extension-ui.md:1-31` and `/Users/robby/.pi/agent/install/releases/1.6.1/node_modules/@earendil-works/pi-coding-agent/docs/cli-integration.md:1-8,56-77`.
- **Restart/reconciliation:** Pi/Rex do not provide a built-in persisted request store. Re-query-only recovery works only if the companion extension can re-report its in-memory pending request after Pulau reconnects. If that snapshot is unavailable, mark delivery/request state unknown; do not synthesize an answer or replay typed input.

**MVP boundary:** list Pi sessions that explicitly load the bundled extension; use Rex identity when `rex whoami --json` succeeds. Structured questions/approvals work only through the Pulau Pi extension. `Approve once` applies to the exact tool name and arguments included in that request; it is not a global policy that intercepts every Pi tool. `Stop` may be offered only for a live run and sends `ctx.abort()` through the validated bridge; omit `Pause`. Session focus is disabled unless the user has independently enabled Rex Remote Control. The extension is opt-in via `pi -e <path>`; do not edit global Pi settings.

## Problem and user

A developer running coding agents in terminal sessions must notice when an agent needs a choice, a free-text answer, or approval, then act without losing the relevant session or context. A status badge alone does not solve this. The user needs the exact request, a safe action, and a reliable way back to the terminal session.

**Primary job:** answer or resolve an agent request from Pulau, then return to the same terminal session when needed.

## Goals

- Show discoverable terminal sessions in a focused Session Center.
- Focus the associated terminal session when the user selects Open.
- Show agent task and status only when an integration reports them.
- Present agent questions, multi-question forms, and approvals as persistent, actionable island expansions.
- Send the selected answer or decision to the correct request and session.
- Keep unresolved requests visible until acknowledged, explicitly deferred, or reconciled as stale.
- Preserve existing quota display and ordinary notification behavior.

## Non-goals

- Build a terminal emulator or general process dashboard.
- Infer an agent's task, approval state, or progress from terminal output.
- Promise pause, stop, answer, or approval controls for arbitrary processes.
- Store terminal transcripts or agent prompts as activity history.
- Recreate the removed agent UI or add an activity feed without a user need.

## Design direction

**Scene:** a developer is coding at a Mac with multiple agent sessions in terminals. An agent question arrives while the developer is focused on another task; Pulau should make the request legible and answerable without requiring an immediate context switch.

**Visual language:** retain the island's dark surface for its notification-like expansion. Use standard macOS controls and system appearance in the larger Session Center. Glass remains limited to the island surface; the session list and detail area stay visually quiet. Use one state accent for a real pending request, not decoration. Avoid nested cards, persistent pulses, and dense activity timelines.

**Dials:** ENERGY 1, RHYTHM 2, MOTION 1. Calm by default, with clear emphasis only for a pending request. The list-detail window has a predictable scan order; the request expansion is a distinct, purposeful state. Motion only signals expansion and collapse.

**Reference anchors:** macOS Notification Center for persistent actionable requests, Activity Monitor for scannable session identity, and Terminal for session context. Use their familiar interaction patterns, not their visual styling.

## Information architecture

1. **Island glance:** keep current quota values and ordinary notifications. Do not squeeze a session dashboard into the 360 × 130 pt surface.
2. **Session Center:** add a `Sessions…` item to Pulau's menu-bar menu. Open a normal, resizable macOS window with a session list and a selected-session detail pane. A request expansion links to its session and to this window.
3. **Request expansion:** when a supported agent emits a user question or approval request, expand the island automatically. The request view may grow beyond the ordinary 130 pt island height and scroll when needed. Never silently truncate content needed to answer or approve. If the full request cannot fit, show a clear `View details` action that opens the complete request in Session Center. Do not allow approval until its exact action and scope are visible.

### Concurrent requests

One request occupies the island at a time. The user chose a queue that does not interrupt: a new request must not replace the request currently shown. Session Center lists every pending request independently, including requests hidden with `Later`, and shows which one Pulau is presenting. The island must expose a route to Session Center when more than one request is pending.

Show a pending count in Session Center. Requests are FIFO and never replace the current island request. `Later` defers that request and leaves it pending for manual reopening; the next non-deferred request may then expand. Do not discard, merge, or auto-answer requests.

### Session Center wireframe

```text
┌ Sessions ─────────────────────────────────────────────────────────────┐
│ Sessions                         Selected session                     │
│                                                                        │
│ Needs response                   Terminal: [reported app/session]      │
│  [Session name] Approval needed  Agent: [reported agent]               │
│                                  State: Waiting for approval           │
│ Other sessions                  Task: [reported task, if available]   │
│  [Session name] Running                                               │
│  [Session name] Agent unknown   Request                               │
│                                  [Exact request and arguments]         │
│                                  [Scrollable details]                  │
│                                  [Deny] [Approve once]                 │
│                                  [Open terminal] [Stop]               │
└────────────────────────────────────────────────────────────────────────┘
```

Rows needing a response sort before running sessions. Selecting a row updates the detail pane. Omit fields the integration cannot verify. Show `Pause` and `Stop` only when the selected integration declares them safe and supported. The list scrolls when sessions exceed the visible area.

### Question expansion wireframe

```text
┌ Codex · Needs your answer ─────────────────────────────────┐
│ [Exact question from the agent]                             │
│                                                             │
│ ◉ [Choice supplied by the agent]                            │
│ ○ [Another supplied choice]                                  │
│ ○ Write a response                                           │
│                                                             │
│ [View details] [Later] [Open terminal] [Send answer]         │
└─────────────────────────────────────────────────────────────┘
```

For a free-text question, replace the choice list with a visibly labeled text field. For a multi-select request, use checkboxes. For a form with multiple questions, show one question at a time with `1 of N`, `Back`, and `Next`; preserve all answers while navigating. The final step offers a review and sends the completed response as one request. `View details` opens the complete form in Session Center. Display only options and validation supplied by the agent integration. Do not preselect an answer with consequences.

### Approval expansion

```text
┌ Approval needed · [session] ────────────────────────────────┐
│ [Exact action, command, and scope supplied by the agent]     │
│ [View details] [Later] [Open terminal] [Deny] [Approve once] │
└─────────────────────────────────────────────────────────────┘
```

Approval is not an ordinary answer. State the requested action and scope before `Approve once`; never imply broader or persistent permission. If the integration cannot provide exact details, do not offer approval in Pulau.

## Core flows

### Answer an agent question

1. A supported agent integration reports a request with a stable session and request identity.
2. Pulau presents the request and expands the island. The expansion does not steal keyboard focus.
3. The user reviews the exact question, optional context, and agent-supplied choices. `View details` opens Session Center focused on this request; `Open terminal` focuses the corresponding terminal session when supported. `Later` collapses the island without resolving the request.
4. The user selects an option or enters a response, then chooses `Send answer`. For a multi-question form, Pulau retains each answer while the user navigates and submits the completed form once.
5. Pulau shows `Sending…` and disables duplicate submission. It clears the pending request only after the integration acknowledges the response.
6. On failure, Pulau retains the response draft and request in memory, explains the failure, and offers a deliberate retry. The draft is not restored after app restart; ambiguous submissions are reconciled before retrying.

### Approve or deny an action

1. The integration reports an approval request and its exact action/scope.
2. Pulau expands the island and presents `Deny` and `Approve once` as distinct actions.
3. `View details` opens Session Center focused on this request. `Open terminal` focuses its terminal session when supported. No action is selected by default.
4. Pulau clears the request only after acknowledgement. A stale or disconnected request disables approval until reconciled.

### Manage sessions

1. The user opens `Sessions…` from Pulau's menu-bar menu.
2. The list groups requests needing a response above other active sessions, FIFO within each group.
3. Selecting a session shows its terminal identity, integration-reported agent state, current task if available, and supported actions.
4. `Open terminal` focuses the original session when the terminal integration supports it. Do not silently open a new unrelated shell as a substitute.

## Interaction and safety rules

- New actionable requests expand automatically unless a quota alert is currently active. A request temporarily covers an ordinary notification and pauses its remaining dwell; resume that notification after no request is being presented. Ordinary session status never interrupts the user.
- A question or approval request never expires on the ordinary notification timer.
- `Later` collapses the expansion, leaves request pending in Session Center, and permits the next non-deferred request to expand. A deferred request does not reappear automatically. Closing or clicking away never sends a response.
- Multiple requests remain separately addressable. Resolving one must not resolve or discard another.
- Keep question responses, approvals, and session controls distinct. Every action includes its session and request identity.
- `Pause` and `Stop` are integration capabilities, not generic process signals. Pi has no verified Pause API. `Stop` is offered only for a live run, requires confirmation, and targets that Pi run through `ctx.abort()`; never terminate the terminal app or shell.
- If a terminal is discoverable but its agent is not recognized, show only verified session facts and safe supported actions. Label the agent/task as unknown rather than guessing.
- Do not auto-focus a text field or steal keyboard input on passive expansion. If the user opens the request through keyboard navigation, place initial focus on its heading/content, then follow visual order to the response field and actions.
- `Deny` and `Approve once` never use the default-button role. Return must not trigger either action unless the user has explicitly focused that control. VoiceOver announces a new request and its type without moving keyboard focus.
- Escape or `Later` may defer the view but must not deny or approve.
- Pulau and the bridge never write prompt text, command arguments, answers, or drafts to logs or disk. Pi may persist the returned tool result in its own session transcript; that is standard Pi behavior and outside Pulau's storage. The bridge stores active requests/drafts in memory only.
- A request queue is separate from `PulauNotificationQueue`. Requests retain stable session/request identities and remain pending across presentation dismissal until the agent acknowledges a response, reports withdrawal, or reconciliation confirms another state.
- **Reconciliation** means asking the adapter to confirm the same request identity and its current state after a disconnect or uncertain send. If the adapter confirms receipt, mark the response acknowledged. If it confirms the request still awaits a response, retain the draft and allow an explicit retry. If it cannot confirm either state, show `Delivery status unknown`, keep the request pending, and do not retry blindly.
- Use labeled native controls, visible keyboard focus, logical tab order, VoiceOver names, and text labels alongside state color. Respect Reduce Motion.

## Required states

| State | User sees | User can do |
|---|---|---|
| No sessions | `No connected Pi sessions` and instructions to launch Pi with the bundled extension | Launch Pi with the opt-in `-e` extension argument |
| Discovering | Which terminal/session sources Pulau is checking | Wait for discovery to finish |
| Rex focus unavailable | Rex Remote Control is not enabled; session data remains visible | Enable Remote Control yourself in Rex settings, or use the list without focus actions |
| Unknown agent | Verified terminal identity; agent task and semantic controls marked unavailable | Open terminal only if Rex Remote Control is already enabled; no invented answer or approval controls |
| Running | Integration-reported state and task, if available | Open if Rex Remote Control is already enabled; confirm before Stop |
| Waiting for answer | Exact question, options/context, pending state | Answer, open session, or defer |
| Waiting for approval | Exact action and scope | Deny, approve once, open session, or defer |
| Sending | Pending response and disabled duplicate submit | Wait |
| Send failed | Clear failure status, preserved draft, request identity | Reconcile first; retry only when the adapter confirms the request still awaits a response |
| Delivery status unknown | Adapter cannot confirm whether it received the response | Open terminal if supported; wait or check status when adapter supports it; do not resubmit blindly |
| Stale/disconnected | Request cannot currently be confirmed | Open terminal if supported; wait for reconnection; unsafe actions stay disabled |
| Request withdrawn | Agent no longer expects a response | Show why, disable response actions, and never auto-send |
| Answer acknowledged | Confirmation that agent received the response | Review it, then dismiss the confirmation |
| Session ended | Session ended; unresolved request reconciled or explicitly marked unavailable | Return to the session list |

## Data and privacy

Use separate adapters for terminal discovery and agent semantics. Terminal discovery may provide a terminal app, session identifier, working directory, and focus action. Agent adapters may provide agent identity, task/status, request type, one or more question schemas with options/validation, approval details, and supported controls. Each field must identify its source and be omitted when unavailable.

The first target is Pi running in Rex sessions, as selected by the user. Only Pi sessions that load the opt-in extension are listed; the extension attempts `rex whoami --json` to associate the session, but works without Rex metadata as a Pi-only session. Re-query-only recovery remains the policy: Pulau stores no prompt, command, answer, or draft data on disk. Re-query is limited to request state the live Pi extension can report; if the extension/process cannot restore it after relaunch, show status as unknown and require the user to inspect the session. Pi itself may persist the extension tool result in its normal session transcript.

## Acceptance criteria

1. A session list shows only verified terminal/session facts. Unsupported agent details and controls are absent or explicitly marked unknown.
2. Selecting `Open terminal` focuses the corresponding existing session when supported; Pulau does not silently open an unrelated shell.
3. An actionable question expands automatically and remains pending beyond the ordinary timeout. Pulau shows the full request, or a clear `View details` route to an untruncated copy. Pulau never offers an approval while its exact action or scope is hidden.
4. Choice, multi-select, free-text, and multi-question form answers use the request schema supplied by the adapter. Pulau preserves draft answers during navigation and sends the completed response to the matching request identity.
5. Pulau reports success only after adapter acknowledgement. After an uncertain send, reconciliation checks the same request identity. Failed, stale, disconnected, withdrawn, and ambiguous requests never show false success or trigger a blind retry.
6. Deferring, dismissing, or closing a request view never approves, denies, or answers it. The request remains reachable in Session Center.
7. Two concurrent requests remain distinct and independently actionable in Session Center. The current island request is never replaced by a new one; FIFO advances after resolution or `Later`, while deferred requests remain manual-only. Answering one never clears another.
8. Approval shows the exact action and scope, offers explicit `Deny` and `Approve once`, and never preselects approval.
9. For Pi, `Pause` is unavailable in the verified interfaces and must not appear. `Stop` may appear only after the companion bridge confirms a live run and can call Pi's graceful abort; it must target Pi, not the terminal app or shell.
10. Keyboard and VoiceOver users can inspect, answer, approve/deny, defer, and open a session. Passive expansion does not steal keyboard focus; VoiceOver announces each new request. Opening a request by keyboard starts focus on its heading/content. `Deny` and `Approve once` are never default buttons; Escape does not approve or deny. Text remains usable at accessibility text sizes, with full details available in Session Center.
11. Pulau writes no prompt, command, answer, or draft content to disk or logs. Pi may persist tool results in its own transcript.
12. Existing Codex/GLM quota UI, quota alerts, and ordinary notifications continue to behave as before.
13. If an agent withdraws a request, Pulau marks it withdrawn, disables its actions, and never sends the saved draft.
14. If a response outcome is unknown, Pulau shows that state instead of an indefinite spinner, retains the request, and does not resubmit without reconciliation.

## Risks and decisions for product review

- **Bridge proof:** validate a companion Pi extension's local IPC, stable request IDs, reconnect snapshot, correlated answer, acknowledgement, and withdrawal before committing to actionable question/approval UI.
- **Approval scope:** the MVP shows only explicit extension-routed approval requests and consumes a one-time approval only for the exact matching tool call. It does not force the agent to request approval before unrelated tools. A future global tool policy needs separate product/security review.
- **Rex focus:** disabled unless the user independently enables Remote Control. Pulau does not change Rex settings.

## Handoff boundary

GLM 5.3 Flash High reviewed this PRD; its blocker and important findings were addressed before the feasibility pass. The user approved implementation of this MVP. Global Pi settings registration and enabling Rex Remote Control are explicitly excluded and require separate permission.
