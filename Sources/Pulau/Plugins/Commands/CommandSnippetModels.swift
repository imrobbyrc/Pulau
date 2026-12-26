import Foundation

/// A single template placeholder parsed from a command snippet (`{{name}}` or `{{name|default}}`).
struct CommandParam: Equatable, Identifiable, Sendable {
    let name: String
    let defaultValue: String

    var id: String { name }

    init(name: String, defaultValue: String = "") {
        self.name = name
        self.defaultValue = defaultValue
    }
}

/// One visual segment of a command template, alternating between literal text and parameter tokens.
enum CommandSegment: Equatable, Sendable {
    case literal(String)
    case param(CommandParam)
}

/// Pure template parser and renderer for `{{name}}` and `{{name|default}}` placeholders.
enum CommandTemplate {
    private struct ParsedToken {
        let range: Range<String.Index>
        let raw: String
        let param: CommandParam
    }

    /// Extracts unique parameters in order of first appearance.
    /// Trims whitespace around parameter names, ignores empty/whitespace-only names,
    /// and updates a previously empty default if a later occurrence provides a non-empty default.
    static func extractParams(from command: String) -> [CommandParam] {
        var params: [CommandParam] = []
        var indexByName: [String: Int] = [:]

        for token in scanTokens(in: command) {
            if let existingIndex = indexByName[token.param.name] {
                if params[existingIndex].defaultValue.isEmpty, !token.param.defaultValue.isEmpty {
                    params[existingIndex] = CommandParam(
                        name: token.param.name,
                        defaultValue: token.param.defaultValue
                    )
                }
            } else {
                indexByName[token.param.name] = params.count
                params.append(token.param)
            }
        }

        return params
    }

    /// Renders a command by replacing valid `{{name}}` / `{{name|default}}` tokens with
    /// non-empty user-provided values, falling back to the parameter's default value, or
    /// preserving the original `{{...}}` token untouched when neither is available.
    static func render(_ command: String, values: [String: String]) -> String {
        let tokens = scanTokens(in: command)
        guard !tokens.isEmpty else { return command }

        let resolvedDefaults = Dictionary(
            uniqueKeysWithValues: extractParams(from: command).map { ($0.name, $0.defaultValue) }
        )

        var output = ""
        output.reserveCapacity(command.count)
        var cursor = command.startIndex

        for token in tokens {
            if cursor < token.range.lowerBound {
                output.append(contentsOf: command[cursor..<token.range.lowerBound])
            }

            if let provided = values[token.param.name], !provided.isEmpty {
                output.append(provided)
            } else if !token.param.defaultValue.isEmpty {
                output.append(token.param.defaultValue)
            } else if let sharedDefault = resolvedDefaults[token.param.name], !sharedDefault.isEmpty {
                output.append(sharedDefault)
            } else {
                output.append(token.raw)
            }

            cursor = token.range.upperBound
        }

        if cursor < command.endIndex {
            output.append(contentsOf: command[cursor..<command.endIndex])
        }

        return output
    }

    /// Splits a command into alternating `.literal` and `.param` segments so UI can highlight placeholders.
    static func segments(in command: String) -> [CommandSegment] {
        guard !command.isEmpty else { return [] }
        let tokens = scanTokens(in: command)
        guard !tokens.isEmpty else { return [.literal(command)] }

        var result: [CommandSegment] = []
        var cursor = command.startIndex

        for token in tokens {
            if cursor < token.range.lowerBound {
                appendLiteral(String(command[cursor..<token.range.lowerBound]), to: &result)
            }
            result.append(.param(token.param))
            cursor = token.range.upperBound
        }

        if cursor < command.endIndex {
            appendLiteral(String(command[cursor..<command.endIndex]), to: &result)
        }

        return result
    }

    private static func appendLiteral(_ text: String, to segments: inout [CommandSegment]) {
        guard !text.isEmpty else { return }
        if case .literal(let previous) = segments.last {
            segments[segments.count - 1] = .literal(previous + text)
        } else {
            segments.append(.literal(text))
        }
    }

    private static func scanTokens(in command: String) -> [ParsedToken] {
        var tokens: [ParsedToken] = []
        var cursor = command.startIndex

        while cursor < command.endIndex {
            guard let openRange = command.range(of: "{{", range: cursor..<command.endIndex) else {
                break
            }

            let contentStart = openRange.upperBound
            guard let closeRange = command.range(of: "}}", range: contentStart..<command.endIndex) else {
                break
            }

            // If another `{{` appears before `}}`, advance to the inner opening delimiter
            // so stray leading braces stay literal.
            if let nestedOpen = command.range(of: "{{", range: contentStart..<closeRange.lowerBound) {
                cursor = nestedOpen.lowerBound
                continue
            }

            let rawInner = command[contentStart..<closeRange.lowerBound]
            if rawInner.contains("\n") || rawInner.contains("\r") {
                cursor = contentStart
                continue
            }

            let namePart: Substring
            let defaultPart: Substring
            if let pipeIndex = rawInner.firstIndex(of: "|") {
                namePart = rawInner[..<pipeIndex]
                defaultPart = rawInner[rawInner.index(after: pipeIndex)...]
            } else {
                namePart = rawInner
                defaultPart = ""
            }

            let trimmedName = namePart.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmedName.isEmpty {
                let tokenRange = openRange.lowerBound..<closeRange.upperBound
                let param = CommandParam(name: trimmedName, defaultValue: String(defaultPart))
                tokens.append(
                    ParsedToken(
                        range: tokenRange,
                        raw: String(command[tokenRange]),
                        param: param
                    )
                )
            }

            cursor = closeRange.upperBound
        }

        return tokens
    }
}

/// A single runnable command snippet loaded from a tool Markdown file.
struct CommandSnippet: Equatable, Identifiable, Sendable {
    let id: String
    let tool: String
    let toolSlug: String
    let title: String
    let command: String
    let note: String?
    let isPinned: Bool
    let params: [CommandParam]

    var hasParams: Bool { !params.isEmpty }

    init(
        id: String,
        tool: String,
        toolSlug: String,
        title: String,
        command: String,
        note: String? = nil,
        isPinned: Bool = false
    ) {
        self.id = id
        self.tool = tool
        self.toolSlug = toolSlug
        self.title = title
        self.command = command
        self.note = note
        self.isPinned = isPinned
        self.params = CommandTemplate.extractParams(from: command)
    }

    static func makeID(toolSlug: String, title: String, occurrenceIndex: Int = 0) -> String {
        let titleKey = CommandMarkdownCodec.slug(for: title)
        if occurrenceIndex <= 0 {
            return "\(toolSlug)::\(titleKey)"
        }
        return "\(toolSlug)::\(titleKey)#\(occurrenceIndex + 1)"
    }
}

/// One Markdown file representing a tool category and its snippets.
struct CommandToolFile: Equatable, Identifiable, Sendable {
    let slug: String
    let name: String
    let fileURL: URL
    let snippets: [CommandSnippet]

    var id: String { slug }
}

/// Lossless codec between Pulau's Markdown snippet files and structured `CommandToolFile` models.
enum CommandMarkdownCodec {
    private struct RawSection {
        let title: String
        let command: String
        let note: String?
        let isPinned: Bool
    }

    /// Produces a lowercase ASCII alphanumeric + `-` slug, collapsing runs and trimming edges.
    /// Falls back to `"commands"` when no ASCII alphanumeric characters are present.
    static func slug(for toolName: String) -> String {
        var result = ""
        var lastWasDash = false

        for scalar in toolName.lowercased().unicodeScalars {
            let value = scalar.value
            let isASCIIAlphaNum = (value >= 0x61 && value <= 0x7A) || (value >= 0x30 && value <= 0x39)
            if isASCIIAlphaNum {
                result.unicodeScalars.append(scalar)
                lastWasDash = false
            } else if !result.isEmpty, !lastWasDash {
                result.append("-")
                lastWasDash = true
            }
        }

        while result.last == "-" {
            result.removeLast()
        }

        return result.isEmpty ? "commands" : result
    }

    /// Parses one Markdown tool file into a `CommandToolFile`.
    static func parse(markdown: String, slug: String, fileURL: URL) -> CommandToolFile {
        let normalized = markdown
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let lines = normalized.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)

        var parsedToolName: String?
        var sections: [RawSection] = []

        var currentTitle: String?
        var currentCommand: String?
        var currentNote: String?
        var currentPinned = false

        var inFence = false
        var activeFenceLength = 3
        var fencedLines: [String] = []

        func finishFenceIfOpen() {
            guard inFence else { return }
            inFence = false
            let joined = fencedLines.joined(separator: "\n")
            fencedLines = []
            if currentCommand == nil, !joined.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                currentCommand = joined
            }
        }

        func finalizeSection() {
            finishFenceIfOpen()
            if let title = currentTitle,
               let command = currentCommand,
               !command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                sections.append(
                    RawSection(
                        title: title,
                        command: command,
                        note: currentNote,
                        isPinned: currentPinned
                    )
                )
            }
            currentTitle = nil
            currentCommand = nil
            currentNote = nil
            currentPinned = false
        }

        for line in lines {
            if inFence {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                if isClosingFence(trimmed, minLength: activeFenceLength) {
                    finishFenceIfOpen()
                } else {
                    fencedLines.append(line)
                }
                continue
            }

            let trimmed = line.trimmingCharacters(in: .whitespaces)

            if trimmed.hasPrefix("## ") {
                finalizeSection()
                let titleText = trimmed.dropFirst(3).trimmingCharacters(in: .whitespaces)
                if !titleText.isEmpty {
                    currentTitle = titleText
                }
                continue
            }

            if trimmed.hasPrefix("# "), !trimmed.hasPrefix("##") {
                if parsedToolName == nil {
                    let headingText = trimmed.dropFirst(2).trimmingCharacters(in: .whitespaces)
                    if !headingText.isEmpty {
                        parsedToolName = headingText
                    }
                }
                continue
            }

            guard currentTitle != nil else { continue }

            if let fenceLen = openingFenceLength(for: trimmed) {
                inFence = true
                activeFenceLength = fenceLen
                fencedLines = []
                continue
            }

            if currentCommand == nil,
               trimmed.count >= 2,
               trimmed.hasPrefix("`"),
               trimmed.hasSuffix("`"),
               !trimmed.hasPrefix("```") {
                let inner = String(trimmed.dropFirst().dropLast())
                if !inner.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    currentCommand = inner
                    continue
                }
            }

            let lower = trimmed.lowercased()
            if lower.hasPrefix("note:") {
                let value = trimmed.dropFirst(5).trimmingCharacters(in: .whitespaces)
                if !value.isEmpty {
                    currentNote = value
                }
                continue
            }

            if lower.hasPrefix("pinned:") {
                if let boolVal = parseBool(String(trimmed.dropFirst(7))) {
                    currentPinned = boolVal
                }
                continue
            }

            if lower.hasPrefix("pin:") {
                if let boolVal = parseBool(String(trimmed.dropFirst(4))) {
                    currentPinned = boolVal
                }
                continue
            }
        }

        finalizeSection()

        let resolvedToolName = parsedToolName ?? humanizedName(from: slug)
        var occurrenceCounts: [String: Int] = [:]
        let snippets = sections.map { section -> CommandSnippet in
            let baseKey = CommandMarkdownCodec.slug(for: section.title)
            let occurrence = occurrenceCounts[baseKey, default: 0]
            occurrenceCounts[baseKey] = occurrence + 1
            let snippetID = CommandSnippet.makeID(
                toolSlug: slug,
                title: section.title,
                occurrenceIndex: occurrence
            )
            return CommandSnippet(
                id: snippetID,
                tool: resolvedToolName,
                toolSlug: slug,
                title: section.title,
                command: section.command,
                note: section.note,
                isPinned: section.isPinned
            )
        }

        return CommandToolFile(
            slug: slug,
            name: resolvedToolName,
            fileURL: fileURL,
            snippets: snippets
        )
    }

    /// Serializes a tool heading and its snippets back to clean Markdown.
    static func serialize(toolName: String, snippets: [CommandSnippet]) -> String {
        let heading = toolName.trimmingCharacters(in: .whitespacesAndNewlines)
        var lines: [String] = ["# \(heading.isEmpty ? "Commands" : heading)"]

        for snippet in snippets {
            lines.append("")
            lines.append("## \(snippet.title)")

            if snippet.command.contains("\n") || snippet.command.contains("`") {
                let fence = fenceDelimiter(for: snippet.command)
                lines.append("\(fence)sh")
                lines.append(snippet.command)
                lines.append(fence)
            } else {
                lines.append("`\(snippet.command)`")
            }

            if let note = snippet.note?.trimmingCharacters(in: .whitespacesAndNewlines), !note.isEmpty {
                let singleLine = note
                    .replacingOccurrences(of: "\r\n", with: " ")
                    .replacingOccurrences(of: "\n", with: " ")
                lines.append("note: \(singleLine)")
            }

            if snippet.isPinned {
                lines.append("pin: true")
            }
        }

        return lines.joined(separator: "\n") + "\n"
    }

    private static func humanizedName(from slug: String) -> String {
        let words = slug
            .split { $0 == "-" || $0 == "_" }
            .filter { !$0.isEmpty }
            .map { word -> String in
                guard let first = word.first else { return "" }
                return first.uppercased() + word.dropFirst().lowercased()
            }
        return words.isEmpty ? "Commands" : words.joined(separator: " ")
    }

    private static func openingFenceLength(for trimmedLine: String) -> Int? {
        guard trimmedLine.hasPrefix("```") else { return nil }
        let backtickCount = trimmedLine.prefix(while: { $0 == "`" }).count
        guard backtickCount >= 3 else { return nil }
        let info = trimmedLine.dropFirst(backtickCount)
        // Per CommonMark, backtick fence info strings cannot contain backticks.
        guard !info.contains("`") else { return nil }
        return backtickCount
    }

    private static func isClosingFence(_ trimmedLine: String, minLength: Int) -> Bool {
        guard trimmedLine.count >= minLength else { return false }
        return trimmedLine.allSatisfy { $0 == "`" }
    }

    private static func fenceDelimiter(for command: String) -> String {
        var length = 3
        while command.contains(String(repeating: "`", count: length)) {
            length += 1
        }
        return String(repeating: "`", count: length)
    }

    private static func parseBool(_ raw: String) -> Bool? {
        switch raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "true", "yes", "1":
            return true
        case "false", "no", "0":
            return false
        default:
            return nil
        }
    }
}

/// Curated starter pack of everyday server & developer command Markdown files.
enum CommandStarterPack {
    struct TemplateFile: Sendable {
        let slug: String
        let markdown: String
    }

    static let files: [TemplateFile] = [
        TemplateFile(
            slug: "crowdsec",
            markdown: """
            # CrowdSec

            ## List decisions aktif
            `sudo cscli decisions list`
            note: Tampilkan semua IP atau range yang sedang diblokir

            ## Ban IP sementara
            `sudo cscli decisions add --ip {{ip}} -d {{duration|4h}} -r "{{reason|manual}}"`
            note: Blokir satu IP secara manual dengan durasi dan alasan

            ## Unban IP
            `sudo cscli decisions delete --ip {{ip}}`
            note: Hapus keputusan blokir untuk IP tertentu

            ## Lihat alerts terbaru
            `sudo cscli alerts list -l {{limit|20}}`
            note: Cek daftar alert keamanan terbaru dari CrowdSec

            ## Cek metrics bouncer & parser
            `sudo cscli metrics`
            note: Ringkasan trafik akuisisi, parser, dan bouncer aktif

            ## Cek status bouncers
            `sudo cscli bouncers list`
            note: Pastikan semua bouncer terdaftar dan aktif

            """
        ),
        TemplateFile(
            slug: "nginx",
            markdown: """
            # Nginx

            ## Test config syntax
            `sudo nginx -t`
            note: Validasi konfigurasi Nginx sebelum reload

            ## Reload config tanpa downtime
            `sudo systemctl reload nginx`
            note: Terapkan perubahan konfigurasi tanpa memutus koneksi aktif

            ## Tail error log live
            `sudo tail -n {{lines|80}} -f /var/log/nginx/error.log`
            note: Pantau error log Nginx secara real-time

            ## Filter access log
            `sudo grep -i "{{keyword}}" /var/log/nginx/access.log | tail -n {{lines|50}}`
            note: Cari request tertentu di access log Nginx

            ## Cek port & proses Nginx
            `sudo ss -tulpn | grep nginx`
            note: Verifikasi socket dan port yang sedang didengarkan Nginx

            """
        ),
        TemplateFile(
            slug: "caddy",
            markdown: """
            # Caddy

            ## Validate Caddyfile
            `caddy validate --config {{config|/etc/caddy/Caddyfile}}`
            note: Validasi sintaks dan konfigurasi Caddyfile

            ## Reload config
            `sudo systemctl reload caddy`
            note: Muat ulang konfigurasi Caddy tanpa restart penuh

            ## Format Caddyfile
            `caddy fmt --overwrite {{config|/etc/caddy/Caddyfile}}`
            note: Rapikan indentasi dan format Caddyfile otomatis

            ## Tail journalctl log
            `sudo journalctl -u caddy -n {{lines|100}} -f`
            note: Pantau log service Caddy secara langsung

            """
        ),
        TemplateFile(
            slug: "logs",
            markdown: """
            # Logs

            ## Tail systemd service log
            `sudo journalctl -u {{service}} -n {{lines|100}} -f`
            note: Ikuti log live untuk service systemd pilihan

            ## Filter error log by time
            `sudo journalctl -u {{service}} --since "{{since|1 hour ago}}" -p err`
            note: Tampilkan hanya log level error dalam rentang waktu tertentu

            ## Cek pemakaian disk journalctl
            `sudo journalctl --disk-usage`
            note: Lihat total ukuran disk yang dipakai systemd journal

            """
        ),
        TemplateFile(
            slug: "crontab",
            markdown: """
            # Crontab

            ## List crontab user aktif
            `crontab -l`
            note: Tampilkan semua jadwal cron milik user saat ini

            ## Edit crontab user
            `crontab -e`
            note: Ubah jadwal cron milik user saat ini

            ## Edit crontab root
            `sudo crontab -e`
            note: Ubah jadwal cron milik user root

            ## Cek log eksekusi cron
            `grep -i cron /var/log/syslog | tail -n {{lines|50}}`
            note: Lihat riwayat eksekusi cron terbaru di syslog

            """
        ),
        TemplateFile(
            slug: "python",
            markdown: """
            # Python

            ## Buat virtualenv baru
            `python3 -m venv {{dir|.venv}}`
            note: Inisialisasi virtual environment Python lokal

            ## Aktivasi virtualenv
            `source {{dir|.venv}}/bin/activate`
            note: Aktifkan virtual environment di shell saat ini

            ## Jalankan HTTP server lokal
            `python3 -m http.server {{port|8000}}`
            note: Sajikan direktori aktif lewat HTTP server sementara

            ## Install requirements
            `pip install -r {{file|requirements.txt}}`
            note: Pasang semua dependensi dari file requirements

            ## Cek port lokal yang dipakai
            `lsof -i :{{port|8000}}`
            note: Lihat proses yang sedang memakai port lokal tertentu

            """
        ),
    ]
}
