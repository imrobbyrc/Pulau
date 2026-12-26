import AppKit
import Combine
import Foundation

/// Island-side state machine for the Bitwarden vault page. Owns the CLI
/// session key (Keychain-backed), the decrypted-in-memory item cache, the
/// search query, copy-to-clipboard with auto-clear, and the auto-lock timer.
/// Passwords are never stored on disk and never rendered — only copied.
@MainActor
final class BitwardenVaultStore: ObservableObject {
    enum Phase: Equatable {
        case disabled
        case checking
        case cliMissing
        case loggedOut
        case locked
        case unlocking
        case loading
        case ready
        case failed(String)
    }

    enum Field: String, CaseIterable {
        case username, password, totp, uri
    }

    struct CopyFeedback: Equatable {
        let itemID: String
        let field: Field
        let at: Date
    }

    @Published private(set) var phase: Phase = .disabled
    @Published private(set) var items: [BitwardenVaultItem] = []
    @Published private(set) var email: String?
    @Published private(set) var lastCopy: CopyFeedback?
    @Published private(set) var unlockMessage: String?
    @Published var query = "" {
        didSet { touchActivity() }
    }
    @Published var isEnabled: Bool {
        didSet {
            defaults.set(isEnabled, forKey: Self.enabledKey)
            if isEnabled {
                refresh()
            } else {
                operationGeneration += 1
                phase = .disabled
                resetSession()
            }
        }
    }
    /// Minutes of inactivity before the vault re-locks; 0 keeps the session
    /// until Pulau quits or the user locks manually.
    @Published var autoLockMinutes: Int {
        didSet {
            defaults.set(autoLockMinutes, forKey: Self.autoLockKey)
            scheduleAutoLock()
        }
    }
    /// Seconds before the copied value is scrubbed from the clipboard;
    /// 0 keeps it until the user copies something else.
    @Published var clipboardClearSeconds: Int {
        didSet { defaults.set(clipboardClearSeconds, forKey: Self.clipboardKey) }
    }
    /// When enabled, a successful master-password unlock also stores that
    /// password in a device-only Keychain item so later unlocks only need
    /// Touch ID (Pulau requires a successful biometric check before reading it).
    @Published var isTouchIDEnabled: Bool {
        didSet {
            defaults.set(isTouchIDEnabled, forKey: Self.touchIDKey)
            if !isTouchIDEnabled {
                try? keychain.deleteMasterPassword()
            }
            refreshStoredMasterPasswordFlag()
        }
    }

    static let enabledKey = "islandBitwardenEnabled"
    static let autoLockKey = "islandBitwardenAutoLockMinutes"
    static let clipboardKey = "islandBitwardenClipboardClearSeconds"
    static let touchIDKey = "islandBitwardenTouchID"
    /// Cached items older than this are re-fetched when the page opens.
    static let itemsStaleness: TimeInterval = 5 * 60
    static let autoLockOptions = [5, 10, 30, 0]
    static let clipboardClearOptions = [15, 30, 60, 0]

    private let keychain = BitwardenSessionKeychain()
    private let defaults: UserDefaults
    private var sessionKey: String?
    private var operationGeneration = 0
    private var itemsLoadedAt: Date?
    private var clipboardClearTask: Task<Void, Never>?
    private var autoLockTask: Task<Void, Never>?
    private var lastActivity = Date.now

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if defaults.object(forKey: Self.enabledKey) == nil {
            defaults.set(false, forKey: Self.enabledKey)
        }
        isEnabled = defaults.bool(forKey: Self.enabledKey)
        let storedAutoLock = defaults.object(forKey: Self.autoLockKey) as? Int
        autoLockMinutes = Self.autoLockOptions.contains(storedAutoLock ?? -1) ? storedAutoLock! : 10
        let storedClear = defaults.object(forKey: Self.clipboardKey) as? Int
        clipboardClearSeconds = Self.clipboardClearOptions.contains(storedClear ?? -1) ? storedClear! : 30
        isTouchIDEnabled = defaults.bool(forKey: Self.touchIDKey)
        refreshStoredMasterPasswordFlag()
        if isEnabled {
            refresh()
        } else {
            phase = .disabled
        }
    }

    isolated deinit {
        clipboardClearTask?.cancel()
        autoLockTask?.cancel()
    }

    // MARK: - Lifecycle

    /// The vault page became visible: refresh status, reload stale items, and
    /// restart the auto-lock countdown.
    func beginUse() {
        refreshStoredMasterPasswordFlag()
        touchActivity()
        switch phase {
        case .ready:
            if let loadedAt = itemsLoadedAt, Date().timeIntervalSince(loadedAt) >= Self.itemsStaleness {
                loadItems()
            }
        case .disabled, .checking, .unlocking, .loading:
            break
        default:
            refresh()
        }
        scheduleAutoLock()
    }

    func refresh() {
        guard isEnabled else { return }
        operationGeneration += 1
        let generation = operationGeneration
        phase = .checking
        Task { [weak self] in
            guard let self else { return }
            guard generation == self.operationGeneration, self.isEnabled else { return }
            guard let executable = BitwardenCLI.locateExecutable() else {
                self.phase = .cliMissing
                return
            }
            do {
                let status = try await BitwardenCLI.status(executable: executable)
                guard generation == self.operationGeneration, self.isEnabled else { return }
                self.email = status.email
                switch status.state {
                case .loggedOut:
                    self.phase = .loggedOut
                case .locked:
                    self.phase = .locked
                case .unlocked:
                    // The CLI being unlocked does not give Pulau a session key;
                    // an unlock is still required once per Keychain entry.
                    let stored = try self.keychain.load()
                    if let stored {
                        self.sessionKey = stored
                        self.loadItems()
                    } else {
                        self.phase = .locked
                    }
                }
            } catch let error as BitwardenCLI.CLIError {
                guard generation == self.operationGeneration, self.isEnabled else { return }
                self.phase = .failed(Self.message(for: error))
            } catch {
                guard generation == self.operationGeneration, self.isEnabled else { return }
                self.phase = .failed(error.localizedDescription)
            }
        }
    }

    @Published private(set) var hasStoredMasterPassword = false
    private func refreshStoredMasterPasswordFlag() {
        hasStoredMasterPassword = keychain.hasMasterPassword()
    }

    func unlock(withMasterPassword password: String) {
        guard isEnabled, !password.isEmpty else { return }
        guard let executable = BitwardenCLI.locateExecutable() else {
            phase = .cliMissing
            return
        }
        operationGeneration += 1
        let generation = operationGeneration
        phase = .unlocking
        unlockMessage = nil
        Task { [weak self] in
            guard let self else { return }
            guard generation == self.operationGeneration, self.isEnabled else { return }
            do {
                let key = try await BitwardenCLI.unlock(executable: executable, masterPassword: password)
                guard generation == self.operationGeneration, self.isEnabled else { return }
                self.sessionKey = key
                try self.keychain.save(key)
                if self.isTouchIDEnabled {
                    // Stored device-only so future unlocks can use Touch ID.
                    try? self.keychain.saveMasterPassword(password)
                    self.refreshStoredMasterPasswordFlag()
                }
                self.touchActivity()
                self.loadItems()
            } catch let error as BitwardenCLI.CLIError {
                guard generation == self.operationGeneration, self.isEnabled else { return }
                self.phase = .locked
                self.unlockMessage = Self.message(for: error)
            } catch {
                guard generation == self.operationGeneration, self.isEnabled else { return }
                self.phase = .locked
                self.unlockMessage = error.localizedDescription
            }
        }
    }

    /// Touch ID unlock: a successful biometric evaluation releases the stored
    /// master password, which is exchanged for a fresh CLI session key.
    func unlockWithTouchID() {
        guard isEnabled, isTouchIDEnabled, phase == .locked, hasStoredMasterPassword,
              BitwardenBiometry.isAvailable(),
              let executable = BitwardenCLI.locateExecutable() else { return }
        operationGeneration += 1
        let generation = operationGeneration
        phase = .unlocking
        unlockMessage = nil
        Task { [weak self] in
            guard let self else { return }
            guard generation == self.operationGeneration, self.isEnabled else { return }
            do {
                try await BitwardenBiometry.authenticate(reason: "Unlock the Bitwarden vault")
                guard generation == self.operationGeneration, self.isEnabled else { return }
                let password = try self.keychain.loadMasterPassword()
                let key = try await BitwardenCLI.unlock(executable: executable, masterPassword: password)
                guard generation == self.operationGeneration, self.isEnabled else { return }
                self.sessionKey = key
                try self.keychain.save(key)
                self.touchActivity()
                self.loadItems()
            } catch let error as BitwardenCLI.CLIError {
                guard generation == self.operationGeneration, self.isEnabled else { return }
                // The stored password may be stale (changed on Bitwarden's side);
                // drop it so the next typed unlock re-stores the fresh one.
                self.phase = .locked
                self.unlockMessage = Self.message(for: error)
                try? self.keychain.deleteMasterPassword()
                self.refreshStoredMasterPasswordFlag()
            } catch is BitwardenKeychainError {
                guard generation == self.operationGeneration, self.isEnabled else { return }
                // Nothing stored yet (or unreadable): the typed unlock completes
                // the setup on this machine.
                self.phase = .locked
                self.unlockMessage = "Touch ID unlock isn't set up yet. Unlock once with your master password first."
                self.refreshStoredMasterPasswordFlag()
            } catch {
                guard generation == self.operationGeneration, self.isEnabled else { return }
                self.phase = .locked
                self.unlockMessage = BitwardenBiometry.message(for: error)
                self.refreshStoredMasterPasswordFlag()
            }
        }
    }

    /// Whether the locked card can offer Touch ID right now: the toggle is on,
    /// a stored password exists, and biometry is usable.
    var canUseTouchID: Bool {
        isTouchIDEnabled && hasStoredMasterPassword && BitwardenBiometry.isAvailable()
    }

    func lock() {
        // The biometry-protected master password is kept on purpose: Touch ID
        // unlock after an auto-lock is the whole point. Only the CLI session
        // key is discarded.
        operationGeneration += 1
        sessionKey = nil
        items = []
        itemsLoadedAt = nil
        query = ""
        unlockMessage = nil
        try? keychain.deleteSessionKey()
        autoLockTask?.cancel()
        autoLockTask = nil
        phase = .locked
    }

    func syncVault() {
        guard isEnabled, phase == .ready, let executable = BitwardenCLI.locateExecutable(), let sessionKey else { return }
        operationGeneration += 1
        let generation = operationGeneration
        Task { [weak self] in
            guard let self else { return }
            guard generation == self.operationGeneration, self.isEnabled else { return }
            do {
                try await BitwardenCLI.sync(executable: executable, sessionKey: sessionKey)
                guard generation == self.operationGeneration, self.isEnabled else { return }
                self.loadItems()
            } catch {
                guard generation == self.operationGeneration, self.isEnabled else { return }
                self.phase = .failed(Self.message(for: error))
            }
        }
    }

    private func loadItems() {
        guard isEnabled, let executable = BitwardenCLI.locateExecutable(), let sessionKey else {
            if isEnabled { phase = .locked }
            return
        }
        operationGeneration += 1
        let generation = operationGeneration
        phase = .loading
        Task { [weak self] in
            guard let self else { return }
            guard generation == self.operationGeneration, self.isEnabled else { return }
            do {
                let items = try await BitwardenCLI.listItems(executable: executable, sessionKey: sessionKey)
                guard generation == self.operationGeneration, self.isEnabled else { return }
                self.items = Self.sorted(items)
                self.itemsLoadedAt = Date()
                self.phase = .ready
            } catch let error as BitwardenCLI.CLIError {
                guard generation == self.operationGeneration, self.isEnabled else { return }
                // A rejected session key means the vault locked underneath us.
                if case .failed = error {
                    self.sessionKey = nil
                    try? self.keychain.deleteSessionKey()
                    self.phase = .locked
                    self.unlockMessage = Self.message(for: error)
                } else {
                    self.phase = .failed(Self.message(for: error))
                }
            } catch {
                guard generation == self.operationGeneration, self.isEnabled else { return }
                self.phase = .failed(error.localizedDescription)
            }
        }
    }

    private func resetSession() {
        operationGeneration += 1
        sessionKey = nil
        items = []
        itemsLoadedAt = nil
        query = ""
        unlockMessage = nil
        try? keychain.delete()
        refreshStoredMasterPasswordFlag()
        autoLockTask?.cancel()
        autoLockTask = nil
    }

    // MARK: - Reading

    var filteredItems: [BitwardenVaultItem] {
        Self.filter(items, query: query)
    }

    /// Favorites first, then case-insensitive by name; the query matches name,
    /// username, and URI. Empty query returns the full sorted list.
    nonisolated static func filter(_ items: [BitwardenVaultItem], query: String) -> [BitwardenVaultItem] {
        let sorted = sorted(items)
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return sorted }
        return sorted.filter { item in
            let haystacks = [item.name, item.username, item.uri].compactMap { $0 }
            return haystacks.contains { $0.localizedCaseInsensitiveContains(trimmed) }
        }
    }

    nonisolated static func sorted(_ items: [BitwardenVaultItem]) -> [BitwardenVaultItem] {
        items.sorted { (lhs: BitwardenVaultItem, rhs: BitwardenVaultItem) -> Bool in
            if lhs.isFavorite != rhs.isFavorite { return lhs.isFavorite }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
    }

    /// The copyable value for a field; TOTP codes are generated locally from
    /// the stored seed at copy time so the value is always current.
    func value(for field: Field, of item: BitwardenVaultItem, at date: Date = Date()) -> String? {
        switch field {
        case .username: item.username
        case .password: item.password
        case .totp: item.totp.flatMap { TOTPGenerator.code(for: $0, at: date) }
        case .uri: item.uri
        }
    }

    // MARK: - Copying

    func copy(_ field: Field, of item: BitwardenVaultItem) {
        guard let value = value(for: field, of: item) else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(value, forType: .string)
        NSPasteboard.general.setData(Data(), forType: ClipboardConcealedTypes.concealedType)
        lastCopy = CopyFeedback(itemID: item.id, field: field, at: Date())
        touchActivity()
        clipboardClearTask?.cancel()
        guard clipboardClearSeconds > 0 else { return }
        let changeCount = NSPasteboard.general.changeCount
        clipboardClearTask = Task { [clipboardClearSeconds] in
            try? await Task.sleep(for: .seconds(clipboardClearSeconds))
            guard !Task.isCancelled else { return }
            PasteboardClearer.clearIfUnchanged(expectedChangeCount: changeCount, expectedValue: value)
        }
    }

    // MARK: - Auto-lock

    private func touchActivity() {
        lastActivity = Date.now
        scheduleAutoLock()
    }

    private func scheduleAutoLock() {
        autoLockTask?.cancel()
        autoLockTask = nil
        guard isEnabled, autoLockMinutes > 0, sessionKey != nil else { return }
        let deadline = autoLockMinutes
        autoLockTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(TimeInterval(deadline * 60)))
            guard !Task.isCancelled else { return }
            guard let self else { return }
            let idle = Date().timeIntervalSince(self.lastActivity)
            if idle >= TimeInterval(deadline * 60 - 1) {
                self.lock()
            } else {
                self.scheduleAutoLock()
            }
        }
    }

    // MARK: - Errors

    nonisolated static func message(for error: Error) -> String {
        if let cliError = error as? BitwardenCLI.CLIError {
            return message(for: cliError)
        }
        return error.localizedDescription
    }

    nonisolated static func message(for error: BitwardenCLI.CLIError) -> String {
        switch error {
        case .notInstalled:
            return "Bitwarden CLI could not be started."
        case .timedOut:
            return "Bitwarden CLI did not respond in time."
        case .invalidOutput:
            return "Bitwarden CLI returned an unexpected response."
        case .failed(_, let message):
            let lines = message
                .split(separator: "\n")
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
            if let last = lines.last, !last.hasPrefix("?") {
                return last
            }
            return "Bitwarden CLI reported an error."
        }
    }
}

/// Clears the clipboard only if the user has not copied something else since —
/// never destroys newer clipboard content.
enum PasteboardClearer {
    static func clearIfUnchanged(expectedChangeCount: Int, expectedValue: String) {
        let pasteboard = NSPasteboard.general
        guard pasteboard.changeCount == expectedChangeCount else { return }
        guard pasteboard.string(forType: .string) == expectedValue else { return }
        pasteboard.clearContents()
    }
}
