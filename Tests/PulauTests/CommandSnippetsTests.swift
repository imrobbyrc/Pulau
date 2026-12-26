import Foundation
import Testing
@testable import Pulau

@Suite("CommandSnippetsTests")
@MainActor
struct CommandSnippetsTests {
    private func freshDefaults() -> UserDefaults {
        let suite = "pulau.tests.commands.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return defaults
    }

    private func makeTempDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("pulau-commands-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func makeNonExistentTempDirectory() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("pulau-commands-missing-\(UUID().uuidString)", isDirectory: true)
    }

    // MARK: - CommandTemplate

    @Test func extractParamsPreservesOrderDefaultsDeduplicationAndIgnoresEmpty() {
        let command = """
        sudo cscli decisions add --ip {{ ip }} -d {{duration|4h}} -r "{{reason|manual}}" --again {{ip|127.0.0.1}} --dup {{duration|24h}} --empty {{}} --spaces {{   }} --blank-name {{ |ignored}}
        """

        let params = CommandTemplate.extractParams(from: command)

        #expect(params == [
            CommandParam(name: "ip", defaultValue: "127.0.0.1"),
            CommandParam(name: "duration", defaultValue: "4h"),
            CommandParam(name: "reason", defaultValue: "manual"),
        ])
    }

    @Test func renderHandlesDefaultFallbackOverridePartialOverrideAndUnfilledPlaceholder() {
        let template = #"sudo cscli decisions add --ip {{ip}} -d {{duration|4h}} -r "{{reason|manual}}""#

        // Defaults fill in when available; unfilled placeholder without default stays intact.
        let defaultOnly = CommandTemplate.render(template, values: [:])
        #expect(defaultOnly == #"sudo cscli decisions add --ip {{ip}} -d 4h -r "manual""#)

        // Full override replaces defaults and required params.
        let fullOverride = CommandTemplate.render(
            template,
            values: ["ip": "203.0.113.42", "duration": "24h", "reason": "ssh brute force"]
        )
        #expect(fullOverride == #"sudo cscli decisions add --ip 203.0.113.42 -d 24h -r "ssh brute force""#)

        // Empty string falls back to default (or keeps original token if no default).
        let partialOverride = CommandTemplate.render(
            template,
            values: ["ip": "", "duration": "", "reason": "rate limit"]
        )
        #expect(partialOverride == #"sudo cscli decisions add --ip {{ip}} -d 4h -r "rate limit""#)
    }

    @Test func segmentsSplitsAlternatingLiteralsAndParamsCleanly() {
        let command = "sudo tail -n {{lines|80}} -f {{path}} --raw {{}}"
        let segments = CommandTemplate.segments(in: command)

        #expect(segments == [
            .literal("sudo tail -n "),
            .param(CommandParam(name: "lines", defaultValue: "80")),
            .literal(" -f "),
            .param(CommandParam(name: "path", defaultValue: "")),
            .literal(" --raw {{}}"),
        ])

        #expect(CommandTemplate.segments(in: "plain command") == [.literal("plain command")])
        #expect(CommandTemplate.segments(in: "") == [])
    }

    // MARK: - CommandMarkdownCodec

    @Test func codecRoundTripsSingleLineMultiLineMetadataAndHandlesMissingHeader() {
        let rawMarkdown = """
        ## Check nginx config
        note: Validate syntax before reload
        pin: true
          `sudo nginx -t`

        ## Restart stack script
        ```bash
        # comment inside fence should not become heading
        sudo nginx -t
        sudo systemctl reload nginx
        ```
        note: Safe reload flow
        pinned: true

        ## Empty section ignored
        note: No command here

        ## Inline with backticks
        ```sh
        echo `hostname`
        ```
        """

        let fileURL = URL(fileURLWithPath: "/tmp/my-web-ops.md")
        let parsed = CommandMarkdownCodec.parse(
            markdown: rawMarkdown,
            slug: "my-web-ops",
            fileURL: fileURL
        )

        // Missing `# Heading` falls back to humanized slug.
        #expect(parsed.name == "My Web Ops")
        #expect(parsed.slug == "my-web-ops")
        #expect(parsed.snippets.count == 3)

        #expect(parsed.snippets[0].title == "Check nginx config")
        #expect(parsed.snippets[0].command == "sudo nginx -t")
        #expect(parsed.snippets[0].note == "Validate syntax before reload")
        #expect(parsed.snippets[0].isPinned == true)

        #expect(parsed.snippets[1].title == "Restart stack script")
        #expect(
            parsed.snippets[1].command == """
            # comment inside fence should not become heading
            sudo nginx -t
            sudo systemctl reload nginx
            """
        )
        #expect(parsed.snippets[1].note == "Safe reload flow")
        #expect(parsed.snippets[1].isPinned == true)

        #expect(parsed.snippets[2].title == "Inline with backticks")
        #expect(parsed.snippets[2].command == "echo `hostname`")
        #expect(parsed.snippets[2].note == nil)
        #expect(parsed.snippets[2].isPinned == false)

        // Round-trip serialize -> parse preserves every field and deterministic IDs.
        let serialized = CommandMarkdownCodec.serialize(
            toolName: parsed.name,
            snippets: parsed.snippets
        )
        #expect(serialized.hasPrefix("# My Web Ops\n"))
        #expect(serialized.contains("`sudo nginx -t`"))
        #expect(serialized.contains("```sh\n# comment inside fence"))
        #expect(serialized.contains("```sh\necho `hostname`\n```"))

        let reparsed = CommandMarkdownCodec.parse(
            markdown: serialized,
            slug: parsed.slug,
            fileURL: fileURL
        )
        #expect(reparsed == parsed)
    }

    @Test func codecSlugNormalizesAndDisambiguatesDuplicateTitles() {
        #expect(CommandMarkdownCodec.slug(for: "CrowdSec") == "crowdsec")
        #expect(CommandMarkdownCodec.slug(for: "  Docker / Compose!! 2 ") == "docker-compose-2")
        #expect(CommandMarkdownCodec.slug(for: "   ---   ") == "commands")

        let duplicateMarkdown = """
        # Logs

        ## Tail log
        `tail -f /var/log/a.log`

        ## Tail log
        `tail -f /var/log/b.log`
        """

        let parsed = CommandMarkdownCodec.parse(
            markdown: duplicateMarkdown,
            slug: "logs",
            fileURL: URL(fileURLWithPath: "/tmp/logs.md")
        )
        #expect(parsed.snippets.count == 2)
        #expect(parsed.snippets[0].id != parsed.snippets[1].id)
        #expect(parsed.snippets[0].id == "logs::tail-log")
        #expect(parsed.snippets[1].id == "logs::tail-log#2")
    }

    // MARK: - CommandSnippetsStore

    @Test func isEnabledDefaultsToTrueAndPersistsAcrossInstances() {
        let defaults = freshDefaults()
        let missingDir = makeNonExistentTempDirectory()

        let store = CommandSnippetsStore(
            directoryURL: missingDir,
            defaults: defaults,
            pasteboardWriter: { _ in },
            autoWatch: false
        )

        #expect(store.isEnabled)
        #expect(defaults.object(forKey: CommandSnippetsStore.enabledKey) as? Bool == true)
        // Must not silently create directory on init.
        #expect(!FileManager.default.fileExists(atPath: missingDir.path))
        #expect(store.tools.isEmpty)
        #expect(store.lastError == nil)

        store.isEnabled = false
        #expect(defaults.bool(forKey: CommandSnippetsStore.enabledKey) == false)

        let reloaded = CommandSnippetsStore(
            directoryURL: missingDir,
            defaults: defaults,
            pasteboardWriter: { _ in },
            autoWatch: false
        )
        #expect(reloaded.isEnabled == false)
    }

    @Test func crudMutationsUpdateSameToolMoveAcrossToolsTogglePinAndDelete() throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = CommandSnippetsStore(
            directoryURL: dir,
            defaults: freshDefaults(),
            pasteboardWriter: { _ in },
            autoWatch: false
        )

        let added = try #require(
            store.addSnippet(
                toolName: "CrowdSec",
                title: "Ban IP",
                command: "sudo cscli decisions add --ip {{ip}}",
                note: "Manual ban",
                isPinned: false
            )
        )
        #expect(store.totalCount == 1)
        #expect(added.tool == "CrowdSec")
        #expect(added.toolSlug == "crowdsec")
        #expect(added.hasParams)
        #expect(added.params == [CommandParam(name: "ip")])

        // Toggle pin
        store.togglePin(added)
        let pinned = try #require(store.allSnippets.first)
        #expect(pinned.isPinned == true)

        // Update within same tool
        let updatedSameTool = try #require(
            store.updateSnippet(
                pinned,
                toolName: "CrowdSec",
                title: "Ban IP Temporarily",
                command: "sudo cscli decisions add --ip {{ip}} -d {{duration|4h}}",
                note: "Updated note",
                isPinned: true
            )
        )
        #expect(store.tools.count == 1)
        #expect(updatedSameTool.title == "Ban IP Temporarily")
        #expect(updatedSameTool.note == "Updated note")
        #expect(updatedSameTool.params.map(\.name) == ["ip", "duration"])

        // Move to a different tool
        let moved = try #require(
            store.updateSnippet(
                updatedSameTool,
                toolName: "Firewall",
                title: "Block IP",
                command: "sudo ufw deny from {{ip}}",
                note: "UFW block",
                isPinned: false
            )
        )
        #expect(moved.tool == "Firewall")
        #expect(moved.toolSlug == "firewall")
        #expect(store.tools.map(\.slug) == ["firewall"])
        #expect(store.toolFile(for: "crowdsec") == nil)

        // Add second snippet to same tool, then delete first snippet and finally delete tool
        let second = try #require(
            store.addSnippet(
                toolName: "Firewall",
                title: "Status",
                command: "sudo ufw status"
            )
        )
        #expect(store.totalCount == 2)

        store.deleteSnippet(moved)
        #expect(store.allSnippets.map(\.id) == [second.id])

        store.deleteTool(slug: "firewall")
        #expect(store.tools.isEmpty)
        #expect(store.allSnippets.isEmpty)
    }

    @Test func searchToolFilterPinnedAndMRUSorting() throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        var copiedTexts: [String] = []
        let store = CommandSnippetsStore(
            directoryURL: dir,
            defaults: freshDefaults(),
            pasteboardWriter: { copiedTexts.append($0) },
            autoWatch: false
        )

        let alpha = try #require(
            store.addSnippet(
                toolName: "CrowdSec",
                title: "List decisions",
                command: "sudo cscli decisions list"
            )
        )
        let ban = try #require(
            store.addSnippet(
                toolName: "CrowdSec",
                title: "Ban IP sementara",
                command: "sudo cscli decisions add --ip {{ip}}"
            )
        )
        let nginxTest = try #require(
            store.addSnippet(
                toolName: "Nginx",
                title: "Test config",
                command: "sudo nginx -t",
                isPinned: true
            )
        )

        // Default order: pinned first, then alphabetical by tool name / file order.
        #expect(store.filteredSnippets.map(\.id) == [nginxTest.id, alpha.id, ban.id])

        // Copying `ban` promotes it above `alpha` via MRU, while staying below pinned `nginxTest`.
        let rendered = store.copy(ban, renderedCommand: "sudo cscli decisions add --ip 1.2.3.4")
        #expect(rendered == "sudo cscli decisions add --ip 1.2.3.4")
        #expect(copiedTexts == ["sudo cscli decisions add --ip 1.2.3.4"])
        #expect(store.lastCopiedSnippetID == ban.id)
        #expect(store.filteredSnippets.map(\.id) == [nginxTest.id, ban.id, alpha.id])

        // Multi-word cross-tool search matches across tool + title.
        store.query = "crowd ban"
        #expect(store.filteredSnippets.map(\.id) == [ban.id])

        // Tool slug filtering isolates a single tool.
        store.query = ""
        store.selectedToolSlug = "nginx"
        #expect(store.filteredSnippets.map(\.id) == [nginxTest.id])
    }

    @Test func loadStarterPackCreatesSixFilesAndIsNonDestructive() throws {
        let dir = makeNonExistentTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = CommandSnippetsStore(
            directoryURL: dir,
            defaults: freshDefaults(),
            pasteboardWriter: { _ in },
            autoWatch: false
        )

        let firstCount = store.loadStarterPack()
        #expect(firstCount == 6)
        #expect(store.tools.count == 6)
        #expect(Set(store.tools.map(\.slug)) == Set(["crowdsec", "nginx", "caddy", "logs", "crontab", "python"]))
        #expect(store.totalCount >= 24)

        // Customize crowdsec.md on disk and verify re-loading starter pack does not overwrite it.
        let crowdsecURL = dir.appendingPathComponent("crowdsec.md")
        let customContent = "# CrowdSec\n\n## Custom Command\n`cscli version`\n"
        try customContent.write(to: crowdsecURL, atomically: true, encoding: .utf8)

        let secondCount = store.loadStarterPack()
        #expect(secondCount == 0)

        let crowdsecTool = try #require(store.toolFile(for: "crowdsec"))
        #expect(crowdsecTool.snippets.count == 1)
        #expect(crowdsecTool.snippets[0].title == "Custom Command")
        #expect(crowdsecTool.snippets[0].command == "cscli version")
    }

    @Test func remembersAndRecallsSessionParamValues() throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = CommandSnippetsStore(
            directoryURL: dir,
            defaults: freshDefaults(),
            pasteboardWriter: { _ in },
            autoWatch: false
        )

        #expect(store.savedParamValues(for: "crowdsec::ban-ip").isEmpty)

        store.rememberParamValues(["ip": "198.51.100.7", "duration": "12h"], for: "crowdsec::ban-ip")
        #expect(
            store.savedParamValues(for: "crowdsec::ban-ip") == [
                "ip": "198.51.100.7",
                "duration": "12h",
            ]
        )
    }
}
