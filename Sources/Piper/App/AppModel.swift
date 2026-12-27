import Agents
import AppKit
import Feeds
import Notes
import Observation
import PiperCore
import PiperDatabase
import UniformTypeIdentifiers
import Vault

@MainActor @Observable
final class AppModel {
    /// The messages that the toast shows.
    let messages: Messages
    /// The single SQLite database backing feeds, notes, cached pages, and sessions.
    let database: PiperDatabase?
    let notes: NotesStore
    /// The undo stack of the app. Edit > Undo, Command-Z, and the Undo button of Today use it.
    var undoManager: UndoManager { notes.undoManager }
    let agents: AgentSettings
    /// The folders with skills, which Send runs.
    let skills: SkillFolders
    let send: Send
    /// The subscriptions and their articles.
    let feeds: FeedStore
    /// State changes, open in the browser, copy link, and save as file for articles.
    let articleActions: ArticleActions
    /// The icon of each site, for the rows of Today and Feeds.
    let favicons: FaviconStore
    /// The sites of browser history and their feeds.
    let siteScan: SiteScan
    /// The tab (Reader or Web) of each open article.
    let articleTabs: ArticleTabs
    /// The one way for a part of the model to open a paper.
    let papers: PaperOpener

    // MARK: - Folders and files

    let library: Library
    let files: FileEditor

    // MARK: - Notes

    var noteEdits: [UUID: NoteEditSession] = [:]
    var composerDraft: String {
        didSet { preferences.set(composerDraft, forKey: AppDefaults.Key.composerDraft) }
    }
    var captureShortcut: CaptureShortcut {
        didSet {
            preferences.set(captureShortcut.rawValue, forKey: AppDefaults.Key.captureShortcut)
            captureShortcutChanged?()
        }
    }
    @ObservationIgnored var captureShortcutChanged: (() -> Void)?

    // MARK: - Sessions

    /// What the session card works with. The focused reader paper sets it.
    var actionTarget = SkillTarget.folder
    /// The session that the session card and the Sessions list show. Nil starts a new session.
    var selectedSession: UUID?
    /// The pill, the card, or the detached panel. The choice survives a restart.
    var sessionPresentation: SessionPresentation {
        didSet {
            preferences.set(sessionPresentation.rawValue, forKey: AppDefaults.Key.sessionPresentation)
            if oldValue != sessionPresentation { sessionPresentationChanged?(sessionPresentation) }
        }
    }
    /// Opens or closes the detached panel when the presentation changes.
    @ObservationIgnored var sessionPresentationChanged: ((SessionPresentation) -> Void)?

    /// The preferences of every key that the model and its parts keep.
    @ObservationIgnored let preferences: UserDefaults

    /// - Parameters:
    ///   - database: A custom `PiperDatabase` instance (for tests). When nil, opens `databaseURL`
    ///     or the default `DataFolder.databaseURL` after running legacy migration if needed.
    ///   - databaseURL: A custom database file URL (for tests). Also isolates favicons into a temp directory.
    ///   - feeds: A custom `FeedStore` (for tests). When nil, shares the opened `PiperDatabase`.
    init(database: PiperDatabase? = nil, databaseURL: URL? = nil, wikiPath: String? = nil,
         preferences: UserDefaults = .standard, feeds: FeedStore? = nil) {
        self.preferences = preferences
        let messages = Messages()
        self.messages = messages
        composerDraft = preferences.string(forKey: AppDefaults.Key.composerDraft) ?? ""
        sessionPresentation = SessionPresentation(rawValue: preferences.string(forKey: AppDefaults.Key.sessionPresentation) ?? "") ?? .pill
        articleTabs = ArticleTabs(preferences: preferences)
        let papers = PaperOpener()
        self.papers = papers
        let open: (PaperItem) -> Void = { papers.open($0) }

        let isIsolated = database != nil || databaseURL != nil
        let openedDatabase: PiperDatabase?
        if let database {
            openedDatabase = database
        } else {
            let targetURL = databaseURL ?? DataFolder.databaseURL
            if !isIsolated {
                do {
                    try PiperMigration.migrateIfNeeded(
                        to: targetURL,
                        notesURL: DataFolder.legacyNotesURL,
                        feedsURL: DataFolder.legacyFeedsURL
                    )
                } catch {
                    messages.report(error)
                }
            }
            do {
                openedDatabase = try PiperDatabase(url: targetURL)
            } catch {
                openedDatabase = nil
                messages.report(error)
            }
        }
        self.database = openedDatabase

        let openPapers = OpenPapers.restore(from: preferences)
        if let openedDatabase {
            do {
                try openedDatabase.prune(keepingArticles: openPapers.articleIDs, keepingSessions: openPapers.sessionIDs)
            } catch {
                messages.report(error)
            }
        }

        let feedStore = feeds ?? FeedStore(database: openedDatabase) { [weak messages] in messages?.report($0) }
        feedStore.protectedArticleIDs = { openPapers.articleIDs }
        feedStore.protectedSessionIDs = { openPapers.sessionIDs }
        self.feeds = feedStore
        favicons = FaviconStore(folder: isIsolated ? FileManager.default.temporaryDirectory
            .appendingPathComponent("PiperFavicons-\(UUID().uuidString)") : nil)

        // A test store makes each change its own undo step, because a test runs no events.
        let notes = NotesStore(database: openedDatabase, undoManager: isIsolated ? nil : UndoManager()) { [weak messages] in
            messages?.report($0)
        }
        self.notes = notes

        let storage = openedDatabase.map { database in
            DatabaseSessionStorage(database: database) { [weak feedStore] in
                feedStore?.protectedSessionIDs() ?? openPapers.sessionIDs
            }
        }
        let agents = AgentSettings(storage: storage, messages: messages, preferences: preferences, open: open)
        self.agents = agents
        let skills = SkillFolders(preferences: preferences)
        self.skills = skills
        send = Send(notes: notes, agents: agents, skills: skills, open: open)
        captureShortcut = CaptureShortcut(stored: preferences.string(forKey: AppDefaults.Key.captureShortcut))
        let library = Library(wikiPath: wikiPath, preferences: preferences, skills: skills)
        self.library = library
        articleActions = ArticleActions(feeds: feedStore, undoManager: notes.undoManager, messages: messages,
                                        library: library, open: open)
        files = FileEditor(library: library, agents: agents, messages: messages, notes: notes, preferences: preferences, open: open)
        siteScan = SiteScan(feeds: feedStore, preferences: preferences)
    }

    func editNote(_ note: Note) -> NoteEditSession {
        let session = NoteEditSession(note: note)
        noteEdits[session.id] = session
        return session
    }

    @discardableResult func saveNoteEdit(_ session: NoteEditSession) -> Bool {
        guard session.hasChanges else { return true }
        do {
            let saved = try notes.update(id: session.note.id, title: session.note.title, body: session.text)
            session.note = saved
            return true
        } catch {
            messages.report(error)
            return false
        }
    }

    /// Saves a web link into `notes`, deduplicating by canonical URL,
    /// and shows a concise non-activating toast confirmation.
    @discardableResult
    func saveExternalLink(
        url: URL,
        title: String? = nil,
        text: String? = nil,
        folder: String = Note.defaultFolder,
        fetchOEmbed: (URL) async -> TweetOEmbed? = { await TweetCapture.fetchOEmbed(for: $0) }
    ) async -> CaptureService.SavedLink? {
        do {
            let saved = try await CaptureService.saveExternalLink(
                url: url,
                title: title,
                text: text,
                folder: folder,
                notes: notes,
                fetchOEmbed: fetchOEmbed
            )
            let message = saved.isNew ? (saved.isTweet ? "Saved tweet" : "Saved") : "Already saved"
            messages.showCapture(message)
            return saved
        } catch {
            messages.report(error)
            return nil
        }
    }

    // MARK: - OPML Import & Export

    @discardableResult
    func importOPML(from url: URL) -> Int {
        do {
            let added = feeds.subscribe(try OPMLImport.entries(in: url))
            let message = added == 0
                ? "Piper already has every feed of \(url.lastPathComponent)."
                : "Added \(added) \(added == 1 ? "feed" : "feeds") from \(url.lastPathComponent)."
            messages.show(message)
            return added
        } catch {
            messages.report(error)
            return 0
        }
    }

    func importNetNewsWire() {
        importOPML(from: OPMLImport.netNewsWireFile)
    }

    func chooseAndImportOPML() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "opml") ?? .xml, .xml]
        panel.allowsMultipleSelection = false
        panel.prompt = "Import"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        importOPML(from: url)
    }

    func exportOPML(to url: URL) throws {
        let xml = OPMLImport.export(feeds.feeds)
        try xml.write(to: url, atomically: true, encoding: .utf8)
    }

    func chooseAndExportOPML() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "opml") ?? .xml]
        panel.nameFieldStringValue = "Piper Subscriptions.opml"
        panel.prompt = "Export"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try exportOPML(to: url)
            messages.show("Exported \(feeds.feeds.count) \(feeds.feeds.count == 1 ? "feed" : "feeds")")
        } catch {
            messages.report(error)
        }
    }
}
