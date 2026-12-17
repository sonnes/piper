import Agents
import AppKit
import Notes
import PiperCore

/// Sends a note, text, pasteboard content, or a typed command to a folder skill.
@MainActor
final class Send {

    // MARK: - Properties

    static let noSkill = PiperError("No folder has a skill for this text. Choose one in Settings > AI.")

    private let notes: NotesStore
    private let agents: AgentSettings
    private let skills: SkillFolders
    private let open: (PaperItem) -> Void

    // MARK: - Initialization

    init(notes: NotesStore, agents: AgentSettings, skills: SkillFolders, open: @escaping (PaperItem) -> Void) {
        self.notes = notes
        self.agents = agents
        self.skills = skills
        self.open = open
    }

    // MARK: - Sending

    /// Opens a draft for plain text with the chosen skill or its default skill.
    @discardableResult
    func text(_ body: String, action: SkillFolders.Action? = nil) throws -> AgentSession {
        guard let action = action ?? skills.defaultAction(for: body) else { throw Self.noSkill }
        let command = SlashCommand(name: action.skill.name, arguments: body)
        skills.use(action.folder)
        return agents.openDraft(text: command.prompt, folder: action.folder.path, command: command)
    }

    /// Opens a draft for a note with the chosen skill or its default skill.
    @discardableResult
    func note(_ note: Note, action: SkillFolders.Action? = nil) throws -> AgentSession {
        try text(note.body, action: action)
    }

    /// Saves the pasteboard text to Notes, then opens its draft.
    @discardableResult
    func pasteboard(_ pasteboard: NSPasteboard = .general) throws -> AgentSession {
        guard skills.defaultFolder != nil else { throw Self.noSkill }
        let body = try pasteboard.text()
        let saved = notes.all().first { $0.body == body }
        let note = try saved ?? notes.add(body: body)
        return try self.note(note)
    }

    /// Runs a command from the composer. Returns nil when no folder has the skill.
    @discardableResult
    func run(_ command: SlashCommand, action chosen: SkillFolders.Action? = nil) throws -> AgentSession? {
        guard let action = skills.action(for: command, chosen: chosen) else { return nil }
        let body = command.arguments.isEmpty ? command.prompt : command.arguments
        try notes.add(body: body)
        skills.use(action.folder)
        let session = agents.runner.newSession(in: action.folder.path, command: command)
        agents.runner.send(command.prompt, to: session)
        return session
    }
}

extension NSPasteboard {
    /// The text of the pasteboard. Throws when it holds no text, or only white space.
    func text() throws -> String {
        guard let text = string(forType: .string), !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw PiperError("The clipboard has no text")
        }
        return text
    }
}
