import AppKit
import SwiftUI

/// Settings pane for managing the Command Snippets library, tool Markdown
/// files, and inline command creation/editing.
struct CommandsSettingsPane: View {
    @ObservedObject var commands: CommandSnippetsStore

    @State private var selectedToolSlug: String?
    @State private var editorSheetMode: CommandEditorSheetMode?
    @State private var starterPackMessage: String?
    @State private var starterPackFeedbackToken = 0

    init(commands: CommandSnippetsStore) {
        self.commands = commands
    }

    private var activeTool: CommandToolFile? {
        guard let slug = selectedToolSlug else { return nil }
        return commands.toolFile(for: slug)
    }

    private var visibleSnippets: [CommandSnippet] {
        if let activeTool {
            return activeTool.snippets
        }
        return commands.allSnippets
    }

    private var displayDirectoryPath: String {
        let fullPath = commands.directoryURL.path
        let homePath = FileManager.default.homeDirectoryForCurrentUser.path
        if fullPath.hasPrefix(homePath) {
            return "~" + fullPath.dropFirst(homePath.count)
        }
        return fullPath
    }

    var body: some View {
        Form {
            librarySection

            if commands.isEnabled {
                commandsSection
            }

            formatSection
        }
        .formStyle(.grouped)
        .sheet(item: $editorSheetMode) { mode in
            CommandSnippetEditorSheet(
                mode: mode,
                existingToolNames: commands.tools.map(\.name),
                onSave: { toolName, title, command, note, isPinned in
                    switch mode {
                    case .create:
                        commands.addSnippet(
                            toolName: toolName,
                            title: title,
                            command: command,
                            note: note,
                            isPinned: isPinned
                        )
                    case .edit(let original):
                        commands.updateSnippet(
                            original,
                            toolName: toolName,
                            title: title,
                            command: command,
                            note: note,
                            isPinned: isPinned
                        )
                    }
                }
            )
        }
        .onChange(of: commands.tools.map(\.slug)) { _, slugs in
            if let slug = selectedToolSlug, !slugs.contains(slug) {
                selectedToolSlug = nil
            }
        }
        .task(id: starterPackFeedbackToken) {
            guard starterPackMessage != nil else { return }
            do {
                try await Task.sleep(for: .seconds(3.5))
            } catch {
                return
            }
            starterPackMessage = nil
        }
    }

    // MARK: - Section 1: Command Snippets

    private var librarySection: some View {
        Section {
            Toggle(isOn: $commands.isEnabled) {
                SettingsRowLabel(
                    "Command snippets",
                    "Search and copy CLI commands with inline {{param|default}} filling from the island (⌃⌥K)."
                )
            }

            LabeledContent("Library") {
                VStack(alignment: .trailing, spacing: 2) {
                    let toolLabel = commands.tools.count == 1 ? "tool" : "tools"
                    let commandLabel = commands.totalCount == 1 ? "command" : "commands"
                    Text("\(commands.tools.count) \(toolLabel) · \(commands.totalCount) \(commandLabel)")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)

                    Text(displayDirectoryPath)
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(.tertiary)
                        .textSelection(.enabled)
                }
            }
            .opacity(commands.isEnabled ? 1 : 0.5)

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Button("New Command…") {
                        editorSheetMode = .create(defaultToolName: activeTool?.name ?? "")
                    }

                    Button("Open Folder") {
                        commands.openCommandsFolder()
                    }

                    Button("Reload") {
                        commands.reload()
                    }

                    Button("Load Dev Starter Pack") {
                        let added = commands.loadStarterPack()
                        if added > 0 {
                            starterPackMessage = "Added \(added) starter \(added == 1 ? "file" : "files")"
                        } else {
                            starterPackMessage = "Starter files already exist"
                        }
                        starterPackFeedbackToken += 1
                    }
                }

                if let starterPackMessage {
                    Text(starterPackMessage)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                if let error = commands.lastError, !error.isEmpty {
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(.red)
                }
            }
        } header: {
            Text("Command Snippets")
        }
    }

    // MARK: - Section 2: Tools & Commands

    private var commandsSection: some View {
        Section {
            if !commands.tools.isEmpty {
                HStack(spacing: 8) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            SettingsToolFilterPill(
                                title: "All",
                                count: commands.totalCount,
                                isSelected: activeTool == nil
                            ) {
                                selectedToolSlug = nil
                            }

                            ForEach(commands.tools) { tool in
                                SettingsToolFilterPill(
                                    title: tool.name,
                                    count: tool.snippets.count,
                                    isSelected: activeTool?.slug == tool.slug
                                ) {
                                    selectedToolSlug = tool.slug
                                }
                            }
                        }
                        .padding(.vertical, 1)
                    }

                    if let activeTool {
                        Button("Edit \(activeTool.slug).md") {
                            commands.openToolFile(activeTool)
                        }
                        .controlSize(.small)
                        .fixedSize()
                    }
                }
            }

            if commands.allSnippets.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    SettingsRowLabel(
                        "No commands saved yet",
                        "Load the curated Dev Starter Pack or add your first CLI snippet."
                    )

                    HStack(spacing: 8) {
                        Button("Load Dev Starter Pack") {
                            let added = commands.loadStarterPack()
                            starterPackMessage = added > 0
                                ? "Added \(added) starter \(added == 1 ? "file" : "files")"
                                : "Starter files already exist"
                            starterPackFeedbackToken += 1
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)

                        Button("Add Command") {
                            editorSheetMode = .create(defaultToolName: "")
                        }
                        .controlSize(.small)
                    }
                }
                .padding(.vertical, 4)
            } else if visibleSnippets.isEmpty {
                HStack {
                    Text("No commands in this tool file yet.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Add Command") {
                        editorSheetMode = .create(defaultToolName: activeTool?.name ?? "")
                    }
                    .controlSize(.small)
                }
            } else {
                ForEach(visibleSnippets) { snippet in
                    SettingsCommandRow(
                        snippet: snippet,
                        showToolBadge: activeTool == nil,
                        onTogglePin: {
                            commands.togglePin(snippet)
                        },
                        onEdit: {
                            editorSheetMode = .edit(snippet)
                        },
                        onDelete: {
                            commands.deleteSnippet(snippet)
                        }
                    )
                }
            }
        } header: {
            Text("Tools & Commands")
        }
    }

    // MARK: - Section 3: Markdown Format

    private var formatSection: some View {
        Section {
            SettingsRowLabel(
                "One file per tool",
                "Each tool lives in its own Markdown file (such as crowdsec.md, nginx.md, caddy.md) inside \(displayDirectoryPath)."
            )

            SettingsRowLabel(
                "Inline parameters",
                "Wrap placeholders in {{param}} or {{param|default}} to fill values right inside the island. Last used values are remembered per command."
            )

            SettingsRowLabel(
                "Multi-line blocks & live reload",
                "Use fenced code blocks (```sh) for single- or multi-line commands. Saving edits from any external editor reloads the library automatically."
            )

            VStack(alignment: .leading, spacing: 4) {
                Text("Example snippet")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)

                Text(Self.exampleMarkdown)
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
                    .background(
                        Color.secondary.opacity(0.08),
                        in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                    )
            }
            .padding(.vertical, 2)
        } header: {
            Text("Markdown Format")
        }
    }

    private static let exampleMarkdown = """
    # CrowdSec

    ## Ban IP address
    - note: Block a noisy IP for a duration
    ```sh
    sudo cscli decisions add --ip {{ip}} -d {{duration|4h}}
    ```
    """
}

// MARK: - Supporting Settings Views

private enum CommandEditorSheetMode: Identifiable {
    case create(defaultToolName: String)
    case edit(CommandSnippet)

    var id: String {
        switch self {
        case .create(let toolName):
            return "create:\(toolName)"
        case .edit(let snippet):
            return "edit:\(snippet.id)"
        }
    }
}

private struct SettingsToolFilterPill: View {
    let title: String
    let count: Int
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Text(title)
                    .font(.caption.weight(isSelected ? .semibold : .medium))
                Text("\(count)")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(isSelected ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(
                isSelected ? Color.accentColor.opacity(0.18) : Color.secondary.opacity(0.10),
                in: Capsule()
            )
            .overlay {
                Capsule()
                    .strokeBorder(
                        isSelected ? Color.accentColor.opacity(0.45) : Color.secondary.opacity(0.20),
                        lineWidth: 0.75
                    )
            }
        }
        .buttonStyle(.plain)
    }
}

private struct SettingsCommandRow: View {
    let snippet: CommandSnippet
    let showToolBadge: Bool
    let onTogglePin: () -> Void
    let onEdit: () -> Void
    let onDelete: () -> Void

    private var collapsedCommand: String {
        snippet.command
            .replacingOccurrences(of: "\r\n", with: " ↵ ")
            .replacingOccurrences(of: "\n", with: " ↵ ")
            .replacingOccurrences(of: "\r", with: " ↵ ")
    }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Button(action: onTogglePin) {
                Image(systemName: snippet.isPinned ? "star.fill" : "star")
                    .font(.system(size: 12))
                    .foregroundStyle(snippet.isPinned ? .orange : .secondary)
                    .frame(width: 18, height: 18)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.top, 2)
            .help(snippet.isPinned ? "Unpin command" : "Pin command")
            .accessibilityLabel(snippet.isPinned ? "Unpin \(snippet.title)" : "Pin \(snippet.title)")

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(snippet.title)
                        .font(.body.weight(.medium))
                        .lineLimit(1)
                        .truncationMode(.tail)

                    if showToolBadge {
                        Text(snippet.tool)
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background(Color.secondary.opacity(0.12), in: Capsule())
                            .fixedSize()
                    }

                    if snippet.hasParams {
                        let count = snippet.params.count
                        Text("\(count) \(count == 1 ? "param" : "params")")
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(Color.accentColor)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background(Color.accentColor.opacity(0.12), in: Capsule())
                            .fixedSize()
                    }
                }

                Text(collapsedCommand)
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .truncationMode(.tail)

                if let note = snippet.note, !note.isEmpty {
                    Text(note)
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                        .lineLimit(2)
                        .truncationMode(.tail)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: 6) {
                Button("Edit", action: onEdit)
                    .controlSize(.small)

                Button(role: .destructive, action: onDelete) {
                    Image(systemName: "trash")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .frame(width: 22, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .help("Delete command")
                .accessibilityLabel("Delete \(snippet.title)")
            }
        }
        .padding(.vertical, 3)
    }
}

// MARK: - Editor Sheet

private struct CommandSnippetEditorSheet: View {
    let mode: CommandEditorSheetMode
    let existingToolNames: [String]
    let onSave: (_ toolName: String, _ title: String, _ command: String, _ note: String?, _ isPinned: Bool) -> Void

    @Environment(\.dismiss) private var dismiss

    @State private var toolName: String
    @State private var title: String
    @State private var command: String
    @State private var note: String
    @State private var isPinned: Bool

    init(
        mode: CommandEditorSheetMode,
        existingToolNames: [String],
        onSave: @escaping (_ toolName: String, _ title: String, _ command: String, _ note: String?, _ isPinned: Bool) -> Void
    ) {
        self.mode = mode
        self.existingToolNames = existingToolNames
        self.onSave = onSave

        switch mode {
        case .create(let defaultToolName):
            _toolName = State(initialValue: defaultToolName)
            _title = State(initialValue: "")
            _command = State(initialValue: "")
            _note = State(initialValue: "")
            _isPinned = State(initialValue: false)
        case .edit(let snippet):
            _toolName = State(initialValue: snippet.tool)
            _title = State(initialValue: snippet.title)
            _command = State(initialValue: snippet.command)
            _note = State(initialValue: snippet.note ?? "")
            _isPinned = State(initialValue: snippet.isPinned)
        }
    }

    private var sheetTitle: String {
        switch mode {
        case .create: return "New Command"
        case .edit: return "Edit Command"
        }
    }

    private var canSave: Bool {
        !toolName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var detectedParams: [CommandParam] {
        CommandTemplate.extractParams(from: command)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(sheetTitle)
                .font(.headline)

            VStack(alignment: .leading, spacing: 10) {
                // Tool row
                VStack(alignment: .leading, spacing: 4) {
                    Text("Tool")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)

                    HStack(spacing: 8) {
                        TextField("e.g. CrowdSec, Nginx, Git", text: $toolName)
                            .textFieldStyle(.roundedBorder)

                        if !existingToolNames.isEmpty {
                            Menu("Tools") {
                                ForEach(existingToolNames, id: \.self) { name in
                                    Button(name) {
                                        toolName = name
                                    }
                                }
                            }
                            .fixedSize()
                        }
                    }
                }

                // Title row
                VStack(alignment: .leading, spacing: 4) {
                    Text("Title")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)

                    TextField("e.g. Ban IP address", text: $title)
                        .textFieldStyle(.roundedBorder)
                }

                // Command editor + live param pills
                VStack(alignment: .leading, spacing: 5) {
                    Text("Command")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)

                    TextEditor(text: $command)
                        .font(.system(.body, design: .monospaced))
                        .scrollContentBackground(.hidden)
                        .padding(6)
                        .frame(minHeight: 82, maxHeight: 110)
                        .background(
                            Color(nsColor: .textBackgroundColor),
                            in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                        )
                        .overlay {
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .strokeBorder(Color.secondary.opacity(0.28), lineWidth: 1)
                        }

                    if !detectedParams.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 5) {
                                Text("Parameters:")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)

                                ForEach(detectedParams) { param in
                                    let label = param.defaultValue.isEmpty
                                        ? param.name
                                        : "\(param.name) = \(param.defaultValue)"
                                    Text(label)
                                        .font(.system(.caption2, design: .monospaced).weight(.medium))
                                        .foregroundStyle(Color.accentColor)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(Color.accentColor.opacity(0.12), in: Capsule())
                                }
                            }
                        }
                    } else {
                        Text("Tip: Use {{name}} or {{name|default}} to add inline parameters.")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                }

                // Note row
                VStack(alignment: .leading, spacing: 4) {
                    Text("Note (optional)")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)

                    TextField("Short reminder shown when selected", text: $note)
                        .textFieldStyle(.roundedBorder)
                }

                Toggle("Pin to top of list", isOn: $isPinned)
                    .toggleStyle(.checkbox)
            }

            Spacer(minLength: 0)

            HStack {
                Button("Cancel") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)

                Spacer()

                Button("Save") {
                    let trimmedTool = toolName.trimmingCharacters(in: .whitespacesAndNewlines)
                    let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
                    let trimmedCommand = command.trimmingCharacters(in: .whitespacesAndNewlines)
                    let trimmedNote = note.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !trimmedTool.isEmpty, !trimmedTitle.isEmpty, !trimmedCommand.isEmpty else {
                        return
                    }
                    onSave(
                        trimmedTool,
                        trimmedTitle,
                        trimmedCommand,
                        trimmedNote.isEmpty ? nil : trimmedNote,
                        isPinned
                    )
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(!canSave)
            }
        }
        .padding(18)
        .frame(width: 460, height: 390)
    }
}
