# Plan 001: Enforce hardware biometry gate on the Bitwarden master-password Keychain item

> **Executor instructions**: Follow this plan step by step. Run every
> verification command and confirm the expected result before moving to the
> next step. If anything in the "STOP conditions" section occurs, stop and
> report — do not improvise. When done, update the status row for this plan
> in `plans/README.md` — unless a reviewer dispatched you and told you they
> maintain the index.
>
> **Drift check (run first)**: `git diff --stat c999e0d..HEAD -- Sources/Pulau/Plugins/Bitwarden/ Sources/Pulau/Settings/VaultSettingsPane.swift`
> If any in-scope file changed since this plan was written, compare the
> "Current state" excerpts against the live code before proceeding; on a
> mismatch, treat it as a STOP condition.

## Status

- **Priority**: P1
- **Effort**: S–M
- **Risk**: LOW–MED
- **Depends on**: none
- **Category**: security
- **Planned at**: commit `c999e0d`, 2026-12-28

## Why this matters

Pulau stores the Bitwarden master password in the login Keychain so Touch ID
can release it for unlock ("re-locks skip typing"). Today the item is saved
with `kSecAttrAccessibleWhenUnlockedThisDeviceOnly` but **no**
`kSecAttrAccessControl`. The Touch ID gate is therefore procedural only —
`loadMasterPassword()` is called after `BitwardenBiometry.authenticate`
succeeds, but any other process running as the same user can read the item
directly with `SecItemCopyMatching`. Adding a biometry-backed
`SecAccessControl` makes the hardware enforce the gate at the Keychain layer:
the item cannot be read without a fresh biometric (or passcode) auth, and it
is invalidated when the enrolled biometry set changes.

## Current state

- `Sources/Pulau/Plugins/Bitwarden/BitwardenSessionKeychain.swift` — Keychain
  CRUD for the CLI session key and the master password. The master password
  save (lines 50–67) is the target:

```swift
/// Saves the master password so Touch ID can later release it. The item is
/// device-only and readable only while the Mac is unlocked.
func saveMasterPassword(_ password: String) throws {
    let query: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: service,
        kSecAttrAccount as String: masterAccount,
    ]
    SecItemDelete(query as CFDictionary)
    var item = query
    item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
    item[kSecValueData as String] = Data(password.utf8)
    let status = SecItemAdd(item as CFDictionary, nil)
    guard status == errSecSuccess else { throw BitwardenKeychainError.status(status) }
}
```

  The doc comment ("readable only while the Mac is unlocked") overstates the
  guarantee — that is exactly what this plan fixes.
- `Sources/Pulau/Plugins/Bitwarden/BitwardenBiometry.swift:16` —
  `static func authenticate(reason: String) async throws` wraps LocalAuthentication.
  `saveMasterPassword` is only reachable after this succeeds, so biometry is
  enrolled whenever the save path runs.
- `Sources/Pulau/Settings/VaultSettingsPane.swift:82-83` — settings copy that
  must stay honest after the fix:

```swift
"Stores the master password in a device-only Keychain item, released only after Touch ID succeeds, so re-locks skip typing."
```

- Repo conventions: Swift 6 strict concurrency, `@MainActor` stores, XCTest +
  Swift Testing in `Tests/PulauTests/` (see `BitwardenVaultTests.swift` for the
  existing suite touching real Keychain/pasteboard — tests run unsandboxed).
  Match its structure for new tests.

## Commands you will need

| Purpose | Command | Expected on success |
|---------|---------|---------------------|
| Build    | `swift build` | exit 0, no warnings |
| Tests    | `swift test --filter BitwardenVaultTests` | all pass, incl. new test |
| Full suite | `swift test` | exit 0 |

## Scope

**In scope** (the only files you should modify):
- `Sources/Pulau/Plugins/Bitwarden/BitwardenSessionKeychain.swift`
- `Sources/Pulau/Settings/VaultSettingsPane.swift` (one copy string)
- `Tests/PulauTests/BitwardenVaultTests.swift` (new test)

**Out of scope** (do NOT touch, even though they look related):
- `Sources/Pulau/Plugins/Agents/` keychain code (Codex/Z.ai) — separate debt, tracked in plans/007 idea list, not this plan.
- The session-key item (`deleteSessionKey` etc.) — it must stay readable without biometry by design.
- Any vault UI beyond the one copy string.

## Git workflow

- Branch: `advisor/001-keychain-biometry`
- Commit style: conventional commits, e.g. `fix(vault): require biometry to read master password keychain item`
- Do NOT push or open a PR unless the operator instructed it.

## Steps

### Step 1: Add biometry access control to `saveMasterPassword`

In `Sources/Pulau/Plugins/Bitwarden/BitwardenSessionKeychain.swift`, replace the
`kSecAttrAccessible` line with a `SecAccessControl`:

```swift
var item = query
let access = SecAccessControlCreateWithFlags(
    kCFAllocatorDefault,
    kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
    .biometryCurrentSet,
    nil
)
item[kSecAttrAccessControl as String] = access
item[kSecValueData as String] = Data(password.utf8)
```

Notes:
- **Remove** the `item[kSecAttrAccessible ...]` assignment — when
  `kSecAttrAccessControl` is present it carries the accessibility itself; keeping
  both is undefined-behavior territory.
- `.biometryCurrentSet` invalidates the item when fingerprints change — that is
  intentional. After a biometry-set change, `loadMasterPassword()` fails and the
  vault falls back to manual password setup; this is the security trade-off, keep
  it (do not switch to `.userPresence`, which allows passcode fallback and weakens
  the gate).
- Update the doc comment above the function to say the gate is enforced by the
  Secure Enclave, and that changing enrolled biometry invalidates the item.

**Verify**: `swift build` → exit 0.

### Step 2: Upgrade the existing stored item

Items saved by previous versions lack access control. Add to
`BitwardenSessionKeychain`:

1. `func needsMasterPasswordAccessControlUpgrade() -> Bool` — query
   `kSecReturnAttributes: true` for `masterAccount`; return `true` only when
   `status == errSecSuccess` **and** the returned attributes do not contain
   `kSecAttrAccessControl`.
2. In `BitwardenVaultStore`'s init (locate it — the store that owns
   `BitwardenSessionKeychain`), call: if biometry is enrolled **and**
   `needsMasterPasswordAccessControlUpgrade()`, read the raw password with
   `loadMasterPassword()` (safe: the legacy item has no access control, so this
   triggers no auth prompt) and immediately re-save via `saveMasterPassword(_)`
   inside a `do/catch` that silently ignores failure (worst case: item stays
   legacy until the next successful unlock re-saves it).

**Verify**: `swift build` → exit 0.

### Step 3: Fix the settings copy

`Sources/Pulau/Settings/VaultSettingsPane.swift:83` — replace the string with
one that states the hardware enforcement and the biometry-change trade-off,
e.g.:

"Stores the master password in a Keychain item the Secure Enclave only releases after Touch ID succeeds, so re-locks skip typing. Changing enrolled fingerprints requires setting it up again."

**Verify**: `swift build` → exit 0.

## Test plan

Add to `Tests/PulauTests/BitwardenVaultTests.swift` (model after its existing
keychain tests):

- `testMasterPasswordItemCarriesBiometricAccessControl` — save a master
  password, then query attributes (`kSecReturnAttributes: true`); assert the
  attributes dictionary contains a `kSecAttrAccessControl` entry. Do **not**
  assert read-back of the data — reading a biometry-gated item triggers a
  LocalAuthentication prompt or `errSecAuthFailed` in a test context.
- Keep one session-key round-trip test green (it must remain ungated).

Verification: `swift test --filter BitwardenVaultTests` → all pass.

## Done criteria

- [ ] `swift build` exits 0 with no warnings
- [ ] `swift test` exits 0; the new access-control test exists and passes
- [ ] `grep -n "kSecAttrAccessibleWhenUnlockedThisDeviceOnly" Sources/Pulau/Plugins/Bitwarden/BitwardenSessionKeychain.swift` shows it only inside the `SecAccessControlCreateWithFlags` call (no bare `kSecAttrAccessible` assignment for the master item)
- [ ] No files outside the in-scope list are modified (`git status`)
- [ ] `plans/README.md` status row updated

## STOP conditions

Stop and report back (do not improvise) if:

- `saveMasterPassword` in the live file no longer matches the excerpt (drift).
- `SecItemAdd` with access control fails at runtime in a way the existing
  error handling surfaces to users repeatedly (e.g. `errSecParam` on this
  macOS version) — report the OSStatus.
- The migration would require reading the master password while biometry is
  NOT enrolled (the guard must prevent that).

## Maintenance notes

- If Pulau ever syncs this item across devices, `.biometryCurrentSet` is
  device-only and will invalidate on the new Mac — re-setup is expected.
- Reviewer: confirm the session-key item did NOT gain access control.
- Follow-up deferred: the duplicated Keychain CRUD across
  `ZAIUsageProvider.swift`/`CodexTokenKeychain.swift` (plan 007 candidate).
