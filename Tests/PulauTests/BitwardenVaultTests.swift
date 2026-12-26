import AppKit
import Foundation
import Testing
@testable import Pulau

// MARK: - TOTP

@Suite struct TOTPGeneratorTests {
    private static let rfcSecret: TOTPGenerator.Configuration = {
        let bytes = Array("12345678901234567890".utf8)
        return TOTPGenerator.Configuration(secret: bytes, digits: 8, period: 30, algorithm: .SHA1)
    }()

    @Test func rfc6238Sha1Vectors() {
        // RFC 6238 appendix B (SHA1, 8 digits).
        #expect(TOTPGenerator.code(for: Self.rfcSecret, counter: 59 / 30) == "94287082")
        #expect(TOTPGenerator.code(for: Self.rfcSecret, counter: 1111111109 / 30) == "07081804")
        #expect(TOTPGenerator.code(for: Self.rfcSecret, counter: 1234567890 / 30) == "89005924")
    }

    @Test func codeFromDateAndCounter() throws {
        let configuration = TOTPGenerator.Configuration(
            secret: Array(Base32.decode("JBSWY3DPEHPK3PXP") ?? []),
            digits: 6, period: 30, algorithm: .SHA1
        )
        #expect(TOTPGenerator.code(for: configuration, counter: 0) == "282760")
        #expect(TOTPGenerator.code(for: configuration, counter: 12345678) == "265639")
        #expect(TOTPGenerator.code(for: configuration, at: Date(timeIntervalSince1970: 0)) == "282760")
    }

    @Test func parsesOTPAuthURI() throws {
        let configuration = TOTPGenerator.parse(
            "otpauth://totp/GitHub:robby?secret=JBSWY3DPEHPK3PXP&issuer=GitHub&period=30&digits=6&algorithm=SHA1"
        )
        #expect(configuration?.digits == 6)
        #expect(configuration?.period == 30)
        #expect(configuration?.algorithm == .SHA1)
        #expect(configuration?.secret == Base32.decode("JBSWY3DPEHPK3PXP"))
        #expect(TOTPGenerator.code(for: try #require(configuration), counter: 0) == "282760")
    }

    @Test func parsesLowercaseAlgorithmsInOTPAuthURI() throws {
        let sha256 = try #require(TOTPGenerator.parse(
            "otpauth://totp/Example:user?secret=JBSWY3DPEHPK3PXP&algorithm=sha256&digits=8&period=30"
        ))
        #expect(sha256.algorithm == .SHA256)
        #expect(sha256.digits == 8)

        let sha512 = try #require(TOTPGenerator.parse(
            "otpauth://totp/Example:user?secret=JBSWY3DPEHPK3PXP&algorithm=sha512&digits=6&period=30"
        ))
        #expect(sha512.algorithm == .SHA512)
        #expect(sha512.digits == 6)

        let mixed = try #require(TOTPGenerator.parse(
            "otpauth://totp/Example:user?secret=JBSWY3DPEHPK3PXP&algorithm=Sha256"
        ))
        #expect(mixed.algorithm == .SHA256)

        // Pre-1970 timestamps clamp to counter 0 rather than trapping on UInt64 conversion.
        #expect(TOTPGenerator.code(for: sha256, at: Date(timeIntervalSince1970: -60))
            == TOTPGenerator.code(for: sha256, counter: 0))
    }

    @Test func parsesRawBase32SeedWithCaseAndPadding() {
        let lower = TOTPGenerator.parse("jbswy3dpehpk3pxp")
        let padded = TOTPGenerator.parse("JBSWY3DP")
        #expect(lower?.secret == Base32.decode("JBSWY3DPEHPK3PXP"))
        #expect(padded != nil)
        #expect(TOTPGenerator.parse("not!valid") == nil)
        #expect(TOTPGenerator.parse("   ") == nil)
    }

    @Test func secondsRemainingWrapsWithPeriod() {
        let date = Date(timeIntervalSince1970: 61)
        #expect(TOTPGenerator.secondsRemaining(period: 30, at: date) == 29) // 61 % 30 = 1
        #expect(TOTPGenerator.secondsRemaining(period: 90, at: date) == 29) // 61 % 90 = 61
        #expect(TOTPGenerator.secondsRemaining(period: 60, at: date) == 59) // 61 % 60 = 1
    }
}

// MARK: - Base32

@Suite struct Base32Tests {
    @Test func decodesAlphabetAndTolerantForms() {
        #expect(Base32.decode("JBSWY3DPEHPK3PXP") == [72, 101, 108, 108, 111, 33, 222, 173, 190, 239])
        #expect(Base32.decode("JBSWY3DP") == [0x48, 0x65, 0x6C, 0x6C, 0x6F]) // "Hello"
        #expect(Base32.decode("jbsw y3dp==") == [0x48, 0x65, 0x6C, 0x6C, 0x6F])
        #expect(Base32.decode("1") == nil)
        #expect(Base32.decode("") == [])
    }
}

// MARK: - Vault mapping

@Suite struct BitwardenVaultMapperTests {
    private static let fixtureJSON = """
    [
      {"object":"itemDetails","id":"id-1","organizationId":null,"folderId":null,"type":1,"reprompt":0,
       "name":"GitHub","notes":null,"favorite":true,
       "login":{"uris":[{"match":null,"uri":"https://github.com","uriMatch":null}],
                "username":"robby@example.com","password":"s3cret","passwordRevisionDate":null,
                "totp":"otpauth://totp/GitHub:robby?secret=JBSWY3DPEHPK3PXP&issuer=GitHub&period=30&digits=6"},
       "collectionIds":null},
      {"id":"id-2","type":2,"name":"Private note","notes":"no login here"},
      {"id":"","type":1,"name":"Broken","login":{"username":"ghost"}},
      {"id":"id-3","type":1,"name":"API Token","favorite":false,
       "login":{"username":null,"password":null,"totp":"JBSWY3DPEHPK3PXP","uris":[]}}
    ]
    """

    @Test func mapsLoginCiphersAndSkipsNonLogins() throws {
        let items = try BitwardenVaultMapper.items(from: Data(Self.fixtureJSON.utf8))
        #expect(items.count == 2)
        let github = try #require(items.first(where: { $0.id == "id-1" }))
        #expect(github.name == "GitHub")
        #expect(github.username == "robby@example.com")
        #expect(github.password == "s3cret")
        #expect(github.isFavorite)
        #expect(github.uri == "https://github.com")
        #expect(github.totp?.digits == 6)
        let token = try #require(items.first(where: { $0.id == "id-3" }))
        #expect(token.username == nil)
        #expect(token.password == nil)
        #expect(token.uri == nil)
        #expect(token.totp != nil)
    }

    @Test func rejectsMalformedJSON() {
        #expect(throws: (any Error).self) {
            try BitwardenVaultMapper.items(from: Data("[]extra".utf8))
        }
    }

    @Test func parsesStatusStates() {
        let unlocked = BitwardenStatus.parse(Data(#"{"serverUrl":null,"email":"robby@example.com","status":"unlocked","userId":"u1"}"#.utf8))
        #expect(unlocked?.state == .unlocked)
        #expect(unlocked?.email == "robby@example.com")
        #expect(BitwardenStatus.parse(Data(#"{"status":"locked"}"#.utf8))?.state == .locked)
        #expect(BitwardenStatus.parse(Data(#"{"status":"loggedout"}"#.utf8))?.state == .loggedOut)
        #expect(BitwardenStatus.parse(Data(#"{"status":"somethingelse"}"#.utf8)) == nil)
        #expect(BitwardenStatus.parse(Data("[]".utf8)) == nil)
    }
}

// MARK: - Filtering and sorting

@Suite struct BitwardenVaultFilterTests {
    private func item(_ id: String, name: String, username: String? = nil, uri: String? = nil, favorite: Bool = false) -> BitwardenVaultItem {
        BitwardenVaultItem(id: id, name: name, username: username, password: "pw", totp: nil, uri: uri, isFavorite: favorite)
    }

    @Test func favoritesFirstThenAlphabetical() {
        let items = [
            item("1", name: "Zebra", username: "a"),
            item("2", name: "Apple", username: "b", favorite: true),
            item("3", name: "apple 2", username: "c"),
        ]
        let sorted = BitwardenVaultStore.sorted(items)
        #expect(sorted.map(\.name) == ["Apple", "apple 2", "Zebra"])
    }

    @Test func queryMatchesNameUsernameAndURICaseInsensitive() {
        let items = [
            item("1", name: "GitHub", username: "robby@me.com", uri: "https://github.com"),
            item("2", name: "Bank", username: "finance", uri: "https://bank.example"),
        ]
        #expect(BitwardenVaultStore.filter(items, query: "").count == 2)
        #expect(BitwardenVaultStore.filter(items, query: "  git  ").map(\.id) == ["1"])
        #expect(BitwardenVaultStore.filter(items, query: "FINANCE").map(\.id) == ["2"])
        #expect(BitwardenVaultStore.filter(items, query: "bank.example").map(\.id) == ["2"])
        #expect(BitwardenVaultStore.filter(items, query: "nomatch").isEmpty)
    }
}

// MARK: - Store defaults and copy behavior

@Suite @MainActor struct BitwardenVaultStoreTests {
    private func freshDefaults() -> UserDefaults {
        let suiteName = "bitwarden-tests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        return defaults
    }

    @Test func defaultsStartDisabledWithSaneTimings() {
        let defaults = freshDefaults()
        let store = BitwardenVaultStore(defaults: defaults)
        #expect(!store.isEnabled)
        #expect(store.phase == .disabled)
        #expect(store.autoLockMinutes == 10)
        #expect(store.clipboardClearSeconds == 30)
    }

    @Test func timingOptionsPersistAcrossInstances() {
        let defaults = freshDefaults()
        let store = BitwardenVaultStore(defaults: defaults)
        store.autoLockMinutes = 30
        store.clipboardClearSeconds = 60
        let reloaded = BitwardenVaultStore(defaults: defaults)
        #expect(reloaded.autoLockMinutes == 30)
        #expect(reloaded.clipboardClearSeconds == 60)
    }

    @Test func rejectsTimingsOutsideTheOptionSets() {
        let defaults = freshDefaults()
        defaults.set(7, forKey: BitwardenVaultStore.autoLockKey)
        defaults.set(45, forKey: BitwardenVaultStore.clipboardKey)
        let store = BitwardenVaultStore(defaults: defaults)
        #expect(store.autoLockMinutes == 10)
        #expect(store.clipboardClearSeconds == 30)
    }

    @Test func copyWritesPasteboardAndClearerOnlyTouchesUnchangedBoard() {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString("old", forType: .string)

        let store = BitwardenVaultStore(defaults: freshDefaults())
        let item = BitwardenVaultItem(
            id: "item-1", name: "GitHub", username: "robby", password: "s3cret",
            totp: nil, uri: "https://github.com", isFavorite: false
        )
        store.copy(.password, of: item)
        #expect(pasteboard.string(forType: .string) == "s3cret")
        #expect(store.lastCopy?.itemID == "item-1")
        #expect(store.lastCopy?.field == .password)

        // The clipboard auto-clear only scrubs Pulau's own copy.
        let changeCount = pasteboard.changeCount
        PasteboardClearer.clearIfUnchanged(expectedChangeCount: changeCount, expectedValue: "s3cret")
        #expect(pasteboard.string(forType: .string) == nil)

        pasteboard.clearContents()
        pasteboard.setString("fresh", forType: .string)
        PasteboardClearer.clearIfUnchanged(expectedChangeCount: pasteboard.changeCount - 1, expectedValue: "fresh")
        #expect(pasteboard.string(forType: .string) == "fresh")
    }

    @Test func totpFieldValueIsGeneratedAtCopyTime() {
        let store = BitwardenVaultStore(defaults: freshDefaults())
        let configuration = TOTPGenerator.Configuration(
            secret: Array(Base32.decode("JBSWY3DPEHPK3PXP") ?? []),
            digits: 6, period: 30, algorithm: .SHA1
        )
        let item = BitwardenVaultItem(
            id: "item-2", name: "GitLab", username: nil, password: nil,
            totp: configuration, uri: nil, isFavorite: false
        )
        let at = Date(timeIntervalSince1970: 0)
        #expect(store.value(for: .totp, of: item, at: at) == "282760")
        #expect(store.value(for: .password, of: item) == nil)
    }

    @Test func errorMessageTakesLastNonPromptLine() {
        let error = BitwardenCLI.CLIError.failed(exitCode: 1, message: "? Master password:\nIncorrect master password.")
        #expect(BitwardenVaultStore.message(for: error) == "Incorrect master password.")
        let onlyPrompt = BitwardenCLI.CLIError.failed(exitCode: 1, message: "? Master password:")
        #expect(BitwardenVaultStore.message(for: onlyPrompt) == "Bitwarden CLI reported an error.")
        #expect(BitwardenVaultStore.message(for: BitwardenCLI.CLIError.timedOut) == "Bitwarden CLI did not respond in time.")
    }
}

// MARK: - CLI locating

@Suite struct BitwardenCLILocatorTests {
    @Test func prefersExplicitCandidatesOverPath() throws {
        let existing = URL(fileURLWithPath: "/bin/ls").path
        let located = BitwardenCLI.locateExecutable(
            candidates: [existing],
            path: "/nonexistent:/usr/bin"
        )
        #expect(located == existing)
    }

    @Test func scansPATHWhenCandidatesMissing() throws {
        let tempDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("pulau-bw-locator-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDirectory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDirectory) }
        let fakeBinary = tempDirectory.appendingPathComponent("bw")
        try Data().write(to: fakeBinary)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fakeBinary.path)

        let located = BitwardenCLI.locateExecutable(
            candidates: ["/nonexistent/bw"],
            path: "/nonexistent:" + tempDirectory.path
        )
        #expect(located == fakeBinary.path)
    }

    @Test func returnsNilWhenNothingExists() {
        let located = BitwardenCLI.locateExecutable(
            candidates: ["/nonexistent/bw"],
            path: "/nonexistent"
        )
        #expect(located == nil)
    }
}
