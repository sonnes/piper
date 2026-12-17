import AppKit
import Agents
import Observation
import PiperCore

/// The agents that Piper runs, their settings, and the runner of every session.
///
/// Each setting is kept in the preferences. The settings of Claude Code also go
/// into its agent in the runner, which fills them in for a session that has none of its own.
@MainActor @Observable
final class AgentSettings {

    // MARK: - Properties

    let runner: SessionRunner
    @ObservationIgnored private let messages: Messages
    @ObservationIgnored private let preferences: UserDefaults
    @ObservationIgnored private let open: (PaperItem) -> Void

    /// The `claude` executable that the reader chose. Nil means Piper looks for it.
    var claudePath: String? {
        didSet {
            preferences.set(claudePath, forKey: AppDefaults.Key.claudePath)
            executable = Self.executable(chosen: claudePath)
            refreshHealth()
        }
    }
    /// The `claude` executable that Claude Code sessions run. Nil when Piper finds none.
    var executable: URL? {
        didSet { updateClaudeCode() }
    }
    /// The model of a Claude Code session that has none of its own. An empty
    /// string leaves the choice to Claude Code.
    var model: String {
        didSet {
            preferences.set(model, forKey: AppDefaults.Key.claudeModel)
            updateClaudeCode()
        }
    }
    /// The mode of a Claude Code session that has none of its own.
    var permissionMode: ClaudeCodeConnection.PermissionMode {
        didSet {
            preferences.set(permissionMode.rawValue, forKey: AppDefaults.Key.claudePermissionMode)
            updateClaudeCode()
        }
    }
    /// The agents that speak ACP, which the reader added in Settings.
    var acpAgents: [AgentDefinition] { runner.agents.filter { $0.kind == .acp } }
    /// True when the stored agent list did not decode. Piper then keeps the
    /// stored list as it is, and an added agent lasts until Piper quits.
    @ObservationIgnored private var keepsStoredAgents = false
    /// The agent of a new session in the session pane.
    var sessionAgentID: String {
        didSet { preferences.set(sessionAgentID, forKey: AppDefaults.Key.sessionAgent) }
    }
    /// The last health check of each agent, by id.
    private(set) var health: [String: AgentStatus] = [:]

    /// Claude Code, then the agents that the reader added.
    var allAgents: [AgentDefinition] { runner.agents }

    var claudeCode: AgentDefinition {
        ClaudeCodeConnection.agent(executable: executable, model: model, mode: permissionMode)
    }

    // MARK: - Initialization

    /// - Parameters:
    ///   - storage: The store of the sessions. Nil keeps them only until Piper quits.
    ///   - open: Opens a paper. A new draft opens the paper of its session.
    init(storage: SessionStorage?, messages: Messages, preferences: UserDefaults = .standard,
         open: @escaping (PaperItem) -> Void) {
        self.messages = messages
        self.open = open
        self.preferences = preferences
        let claudePath = preferences.string(forKey: AppDefaults.Key.claudePath)
        self.claudePath = claudePath
        executable = Self.executable(chosen: claudePath)
        model = preferences.string(forKey: AppDefaults.Key.claudeModel) ?? ClaudeCodeConnection.defaultModel
        permissionMode = preferences.string(forKey: AppDefaults.Key.claudePermissionMode)
            .flatMap(ClaudeCodeConnection.PermissionMode.init(rawValue:)) ?? .auto
        sessionAgentID = preferences.string(forKey: AppDefaults.Key.sessionAgent) ?? AgentDefinition.claudeCodeID
        runner = SessionRunner(storage: storage) { [weak messages] error in messages?.report(error) }
        var acpAgents: [AgentDefinition] = []
        if let data = preferences.data(forKey: AppDefaults.Key.acpAgents) {
            do {
                acpAgents = try JSONDecoder().decode([AgentDefinition].self, from: data)
            } catch {
                keepsStoredAgents = true
                messages.report(PiperError("Piper cannot read the stored list of agents, so it does not change it. \(error.localizedDescription)"))
            }
        }
        runner.agents = [claudeCode] + acpAgents
    }

    // MARK: - Agents

    /// The agent with an id. Nil for an agent that the reader removed.
    func agent(_ id: String) -> AgentDefinition? { allAgents.first { $0.id == id } }

    /// The kind of the agent with an id. A removed agent counts as an ACP agent.
    func kind(of id: String) -> AgentDefinition.Kind { agent(id)?.kind ?? .acp }

    func addAgent(name: String, command: String, arguments: [String]) {
        let agent = AgentDefinition(name: name, command: command, arguments: arguments)
        setAgents(acpAgents + [agent])
        checkHealth(of: agent)
    }

    func removeAgent(_ agent: AgentDefinition) {
        setAgents(acpAgents.filter { $0.id != agent.id })
        health.removeValue(forKey: agent.id)
        if sessionAgentID == agent.id { sessionAgentID = AgentDefinition.claudeCodeID }
    }

    /// Checks every agent again, for Settings.
    func refreshHealth() {
        allAgents.forEach(checkHealth)
    }

    // MARK: - Sessions

    /// Makes a session for the session pane, with the chosen agent, model, and mode.
    func newSession(in folder: String, agentID: String? = nil, model: String? = nil, mode: String? = nil) -> AgentSession {
        let session = runner.newSession(in: folder, agentID: agentID ?? sessionAgentID)
        if let model { runner.setModel(model, for: session) }
        if let mode { runner.setMode(mode, for: session) }
        return session
    }

    /// Makes a session with a text in its message field, and shows it.
    @discardableResult
    func openDraft(text: String, folder: String, command: SlashCommand? = nil) -> AgentSession {
        let session = command == nil
            ? newSession(in: folder)
            : runner.newSession(in: folder, command: command)
        session.draft = text
        open(.session(session.id))
        return session
    }

    // MARK: - Executable

    /// The chosen executable, or the first `claude` in the usual install places.
    static func executable(chosen: String?, home: String = NSHomeDirectory(),
                           isExecutable: (String) -> Bool = FileManager.default.isExecutableFile(atPath:)) -> URL? {
        if let chosen, !chosen.isEmpty { return URL(fileURLWithPath: chosen) }
        let candidates = [
            home + "/.local/bin/claude",
            home + "/.claude/local/claude",
            "/opt/homebrew/bin/claude",
            "/usr/local/bin/claude"
        ]
        return candidates.first(where: isExecutable).map { URL(fileURLWithPath: $0) }
    }

    // MARK: - Private

    private func updateClaudeCode() {
        runner.agents = [claudeCode] + acpAgents
    }

    private func setAgents(_ agents: [AgentDefinition]) {
        runner.agents = [claudeCode] + agents
        guard !keepsStoredAgents else { return }
        do {
            preferences.set(try JSONEncoder().encode(agents), forKey: AppDefaults.Key.acpAgents)
        } catch { messages.report(error) }
    }

    private func checkHealth(of agent: AgentDefinition) {
        health[agent.id] = .checking
        let executable = executable
        Task {
            switch agent.kind {
            case .claudeCode: health[agent.id] = await AgentProbe.claudeCode(executable: executable)
            case .acp: health[agent.id] = await AgentProbe.acp(agent)
            }
        }
    }
}
