import AppKit
import Feeds
import Observation
import PiperCore
import PiperDatabase
import SwiftUI
import Vault

/// A tokenized prompt that runs inline inside the command palette's search field.
enum PalettePromptKind: Equatable, Hashable, Sendable {
    case goToFile
    case newNote
    case newFolder
    case addFeed
    case renameFeed(id: String)
    case moveTo
}

/// Built-in OPML subscription import sources offered inside `Add Feed`.
enum FeedImportAction: String, Equatable, Hashable, Sendable {
    case netNewsWire
    case opmlFile

    var title: String {
        switch self {
        case .netNewsWire: return "Import from NetNewsWire"
        case .opmlFile: return "Import OPML File…"
        }
    }

    var subtitle: String {
        switch self {
        case .netNewsWire: return "Reads On My Mac subscriptions"
        case .opmlFile: return "Choose a .opml or .xml subscription list"
        }
    }

    var actionLabel: String {
        switch self {
        case .netNewsWire: return "Import"
        case .opmlFile: return "Choose…"
        }
    }

    var icon: String {
        switch self {
        case .netNewsWire: return "tray.and.arrow.down"
        case .opmlFile: return "doc.badge.plus"
        }
    }
}

/// Configuration for an active inline prompt token in the command palette.
struct PalettePrompt: Equatable, Sendable {
    let kind: PalettePromptKind
    let title: String
    let placeholder: String
    let note: String?

    init(kind: PalettePromptKind, title: String, placeholder: String, note: String? = nil) {
        self.kind = kind
        self.title = title
        self.placeholder = placeholder
        self.note = note
    }
}

/// Mutable state of the command palette: query, active prompt token, inline refusal, and row selection.
@MainActor @Observable
final class PaletteState {
    var query: String
    var activePrompt: PalettePrompt?
    var refusal: String?
    var selection = 0

    init(initialPrompt: PalettePrompt? = nil, initialQuery: String = "") {
        self.activePrompt = initialPrompt
        self.query = initialQuery
    }

    func enter(_ prompt: PalettePrompt, initialQuery: String = "") {
        activePrompt = prompt
        query = initialQuery
        refusal = nil
        selection = 0
    }

    func updateQuery(_ value: String) {
        query = value
        refusal = nil
        selection = 0
    }

    /// Shows an inline refusal warning without dismissing the palette or clearing the prompt.
    func refuse(_ message: String) {
        refusal = message
    }

    /// Exits the active prompt back to the main palette when Backspace is pressed on an empty query.
    /// Returns true if the event was handled.
    func handleBackspace() -> Bool {
        guard activePrompt != nil, query.isEmpty else { return false }
        activePrompt = nil
        refusal = nil
        selection = 0
        return true
    }

    /// Exits the active prompt back to the main palette. Returns true if a prompt was exited;
    /// returns false when already in the main palette so the caller can dismiss the panel.
    func handleEscape() -> Bool {
        guard activePrompt != nil else { return false }
        activePrompt = nil
        query = ""
        refusal = nil
        selection = 0
        return true
    }
}

/// A command that the palette lists, with the shortcut of its menu item.
struct PaletteCommand: Identifiable {
    var id: String { title }
    let title: String
    let shortcut: String
    let prompt: PalettePrompt?
    let run: () -> Void

    init(title: String, shortcut: String, prompt: PalettePrompt? = nil, run: @escaping () -> Void) {
        self.title = title
        self.shortcut = shortcut
        self.prompt = prompt
        self.run = run
    }
}

/// Callbacks supplied by `CommandRunner` to execute tokenized prompt actions and open chosen results.
struct PaletteActions {
    let openDiskFile: (String) -> Void
    let openSearchHit: (SearchHit) -> Void
    let openNode: (Node) -> Void
    let openNewBrowser: () -> Void
    let folderNodes: () -> [Node]
    let moveTargets: (String) -> [FileTarget]
    let feedSuggestions: () -> [Suggestion]
    let isSubscribedFeed: (String) -> Bool
    let scanHistoryIfStale: () -> Void
    let ignoreSuggestion: (Suggestion) -> Void
    let subscribeFeed: (String, String?, String?) -> Void
    let importFeeds: (FeedImportAction) -> Void
    let discoverFeeds: (String) async throws -> [FeedDiscovery.Found]
    /// What the scan of the browser history does now, such as a scan or an error. Nil while it rests.
    let historyStatus: () -> String?
    /// Returns nil on success (dismissing the palette), or a refusal message to show inline.
    let submitPrompt: (PalettePromptKind, String, PaletteResults.Row?) -> String?
}

/// The command palette over a paper: `⌘P` (Go to File) and `⇧⌘P` (Command Palette).
@MainActor
final class CommandPaletteController {
    private var panel: PalettePanel?
    /// The state of the palette on the screen, so a second shortcut switches its mode in place.
    private var state: PaletteState?
    private let database: PiperDatabase?
    private let library: Library
    private let files: FileEditor
    private let favicons: FaviconStore

    init(database: PiperDatabase?, library: Library, files: FileEditor, favicons: FaviconStore) {
        self.database = database
        self.library = library
        self.files = files
        self.favicons = favicons
    }

    /// Closes the palette when it shows the same mode, or switches it in place to the other mode.
    func toggle(over window: NSWindow, initialPrompt: PalettePrompt? = nil, initialQuery: String = "",
                commands: [PaletteCommand], actions: PaletteActions) {
        if let panel, panel.isVisible, let state {
            if state.activePrompt?.kind == initialPrompt?.kind {
                close()
            } else if let initialPrompt {
                state.enter(initialPrompt, initialQuery: initialQuery)
            } else {
                _ = state.handleEscape()
                state.updateQuery(initialQuery)
            }
            return
        }
        present(over: window, initialPrompt: initialPrompt, initialQuery: initialQuery, commands: commands, actions: actions)
    }

    func present(over window: NSWindow, initialPrompt: PalettePrompt? = nil, initialQuery: String = "",
                 commands: [PaletteCommand], actions: PaletteActions) {
        if let panel, panel.isVisible {
            close()
        }
        let panel = PalettePanel(contentRect: NSRect(origin: .zero, size: CommandPaletteController.Metrics.size),
                                 styleMask: [.borderless, .fullSizeContentView], backing: .buffered, defer: false)
        panel.isFloatingPanel = true
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.isReleasedWhenClosed = false
        panel.onResign = { [weak self] in self?.close() }
        let state = PaletteState(initialPrompt: initialPrompt, initialQuery: initialQuery)
        self.state = state
        let view = CommandPaletteView(
            state: state,
            database: database,
            library: library,
            files: files,
            favicons: favicons,
            commands: commands,
            actions: actions,
            close: { [weak self] in self?.close() }
        )
        panel.contentView = NSHostingView(rootView: view)
        panel.setFrameOrigin(Self.origin(over: window.frame,
                                         visible: (window.screen ?? NSScreen.main)?.visibleFrame))
        window.addChildWindow(panel, ordered: .above)
        panel.makeKey()
        self.panel = panel
    }

    /// The origin of the palette near the top of the window, inside the visible part of the screen.
    static func origin(over frame: NSRect, visible: NSRect?) -> NSPoint {
        let size = Metrics.size
        let x = frame.midX - size.width / 2
        let y = frame.maxY - Metrics.topInset - size.height
        guard let visible else { return NSPoint(x: x, y: y) }
        return NSPoint(x: min(max(x, visible.minX), visible.maxX - size.width),
                       y: min(max(y, visible.minY), visible.maxY - size.height))
    }

    func close() {
        state = nil
        guard let panel else { return }
        self.panel = nil
        panel.onResign = nil
        panel.parent?.removeChildWindow(panel)
        panel.orderOut(nil)
    }
}

extension CommandPaletteController {
    enum Metrics {
        static let size = NSSize(width: 560, height: 396)
        static let topInset: CGFloat = 90
        static let cornerRadius: CGFloat = 12
        static let queryFontSize = PiperTheme.PaperSize.row
        static let fileLimit = 20
        static let searchHitLimit = 20
        static let contentFileLimit = 50
        static let commandLimit = 6
        static let recentLimit = 8
        static let textInset: CGFloat = 14
        static let rowInset = textInset - PickRow.Metrics.horizontalPadding
        static let queryVerticalPadding: CGFloat = 12
        static let querySpacing: CGFloat = 8
        static let tokenPadding = EdgeInsets(top: 3, leading: 9, bottom: 3, trailing: 9)
        static let tokenRadius: CGFloat = 6
        static let noteBottomPadding: CGFloat = 8
        static let refusalSpacing: CGFloat = 6
        static let refusalVerticalPadding: CGFloat = 8
        static let refusalFill = PiperTheme.danger.opacity(0.1)
        static let listVerticalPadding: CGFloat = 4
        static let sectionTop: CGFloat = 8
        static let sectionBottom: CGFloat = 3
        static let lineSearchDelay = Duration.milliseconds(150)
        static let feedDiscoveryDelay = Duration.milliseconds(280)
    }
}

/// A borderless panel that takes the keyboard, and closes when it loses it.
private final class PalettePanel: NSPanel {
    var onResign: (() -> Void)?
    override var canBecomeKey: Bool { true }
    override func resignKey() {
        super.resignKey()
        onResign?()
    }
}

/// The commands that the reader ran last, newest first.
enum PaletteRecents {
    static func titles(_ defaults: UserDefaults = .standard) -> [String] {
        defaults.stringArray(forKey: AppDefaults.Key.paletteRecents) ?? []
    }

    static func add(_ title: String, _ defaults: UserDefaults = .standard) {
        var titles = titles(defaults).filter { $0 != title }
        titles.insert(title, at: 0)
        defaults.set(Array(titles.prefix(CommandPaletteController.Metrics.recentLimit)), forKey: AppDefaults.Key.paletteRecents)
    }
}

/// The rows of the palette for a query. The view and the tests share it.
struct PaletteResults {
    enum Row: Identifiable {
        case searchHit(SearchHit)
        case node(Node)
        case file(VaultFile)
        case line(VaultFile, PaletteSearch.Excerpt)
        case command(PaletteCommand)
        case target(FileTarget)
        case discoveredFeed(FeedDiscovery.Found, subscribed: Bool)
        case feedSuggestion(Suggestion)
        case feedImport(FeedImportAction)
        case newBrowser

        var id: String {
            switch self {
            case .searchHit(let hit): return "hit:\(hit.kind.rawValue):\(hit.refID)"
            case .node(let node): return "node:\(node.id)"
            case .file(let file): return "file:" + file.id
            case .line(let file, let excerpt): return "line:\(file.id):\(excerpt.line)"
            case .command(let command): return "command:" + command.title
            case .target(let target): return "target:\(target.title):\(target.detail)"
            case .discoveredFeed(let found, _): return "discovered:\(found.url)"
            case .feedSuggestion(let site): return "suggestion:\(site.host)"
            case .feedImport(let action): return "import:\(action.rawValue)"
            case .newBrowser: return "action:new-browser"
            }
        }
    }

    var hits: [Row] = []
    var files: [Row] = []
    var folders: [Row] = []
    var lines: [Row] = []
    var commands: [Row] = []
    var targets: [Row] = []
    var discovered: [Row] = []
    var suggestions: [Row] = []
    var imports: [Row] = []
    var all: [Row] { hits + files + folders + lines + commands + targets + discovered + suggestions + imports }

    /// Ranks disk files and commands in the main palette. `recent` lists files to show first when empty.
    static func rank(_ query: String, files: [VaultFile], recent: [String], commands: [PaletteCommand],
                     recentCommands: [String]) -> PaletteResults {
        var results = PaletteResults()
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix("/") {
            let text = String(trimmed.dropFirst())
            results.commands = rankCommands(text, commands, recent: recentCommands).map(Row.command)
            return results
        }
        if trimmed.isEmpty {
            let byID = Dictionary(files.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            results.files = recent.compactMap { byID[$0] }.prefix(CommandPaletteController.Metrics.fileLimit).map(Row.file)
            results.commands = rankCommands("", commands, recent: recentCommands)
                .prefix(CommandPaletteController.Metrics.commandLimit)
                .map(Row.command)
            return results
        }
        var scored: [(file: VaultFile, score: Double)] = []
        for file in files {
            let score = PaletteSearch.score(trimmed, path: file.id, title: file.title)
            if score > 0 { scored.append((file, score)) }
        }
        scored.sort { first, second in
            if first.score != second.score { return first.score > second.score }
            return first.file.id.localizedStandardCompare(second.file.id) == .orderedAscending
        }
        results.files = scored.prefix(CommandPaletteController.Metrics.fileLimit).map { Row.file($0.file) }
        results.commands = rankCommands(trimmed, commands, recent: recentCommands)
            .filter { PaletteSearch.score(trimmed, $0.title) >= 0.75 }
            .prefix(CommandPaletteController.Metrics.commandLimit)
            .map(Row.command)
        return results
    }

    /// Searches FTS5 (`PiperDatabase.search`), mounted disk files, folders, and `New Browser`
    /// for the `Go to File` tokenized prompt.
    static func goToFile(_ query: String, database: PiperDatabase?, files: [VaultFile],
                         folders: [Node], recent: [String]) -> PaletteResults {
        var results = PaletteResults()
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            let byID = Dictionary(files.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            results.files = recent.compactMap { byID[$0] }.prefix(CommandPaletteController.Metrics.fileLimit).map(Row.file)
            results.folders = Array(folders.prefix(CommandPaletteController.Metrics.fileLimit)).map(Row.node) + [.newBrowser]
            return results
        }
        if let database, let fts = ftsQuery(for: trimmed),
           let searchHits = try? database.search(fts, limit: CommandPaletteController.Metrics.searchHitLimit) {
            results.hits = searchHits.map(Row.searchHit)
        }
        var scoredFiles: [(file: VaultFile, score: Double)] = []
        for file in files {
            let score = PaletteSearch.score(trimmed, path: file.id, title: file.title)
            if score > 0 { scoredFiles.append((file, score)) }
        }
        scoredFiles.sort { lhs, rhs in
            if lhs.score != rhs.score { return lhs.score > rhs.score }
            return lhs.file.id.localizedStandardCompare(rhs.file.id) == .orderedAscending
        }
        results.files = scoredFiles.prefix(CommandPaletteController.Metrics.fileLimit).map { Row.file($0.file) }

        var scoredFolders: [(node: Node, score: Double)] = []
        for folder in folders {
            let score = PaletteSearch.score(trimmed, folder.title)
            if score > 0 { scoredFolders.append((folder, score)) }
        }
        scoredFolders.sort { $0.score > $1.score }
        var folderRows = scoredFolders.prefix(CommandPaletteController.Metrics.fileLimit).map { Row.node($0.node) }
        if PaletteSearch.score(trimmed, "New Browser") > 0 {
            folderRows.append(.newBrowser)
        }
        results.folders = folderRows
        return results
    }

    /// Builds the rows for the `Add Feed` prompt: history suggestions and OPML actions when empty,
    /// or discovered site feeds when typing an address.
    static func addFeed(_ query: String, discovered: [FeedDiscovery.Found], suggestions: [Suggestion],
                        isSubscribed: (String) -> Bool) -> PaletteResults {
        var results = PaletteResults()
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            results.suggestions = suggestions.map(Row.feedSuggestion)
            results.imports = [.feedImport(.netNewsWire), .feedImport(.opmlFile)]
        } else {
            results.discovered = discovered.map { Row.discoveredFeed($0, subscribed: isSubscribed($0.url)) }
        }
        return results
    }

    /// The home page of the site that an Add Feed address names, such as `https://example.com` for `example.com/blog`.
    static func siteHome(_ address: String) -> String? {
        let trimmed = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let withScheme = trimmed.contains("://") ? trimmed : "https://" + trimmed
        guard let url = URL(string: withScheme), let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = url.host, !host.isEmpty else { return nil }
        return scheme + "://" + host + (url.port.map { ":\($0)" } ?? "")
    }

    /// True when `query` looks like a host or URL worth probing with `FeedDiscovery`.
    static func looksLikeFeedCandidate(_ query: String) -> Bool {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains(where: \.isWhitespace) else { return false }
        return trimmed.contains(".") || trimmed.hasPrefix("http://localhost") || trimmed.hasPrefix("https://localhost")
    }

    /// Converts free-form user text into a safe FTS5 prefix query.
    static func ftsQuery(for query: String) -> String? {
        let tokens = query
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
        guard !tokens.isEmpty else { return nil }
        return tokens.map { "\"\($0)\"*" }.joined(separator: " ")
    }

    /// The lines in the text files that hold the query. A file of which the scan
    /// kept only the header is read from `vault`.
    nonisolated static func lines(_ query: String, in files: [VaultFile], vault: Vault? = nil) -> [Row] {
        var rows: [Row] = []
        var fileCount = 0
        for file in files where file.isText {
            guard fileCount < CommandPaletteController.Metrics.contentFileLimit else { break }
            let body = file.isHeaderOnly ? (vault.flatMap { try? $0.file(file.id).body } ?? "") : file.body
            let excerpts = PaletteSearch.excerpts(of: query, in: body)
            if excerpts.isEmpty { continue }
            fileCount += 1
            rows += excerpts.map { Row.line(file, $0) }
        }
        return rows
    }

    private static func rankCommands(_ query: String, _ commands: [PaletteCommand], recent: [String]) -> [PaletteCommand] {
        var scored: [(command: PaletteCommand, score: Double, recency: Int)] = []
        for command in commands {
            let score = PaletteSearch.score(query, command.title)
            if score > 0 { scored.append((command, score, recent.firstIndex(of: command.title) ?? Int.max)) }
        }
        scored.sort { first, second in
            if first.score != second.score { return first.score > second.score }
            return first.recency < second.recency
        }
        return scored.map(\.command)
    }
}

/// What the results of the palette depend on.
private struct ResultsKey: Equatable {
    let query: String
    let prompt: PalettePrompt?
    let lines: [String]
    let discovered: [String]
    let suggestionRevision: Int
    let fileCount: Int
    let folderCount: Int
}

/// Holds the last results of the palette. A change to it draws nothing again.
private final class ResultsCache {
    var key: ResultsKey?
    var value: PaletteResults?
}

private struct CommandPaletteView: View {
    @Bindable var state: PaletteState
    let database: PiperDatabase?
    let library: Library
    let files: FileEditor
    let favicons: FaviconStore
    let commands: [PaletteCommand]
    let actions: PaletteActions
    let close: () -> Void

    @State private var lines: [PaletteResults.Row] = []
    @State private var discoveredFeeds: [FeedDiscovery.Found] = []
    @State private var discovering = false
    /// The address that the last search for feeds read, so an empty result says so.
    @State private var searchedAddress: String?
    @State private var suggestionRevision = 0
    /// The last results. A move of the selection draws the palette again, and it must not search again.
    @State private var resultsCache = ResultsCache()
    @FocusState private var focused: Bool

    private typealias Metrics = CommandPaletteController.Metrics

    private var results: PaletteResults {
        let key = ResultsKey(
            query: state.query, prompt: state.activePrompt, lines: lines.map(\.id),
            discovered: discoveredFeeds.map(\.url), suggestionRevision: suggestionRevision,
            fileCount: library.files.count, folderCount: library.folders.count
        )
        if let cached = resultsCache.value, resultsCache.key == key { return cached }
        let value = searchResults
        resultsCache.key = key
        resultsCache.value = value
        return value
    }

    private var searchResults: PaletteResults {
        if let prompt = state.activePrompt {
            switch prompt.kind {
            case .goToFile:
                return PaletteResults.goToFile(
                    state.query,
                    database: database,
                    files: library.files,
                    folders: actions.folderNodes(),
                    recent: files.workspace.history.reversed().map(\.path)
                )
            case .moveTo:
                var res = PaletteResults()
                res.targets = actions.moveTargets(state.query).map(PaletteResults.Row.target)
                return res
            case .addFeed:
                return PaletteResults.addFeed(
                    state.query,
                    discovered: discoveredFeeds,
                    suggestions: actions.feedSuggestions(),
                    isSubscribed: actions.isSubscribedFeed
                )
            case .newNote, .newFolder, .renameFeed:
                return PaletteResults()
            }
        }
        var res = PaletteResults.rank(
            state.query,
            files: library.files,
            recent: files.workspace.history.reversed().map(\.path),
            commands: commands,
            recentCommands: PaletteRecents.titles()
        )
        res.lines = lines
        return res
    }

    private var placeholder: String {
        state.activePrompt?.placeholder ?? "Search files, or type / for commands"
    }

    var body: some View {
        let currentResults = results
        let rows = currentResults.all
        VStack(alignment: .leading, spacing: 0) {
            searchBar(rows: rows)
            if let note = state.activePrompt?.note {
                Text(note)
                    .font(PiperTheme.paperUI(.body))
                    .foregroundStyle(PiperTheme.paperFaint)
                    .padding(.horizontal, Metrics.textInset)
                    .padding(.bottom, Metrics.noteBottomPadding)
            }
            if let refusal = state.refusal {
                HStack(spacing: Metrics.refusalSpacing) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(PiperTheme.danger)
                    Text(refusal)
                        .font(PiperTheme.paperUI(.body))
                        .foregroundStyle(PiperTheme.danger)
                        .lineLimit(2)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, Metrics.textInset)
                .padding(.vertical, Metrics.refusalVerticalPadding)
                .background(Metrics.refusalFill)
            }
            Divider()
            ScrollViewReader { proxy in
                ScrollView {
                    let hitOffset = 0
                    let fileOffset = currentResults.hits.count
                    let folderOffset = fileOffset + currentResults.files.count
                    let lineOffset = folderOffset + currentResults.folders.count
                    let commandOffset = lineOffset + currentResults.lines.count
                    let targetOffset = commandOffset + currentResults.commands.count
                    let discoveredOffset = targetOffset + currentResults.targets.count
                    let suggestionOffset = discoveredOffset + currentResults.discovered.count
                    let importOffset = suggestionOffset + currentResults.suggestions.count
                    LazyVStack(alignment: .leading, spacing: 0) {
                        section("Library", currentResults.hits, offset: hitOffset)
                        section("Files", currentResults.files, offset: fileOffset)
                        section("Folders", currentResults.folders, offset: folderOffset)
                        section("Lines", currentResults.lines, offset: lineOffset)
                        section("Commands", currentResults.commands, offset: commandOffset)
                        section("Destinations", currentResults.targets, offset: targetOffset)
                        section("Feeds Found", currentResults.discovered, offset: discoveredOffset)
                        if state.activePrompt?.kind == .addFeed, state.query.isEmpty, let status = actions.historyStatus() {
                            Text(status)
                                .font(PiperTheme.paperUI(.body))
                                .foregroundStyle(PiperTheme.paperMuted)
                                .lineLimit(2)
                                .padding(Metrics.textInset)
                        }
                        section("Sites You Read Often", currentResults.suggestions, offset: suggestionOffset)
                        section("Import Subscriptions", currentResults.imports, offset: importOffset)

                        if rows.isEmpty, showsEmptyLabel {
                            Text(emptyMessage)
                                .foregroundStyle(PiperTheme.paperMuted)
                                .padding(Metrics.textInset)
                        }
                    }
                    .padding(.vertical, Metrics.listVerticalPadding)
                }
                .onChange(of: state.selection) { _, value in
                    if rows.indices.contains(value) { proxy.scrollTo(rows[value].id) }
                }
            }
        }
        .frame(width: Metrics.size.width, height: Metrics.size.height)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: Metrics.cornerRadius))
        .overlay(RoundedRectangle(cornerRadius: Metrics.cornerRadius).strokeBorder(.separator))
        .onAppear {
            focused = true
            if state.activePrompt?.kind == .addFeed {
                actions.scanHistoryIfStale()
            }
        }
        .onChange(of: state.activePrompt) { _, prompt in
            discoveredFeeds = []
            discovering = false
            if prompt?.kind == .addFeed {
                actions.scanHistoryIfStale()
            }
        }
        .onChange(of: state.query) { _, _ in
            state.refusal = nil
            state.selection = 0
            discoveredFeeds = []
        }
        .task(id: "\(state.activePrompt?.title ?? "")|\(state.query)") {
            lines = []
            if state.activePrompt?.kind == .addFeed {
                let text = state.query.trimmingCharacters(in: .whitespacesAndNewlines)
                guard PaletteResults.looksLikeFeedCandidate(text) else {
                    discovering = false
                    return
                }
                try? await Task.sleep(for: Metrics.feedDiscoveryDelay)
                guard !Task.isCancelled else { return }
                discovering = true
                let found = try? await actions.discoverFeeds(text)
                guard !Task.isCancelled else { return }
                discovering = false
                searchedAddress = text
                if let found {
                    discoveredFeeds = found
                }
                return
            }
            guard state.activePrompt == nil else { return }
            let text = state.query.trimmingCharacters(in: .whitespaces)
            guard text.count >= PaletteSearch.minimumQueryLength, !text.hasPrefix("/") else { return }
            try? await Task.sleep(for: Metrics.lineSearchDelay)
            guard !Task.isCancelled else { return }
            let diskFiles = library.files
            let vault = library.vault
            let found = await Task.detached { PaletteResults.lines(text, in: diskFiles, vault: vault) }.value
            if !Task.isCancelled { lines = found }
        }
    }

    private func searchBar(rows: [PaletteResults.Row]) -> some View {
        HStack(spacing: Metrics.querySpacing) {
            if let prompt = state.activePrompt {
                Text(prompt.title)
                    .font(PiperTheme.paperUI(.body, weight: .semibold))
                    .foregroundStyle(PiperTheme.onAccent)
                    .padding(Metrics.tokenPadding)
                    .background(PiperTheme.indigo, in: RoundedRectangle(cornerRadius: Metrics.tokenRadius, style: .continuous))
                    .fixedSize()
            }
            TextField(placeholder, text: $state.query)
                .textFieldStyle(.plain)
                .font(PiperTheme.paperUI(Metrics.queryFontSize))
                .focused($focused)
                .onKeyPress(.downArrow) { move(1, in: rows); return .handled }
                .onKeyPress(.upArrow) { move(-1, in: rows); return .handled }
                .onKeyPress(.delete) {
                    state.handleBackspace() ? .handled : .ignored
                }
                .onKeyPress(.escape) {
                    if !state.handleEscape() { close() }
                    return .handled
                }
                .onSubmit {
                    submit(selected: rows.indices.contains(state.selection) ? rows[state.selection] : nil)
                }
            if discovering {
                ProgressView().controlSize(.small)
            }
        }
        .padding(.horizontal, Metrics.textInset)
        .padding(.vertical, Metrics.queryVerticalPadding)
    }

    private var showsEmptyLabel: Bool {
        guard let prompt = state.activePrompt else { return true }
        switch prompt.kind {
        case .goToFile, .moveTo: return true
        case .addFeed:
            return !state.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !discovering
        case .newNote, .newFolder, .renameFeed:
            return false
        }
    }

    private var emptyMessage: String {
        if let prompt = state.activePrompt {
            switch prompt.kind {
            case .goToFile: return state.query.isEmpty ? "Type to search notes, articles, and files." : "No matching files."
            case .moveTo: return "No matching destinations."
            case .addFeed:
                let address = state.query.trimmingCharacters(in: .whitespacesAndNewlines)
                return searchedAddress == address ? "Piper found no feed at this address." : "Press Return to search this site for feeds."
            default: return ""
            }
        }
        return state.query.isEmpty ? "Type to find a file." : "No results"
    }

    @ViewBuilder
    private func section(_ title: String, _ rows: [PaletteResults.Row], offset: Int) -> some View {
        if !rows.isEmpty {
            Text(title)
                .font(PiperTheme.paperUI(.body, weight: .semibold))
                .foregroundStyle(PiperTheme.paperMuted)
                .padding(.horizontal, Metrics.textInset)
                .padding(.top, Metrics.sectionTop)
                .padding(.bottom, Metrics.sectionBottom)
            ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                PaletteRow(
                    row: row,
                    selected: offset + index == state.selection,
                    favicons: favicons,
                    ignoreSuggestion: { site in
                        actions.ignoreSuggestion(site)
                        suggestionRevision += 1
                    }
                )
                .padding(.horizontal, Metrics.rowInset)
                .id(row.id)
                .contentShape(Rectangle())
                .onTapGesture { submit(selected: row) }
            }
        }
    }

    private func move(_ step: Int, in rows: [PaletteResults.Row]) {
        guard !rows.isEmpty else { return }
        state.selection = (state.selection + step + rows.count) % rows.count
    }

    private func submit(selected: PaletteResults.Row?) {
        if let prompt = state.activePrompt {
            switch prompt.kind {
            case .goToFile:
                if let selected { choose(selected) }
                return
            case .addFeed:
                if let selected {
                    choose(selected)
                    return
                }
                submitAddFeedDiscovery()
                return
            default:
                if let refusal = actions.submitPrompt(prompt.kind, state.query, selected) {
                    state.refuse(refusal)
                } else {
                    close()
                }
                return
            }
        }
        if let selected { choose(selected) }
    }

    private func submitAddFeedDiscovery() {
        let trimmed = state.query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            state.refuse("Enter a site domain or feed URL.")
            return
        }
        guard !discovering else { return }
        discovering = true
        state.refusal = nil
        Task { @MainActor in
            do {
                let found = try await actions.discoverFeeds(trimmed)
                discovering = false
                searchedAddress = trimmed
                if found.isEmpty {
                    state.refuse("Piper found no feed at this address.")
                } else if found.count == 1, let single = found.first {
                    if actions.isSubscribedFeed(single.url) {
                        state.refuse("Already subscribed to this feed.")
                    } else {
                        actions.subscribeFeed(single.url, single.title, PaletteResults.siteHome(trimmed))
                        close()
                    }
                } else {
                    discoveredFeeds = found
                    state.selection = 0
                }
            } catch {
                discovering = false
                state.refuse(error.localizedDescription)
            }
        }
    }

    private func choose(_ row: PaletteResults.Row) {
        switch row {
        case .searchHit(let hit):
            close()
            actions.openSearchHit(hit)
        case .node(let node):
            close()
            actions.openNode(node)
        case .file(let file), .line(let file, _):
            close()
            actions.openDiskFile(file.id)
        case .newBrowser:
            close()
            actions.openNewBrowser()
        case .discoveredFeed(let found, let subscribed):
            if subscribed {
                state.refuse("Already subscribed to this feed.")
            } else {
                actions.subscribeFeed(found.url, found.title, PaletteResults.siteHome(state.query))
                close()
            }
        case .feedSuggestion(let site):
            guard let feedURL = site.feedURL else { return }
            actions.subscribeFeed(feedURL, site.title, "https://" + site.host)
            close()
        case .feedImport(let action):
            close()
            actions.importFeeds(action)
        case .target:
            if let prompt = state.activePrompt,
               let refusal = actions.submitPrompt(prompt.kind, state.query, row) {
                state.refuse(refusal)
            } else {
                close()
            }
        case .command(let command):
            PaletteRecents.add(command.title)
            if let prompt = command.prompt {
                state.enter(prompt)
            } else {
                close()
                command.run()
            }
        }
    }
}

private struct PaletteRow: View {
    let row: PaletteResults.Row
    let selected: Bool
    let favicons: FaviconStore
    var ignoreSuggestion: ((Suggestion) -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.lineSpacing) {
            HStack(spacing: Metrics.spacing) {
                leadingMark
                VStack(alignment: .leading, spacing: Metrics.subtitleSpacing) {
                    Text(title).lineLimit(1)
                    if let subtitle {
                        Text(subtitle)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .font(PiperTheme.paperUI(.body))
                            .foregroundStyle(PickRow.secondary(selected, otherwise: PiperTheme.paperMuted))
                    }
                }
                Spacer(minLength: Metrics.spacing)
                if case .feedSuggestion(let site) = row, let ignoreSuggestion {
                    Button("Ignore") { ignoreSuggestion(site) }
                        .buttonStyle(.borderless)
                        .foregroundStyle(PickRow.secondary(selected, otherwise: PiperTheme.paperMuted))
                }
                Text(detail)
                    .lineLimit(1)
                    .foregroundStyle(PickRow.secondary(selected, otherwise: detailTint))
            }
            if case .line(_, let excerpt) = row {
                Text(highlighted(excerpt))
                    .lineLimit(1)
                    .font(PiperTheme.paperUI(.body))
                    .foregroundStyle(PickRow.secondary(selected, otherwise: PiperTheme.paperMuted))
                    .padding(.leading, Metrics.iconWidth + Metrics.spacing)
            }
        }
        .font(PiperTheme.paperUI(.body))
        .pickRow(chosen: selected)
    }

    @ViewBuilder
    private var leadingMark: some View {
        switch row {
        case .feedSuggestion(let site):
            SiteIcon(favicons: favicons, host: site.host, title: site.title ?? site.host, side: Metrics.iconWidth)
        case .discoveredFeed(let found, _):
            let host = URL(string: found.url).flatMap(Site.init)?.key ?? found.url
            SiteIcon(favicons: favicons, host: host, title: found.title ?? host, side: Metrics.iconWidth)
        default:
            Image(systemName: icon)
                .frame(width: Metrics.iconWidth)
                .foregroundStyle(selected ? PiperTheme.onAccent : PiperTheme.paperMuted)
        }
    }

    private var icon: String {
        switch row {
        case .searchHit(let hit): return hit.kind == .note ? "doc.text" : "newspaper"
        case .node(let node): return node.isFolder ? "folder" : "doc.text"
        case .file: return "doc.text"
        case .line: return "text.magnifyingglass"
        case .command: return "command"
        case .target(let target):
            switch target {
            case .noteFolder: return "folder"
            case .folder: return "folder.badge.plus"
            case .file: return "doc.append"
            }
        case .discoveredFeed, .feedSuggestion:
            return "dot.radiowaves.up.forward"
        case .feedImport(let action):
            return action.icon
        case .newBrowser:
            return "globe"
        }
    }

    private var title: String {
        switch row {
        case .searchHit(let hit): return hit.title.isEmpty ? hit.body : hit.title
        case .node(let node): return node.title
        case .file(let file), .line(let file, _): return file.title
        case .command(let command): return command.title
        case .target(let target): return target.title
        case .discoveredFeed(let found, _): return found.title ?? found.url
        case .feedSuggestion(let site): return site.title ?? site.host
        case .feedImport(let action): return action.title
        case .newBrowser: return "New Browser"
        }
    }

    private var subtitle: String? {
        switch row {
        case .discoveredFeed(let found, _):
            return [found.url, found.format, found.articles.map { "\($0) posts" }]
                .compactMap { $0 }
                .joined(separator: " · ")
        case .feedSuggestion(let site):
            return "\(site.host) · \(site.visits) \(site.visits == 1 ? "visit" : "visits")"
        case .feedImport(let action):
            return action.subtitle
        default:
            return nil
        }
    }

    private var detail: String {
        switch row {
        case .searchHit(let hit): return hit.kind == .note ? "Note" : "Article"
        case .node(let node): return node.subtitle ?? "Folder"
        case .file(let file), .line(let file, _):
            let folder = (file.id as NSString).deletingLastPathComponent
            return folder.isEmpty ? "" : folder
        case .command(let command): return command.shortcut
        case .target(let target): return target.detail
        case .discoveredFeed(_, let subscribed): return subscribed ? "Added" : "Subscribe"
        case .feedSuggestion: return "Subscribe"
        case .feedImport(let action): return action.actionLabel
        case .newBrowser: return "Action"
        }
    }

    private var detailTint: Color {
        switch row {
        case .discoveredFeed(_, let subscribed):
            return subscribed ? PiperTheme.paperFaint : PiperTheme.brand
        case .feedSuggestion, .feedImport:
            return PiperTheme.brand
        default:
            return PiperTheme.paperMuted
        }
    }

    private func highlighted(_ excerpt: PaletteSearch.Excerpt) -> AttributedString {
        var text = AttributedString(excerpt.text)
        if let lower = AttributedString.Index(excerpt.match.lowerBound, within: text),
           let upper = AttributedString.Index(excerpt.match.upperBound, within: text) {
            text[lower..<upper].inlinePresentationIntent = .stronglyEmphasized
        }
        return text
    }
}

extension PaletteRow {
    enum Metrics {
        static let iconWidth: CGFloat = 18
        static let spacing: CGFloat = 8
        static let lineSpacing: CGFloat = 2
        static let subtitleSpacing: CGFloat = 1
    }
}
