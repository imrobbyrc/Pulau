import SwiftUI

/// Bitwarden CLI vault configuration, Touch ID unlock, and session security.
struct VaultSettingsPane: View {
    @ObservedObject var vault: BitwardenVaultStore

    var body: some View {
        Form {
            vaultSection
            securitySection
        }
        .formStyle(.grouped)
    }

    // MARK: - Sections

    private var vaultSection: some View {
        Section {
            Toggle(isOn: $vault.isEnabled) {
                SettingsRowLabel(
                    "Bitwarden vault",
                    "Swipe left on the expanded island to search logins and copy passwords, usernames, one-time codes, and URLs."
                )
            }

            LabeledContent("CLI status") {
                SettingsStatusIndicator(text: vaultStatusText, color: vaultStatusColor)
            }

            if vault.isEnabled, let email = vault.email, !email.isEmpty {
                LabeledContent("Account") {
                    Text(email)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
            }

            if vault.isEnabled {
                if vault.phase == .cliMissing {
                    HStack {
                        CopyFeedbackButton(text: "brew install bitwarden-cli", title: "Copy install command")
                        Text("Then run bw login once in Terminal.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } else if vault.phase == .loggedOut {
                    HStack {
                        CopyFeedbackButton(text: "bw login", title: "Copy login command")
                        Text("Sign in once in Terminal, then click Check Again.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                HStack {
                    Button("Check Again") {
                        vault.refresh()
                    }
                    .disabled(isVaultBusy)

                    if vault.phase == .ready {
                        Button("Sync Now") {
                            vault.syncVault()
                        }
                        Button("Lock Now") {
                            vault.lock()
                        }
                    }
                }
            }
        } header: {
            Text("Bitwarden Vault")
        } footer: {
            Text("Uses the Bitwarden CLI (bw). The vault page appears when you swipe left on the usage panel; swipe right to return.")
        }
    }

    private var securitySection: some View {
        Section {
            Toggle(isOn: $vault.isTouchIDEnabled) {
                SettingsRowLabel(
                    "Touch ID unlock",
                    "Stores the master password in a device-only Keychain item, released by Pulau only after Touch ID succeeds, so re-locks skip typing. Note: the biometry gate is enforced by Pulau, not the Secure Enclave — adding hardware-enforced access control requires a keychain-access-groups entitlement."
                )
            }
            .disabled(!vault.isEnabled || !BitwardenBiometry.isAvailable())

            if vault.isTouchIDEnabled && !BitwardenBiometry.isAvailable() {
                Text("Touch ID is not set up on this Mac; unlock will ask for the master password.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else if vault.isEnabled && vault.isTouchIDEnabled {
                LabeledContent("Master password") {
                    SettingsStatusIndicator(
                        text: vault.hasStoredMasterPassword ? "Stored in Keychain" : "Unlock once on the island to save",
                        color: vault.hasStoredMasterPassword ? .green : .secondary
                    )
                }
            }

            Picker("Auto-lock", selection: $vault.autoLockMinutes) {
                ForEach(BitwardenVaultStore.autoLockOptions, id: \.self) { minutes in
                    Text(minutes == 0 ? "When Pulau quits" : "\(minutes) minutes").tag(minutes)
                }
            }
            .disabled(!vault.isEnabled)

            Picker("Clear clipboard after", selection: $vault.clipboardClearSeconds) {
                ForEach(BitwardenVaultStore.clipboardClearOptions, id: \.self) { seconds in
                    Text(seconds == 0 ? "Never" : "\(seconds) seconds").tag(seconds)
                }
            }
            .disabled(!vault.isEnabled)
        } header: {
            Text("Security")
        } footer: {
            Text("Passwords are never shown, only copied. The CLI session key lives in your Keychain.")
        }
    }

    // MARK: - Helpers

    private var isVaultBusy: Bool {
        switch vault.phase {
        case .checking, .unlocking, .loading: true
        default: false
        }
    }

    private var vaultStatusText: String {
        switch vault.phase {
        case .disabled: "Off"
        case .checking: "Checking…"
        case .cliMissing: "CLI not installed"
        case .loggedOut: "CLI not signed in"
        case .locked: "Locked"
        case .unlocking: "Unlocking…"
        case .loading: "Loading…"
        case .ready: "Unlocked"
        case .failed(let message): message
        }
    }

    private var vaultStatusColor: Color {
        switch vault.phase {
        case .disabled: .secondary
        case .checking, .locked, .unlocking, .loading: .orange
        case .ready: .green
        case .cliMissing, .loggedOut, .failed: .red
        }
    }
}
