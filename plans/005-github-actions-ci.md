# Plan 005: Add GitHub Actions CI running the test suite on every push and PR

> **Executor instructions**: Follow this plan step by step. Run every
> verification command and confirm the expected result before moving to the
> next step. If anything in the "STOP conditions" section occurs, stop and
> report — do not improvise. When done, update the status row for this plan
> in `plans/README.md` — unless a reviewer dispatched you and told you they
> maintain the index.
>
> **Drift check (run first)**: `git diff --stat c999e0d..HEAD -- Package.swift Tests/`
> If Package.swift or the test target changed since this plan was written,
> re-check the "Current state" facts before proceeding.

## Status

- **Priority**: P2
- **Effort**: S
- **Risk**: LOW
- **Depends on**: none (do it early — every later plan benefits from CI)
- **Category**: dx
- **Planned at**: commit `c999e0d`, 2026-12-28

## Why this matters

The repo has no CI at all (no `.github/` directory): regressions like the two
recent island fixes are only caught by whoever remembers to run
`swift test` locally. The suite is fast (~2 min, 142 Swift Testing tests +
XCTest suites, all green at the planned-at commit) and has no special
hardware requirements, so a single GitHub Actions job on a macOS runner
catches regressions on every push and PR with near-zero maintenance.

## Current state

- `Package.swift` — SwiftPM only, no Xcode project file:

```swift
// swift-tools-version: 6.2
let package = Package(
    name: "Pulau",
    platforms: [.macOS(.v26)],
    targets: [
        .executableTarget(
            name: "Pulau",
            resources: [.copy("Resources/ProviderIcons"), .copy("Resources/PiBridge")]
        ),
        .testTarget(name: "PulauTests", dependencies: ["Pulau"]),
    ]
)
```

- Toolchain: tool-chain version 6.2 requires Xcode 26.x. Local dev uses Swift
  6.4.4 / Xcode 26. GitHub's `macos-26` hosted runner images ship an Xcode 26
  release; `macos-15` does not satisfy Swift 6.2 out of the box.
- Tests: `swift test` — XCTest + Swift Testing in one target
  (`Tests/PulauTests/`, 30 files). Tests bind localhost TCP, access
  NSPasteboard and LaunchServices — all fine on hosted runners.
- Repo: `github.com:imrobbyrc/Pulau.git`, default branch `main`.
- No lint tool is configured (no SwiftLint/SwiftFormat) — do not add one in
  this plan.

## Commands you will need

| Purpose | Command | Expected on success |
|---------|---------|---------------------|
| Validate YAML locally | `ruby -e "require 'yaml'; YAML.load_file('.github/workflows/ci.yml')"` (or `yamllint` if installed) | parses without error |
| The CI build/test (what the runner runs) | `swift test` | exit 0 locally before pushing |

## Scope

**In scope**:
- `.github/workflows/ci.yml` (create; `.github/workflows/` must be created too)

**Out of scope** (do NOT touch):
- Any workflow beyond `ci.yml` (no release/build-app workflow yet —
  `build-app.sh` signs with a local certificate and installs to /Applications;
  it cannot run on hosted runners).
- SwiftLint, caching tweaks, matrix builds, artifact uploads.

## Git workflow

- Branch: `advisor/005-ci`
- Commit style: `ci: run swift test on push and PR to main`
- Do NOT push or open a PR unless the operator instructed it.

## Steps

### Step 1: Create the workflow

Create `.github/workflows/ci.yml`:

```yaml
name: CI

on:
  push:
    branches: [main]
  pull_request:
    branches: [main]

jobs:
  test:
    runs-on: macos-26
    timeout-minutes: 30
    steps:
      - uses: actions/checkout@v4
      - name: Select Xcode 26
        run: sudo xcode-select -s /Applications/Xcode*.app/Contents/Developer
      - name: Run tests
        run: swift test
```

Notes:
- `swift test` resolves dependencies and builds the executable target too, so
  a single step covers build + tests. `swift build` as a separate step would
  only duplicate the compile.
- The globbing `xcode-select` line picks the runner's default Xcode 26. If
  the `macos-26` image ever stops satisfying `swift-tools-version: 6.2`, the
  fallback is `runs-on: macos-15` plus the `maxim-lobanov/setup-xcode@v1`
  action pinned to the latest 26.x — but only switch to that if Step 2's
  verification fails, never preemptively.

**Verify**: `ruby -e "require 'yaml'; YAML.load_file('.github/workflows/ci.yml')"` → parses (exit 0).

### Step 2: Confirm the suite passes locally on the exact command CI runs

Run `swift test` once more locally to prove the command CI will execute is
green from a clean state.

**Verify**: `swift test` → exit 0, all suites pass.

## Test plan

No code changes. CI itself is the verification: after this branch merges, the
first push to `main` must show a green "CI" run at
`https://github.com/imrobbyrc/Pulau/actions`. If the operator does not merge
immediately, note that the check only appears on the next push/PR.

## Done criteria

- [ ] `.github/workflows/ci.yml` exists and parses as valid YAML
- [ ] `swift test` exits 0 locally
- [ ] `git status` shows only the new workflow file (plus `plans/README.md`)
- [ ] `plans/README.md` status row updated

## STOP conditions

Stop and report back (do not improvise) if:

- `swift test` fails locally from a clean state (CI would just replicate the
  failure; report the failing suite instead of patching tests).
- The repo has gained an `.github/` directory with a different workflow since
  planning (reconcile rather than duplicate).
- You are tempted to add caching, matrices, or a second job — that is out of
  scope; report instead.

## Maintenance notes

- When SwiftLint (finding #8 follow-up) is adopted, extend this workflow with
  a lint step rather than adding a second workflow file.
- If tests ever need to distinguish CI (`ProcessInfo.environment["CI"]`),
  GitHub sets `CI=true` automatically — no configuration needed.
- The `macos-26` runner image is the only macOS-26-specific assumption; revisit
  when GitHub retires it.
