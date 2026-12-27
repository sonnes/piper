import AppKit
import Feeds
import Notes
import Observation
import PiperCore
import Vault

/// One item that a reader paper shows.
enum PaperItem: Hashable {
    case note(String)
    case article(String)
    /// The open file of `FileEditor`. Only one file paper exists, because the editor page is shared.
    case file
    case session(UUID)
    /// A new agent session in a folder, by the absolute path of the folder.
    case newSession(String)
    /// A standalone web browser paper. `id` keeps each browser paper distinct.
    case browser(id: UUID, initialURL: URL?)
}

@MainActor
extension PaperItem {
    func note(in model: AppModel) -> Note? {
        guard case .note(let id) = self else { return nil }
        return model.notes.note(id: id)
    }

    func identity(in model: AppModel) -> PaperItem {
        switch self {
        case .browser(let id, _):
            return .browser(id: id, initialURL: nil)
        default:
            return self
        }
    }

    var isArticle: Bool {
        if case .article = self { return true }
        return false
    }

    func fileKind(in model: AppModel) -> FileKind? {
        switch self {
        case .note(let id):
            return .note(id: id, hasURL: model.notes.note(id: id)?.isLink == true)
        case .article(let id):
            return .article(id: id)
        case .file:
            guard let document = model.files.currentDocument else { return nil }
            let url = (try? model.library.vault.containedURL(document.id))
                ?? model.library.vault.root.appendingPathComponent(document.relativePath)
            return .disk(url: url)
        case .session(let id):
            return .session(id: id.uuidString)
        case .newSession:
            return .session(id: "new")
        case .browser(let id, _):
            return .browser(id: id)
        }
    }
}

/// What the rows of the feed paper show about the papers on the desk.
///
/// A row of an item that is open as a reader paper shows a dashed slot. A
/// row flashes when its paper goes back. The views of the feed paper find
/// this object in their environment.
@MainActor @Observable
final class DeskMarks {
    struct Flash: Equatable {
        let item: PaperItem
        let id = UUID()
    }

    /// The items that are open as reader papers.
    var open: Set<PaperItem> = []
    /// Article IDs that were unread when opened and stay visible in unread lists until their paper closes.
    var keptUnread: Set<String> = []
    /// The path of the file in the file paper, while the file paper is open.
    var openFile: String?
    /// The last item whose paper went back.
    var flash: Flash?
    var feedFocused = false
    var focusedPaper: PaperItem?
    /// Changes when the key table of a paper changes, such as when a reader page attaches. The hint strip follows it.
    var keysRevision = 0
    /// The paper that an item opens. `PaperDesk` sets it to `PaperItem.identity(in:)`.
    @ObservationIgnored var identity: (PaperItem) -> PaperItem = { $0 }
    /// The current address of an open browser paper, if its page has navigated. `PaperDesk` sets it.
    @ObservationIgnored var browserURL: (UUID) -> URL? = { _ in nil }

    func isOpen(_ item: PaperItem) -> Bool {
        let paper = identity(item)
        return open.contains { identity($0) == paper }
    }

    func isOpenFile(_ path: String) -> Bool { openFile == path && open.contains(.file) }

    func flashes(_ item: PaperItem) -> UUID? {
        guard let flash, identity(flash.item) == identity(item) else { return nil }
        return flash.id
    }
}

/// The state of the feed paper: active folder navigation history, node router,
/// tab selection, and list keys.
@MainActor @Observable
final class FeedPaperModel {

    // MARK: - Properties

    let model: AppModel
    let router: NodeRouter
    let marks = DeskMarks()
    /// Shared row verbs, undo toast, and filing helpers for notes and articles.
    let today: TodayModel
    /// Per-paper folder navigation stack.
    var history: FolderHistory
    /// Currently highlighted node row in `FolderPaperView`.
    var selectedNode: NodeID?
    /// The selected row of each folder that the paper left, so Back, Forward, and Up return to it.
    @ObservationIgnored private var folderSelections: [NodeID: NodeID] = [:]
    /// A new value puts the cursor in the quick-capture field.
    var composerRequest: UUID?
    /// Incremented when a disk folder changes outside `Library`'s watcher (e.g. create/trash).
    var diskRevision = 0
    /// Puts the reader papers back in their cascade. `PaperDesk` sets it.
    @ObservationIgnored var tidy: () -> Void = {}
    /// Opens the Move To prompt for the focused item. `CommandRunner` sets it.
    @ObservationIgnored var promptMoveTo: () -> Void = {}
    /// Opens the Add Feed prompt, optionally pre-filled with a site or feed address. `CommandRunner` sets it.
    @ObservationIgnored var promptAddFeed: (String?) -> Void = { _ in }
    /// Opens the Rename Feed prompt for `feedID`. `CommandRunner` sets it.
    @ObservationIgnored var promptRenameFeed: (String) -> Void = { _ in }
    /// The height of the paper as it shows, for the rule that shortens the folder tabs.
    var paperHeight = FeedPaperController.Metrics.feedSize.height
    /// The keys of the active folder list.
    var listKeys: [PaperKey] = []
    @ObservationIgnored private let defaults: UserDefaults
    private var savedState: PaperDeskState

    /// The saved state. A folder tab reads as the tab of the active folder.
    var state: PaperDeskState {
        get {
            var state = savedState
            if state.tab.isFolder { state.tab = .folder(model.library.wikiPath) }
            return state
        }
        set {
            guard newValue != savedState else { return }
            savedState = newValue
            newValue.save(to: defaults)
        }
    }

    var currentFolder: NodeID { history.current }

    /// True when the active folder is the root of its tab (no ancestor breadcrumb shown).
    var isAtTabRoot: Bool {
        router.breadcrumbs(of: currentFolder).count <= 1
    }

    // MARK: - Initialization

    init(model: AppModel, defaults: UserDefaults = .standard) {
        self.model = model
        self.defaults = defaults
        let marks = self.marks
        let library = model.library
        let databaseSource = DatabaseSource(
            notes: model.notes, feeds: model.feeds, sessions: model.agents.runner,
            keptUnread: { [weak marks] in marks?.keptUnread ?? [] },
            openPapers: { [weak marks] in marks?.open ?? [] },
            openFile: { [weak marks, weak library] in
                guard let relative = marks?.openFile, let root = library?.wikiPath else { return nil }
                return (root, relative)
            },
            browserURL: { [weak marks] id in marks?.browserURL(id) }
        )
        let diskSource = DiskSource(library: model.library)
        self.router = NodeRouter(database: databaseSource, disk: diskSource)
        self.today = TodayModel(model: model)
        let restored = PaperDeskState.restore(from: defaults)
        self.savedState = restored
        self.history = FolderHistory(root: restored.currentFolder)
        assignColors()
        today.showsUndo = { [marks] in marks.feedFocused }
    }

    // MARK: - Tabs

    /// The tabs of the column: the fixed tabs, then one tab for each mounted disk folder.
    var tabs: [PaperTab] {
        PaperTab.column(folders: model.library.wikiPaths, showsAgents: !model.agents.runner.sessions.isEmpty)
    }

    func color(of tab: PaperTab) -> TabColor {
        tab.color(folders: state.folderColors)
    }

    func count(of tab: PaperTab) -> Int {
        switch tab {
        case .today: return router.database.todayCount()
        case .notes: return model.notes.all().count
        case .feeds: return allUnreadCount
        case .agents: return model.agents.runner.sessions.filter { $0.state == .needsYou }.count
        case .folder(let path): return fileCount(of: path)
        }
    }

    /// The unread articles of subscribed feeds that are not Off.
    var allUnreadCount: Int {
        let unread = model.feeds.unreadCounts()
        return model.feeds.feeds.filter { $0.mode != .off }.reduce(0) { $0 + (unread[$1.id] ?? 0) }
    }

    /// True while the current folder shows a list that supports Refresh and Mark All as Read.
    var showsFeedList: Bool {
        switch currentFolder {
        case .virtual("today"), .virtual("feeds"), .virtual("feeds/unread"):
            return true
        default:
            return currentFolder.feedID != nil
        }
    }

    /// True while the active list has at least one unread article.
    var listHasUnread: Bool {
        switch currentFolder {
        case .virtual("today"):
            return model.feeds.todayUnreadCount(days: DatabaseSource.todayArticleDays) > 0
        case .virtual("feeds"), .virtual("feeds/unread"):
            return allUnreadCount > 0
        default:
            if let id = currentFolder.feedID {
                return (model.feeds.unreadCounts()[id] ?? 0) > 0
            }
            return false
        }
    }

    private func todayUnreadArticleIDs() -> [String] {
        let cutoff = Date().addingTimeInterval(-Double(DatabaseSource.todayArticleDays) * 86_400)
        let activeFeedIDs = Set(model.feeds.feeds.filter { $0.mode == .on }.map(\.id))
        return model.feeds.listArticles(.allUnread)
            .filter { activeFeedIDs.contains($0.feedID) && $0.date >= cutoff }
            .map(\.id)
    }

    /// The last fetch error of the currently viewed feed, if any.
    var currentFeedError: String? {
        guard let id = currentFolder.feedID else { return nil }
        return model.feeds.feed(id)?.error
    }

    /// Marks all unread articles in the current folder, or in `folder`, as read, and offers Undo.
    func markAllRead(in folder: NodeID? = nil) {
        let count: Int
        switch folder ?? currentFolder {
        case .virtual("today"):
            let ids = todayUnreadArticleIDs()
            model.articleActions.setRead(true, ids: ids, undoable: true)
            count = ids.count
        case .virtual("feeds"), .virtual("feeds/unread"):
            count = model.articleActions.markAllUnreadRead()
        case let other:
            guard let id = other.feedID else { return }
            count = model.articleActions.markAllRead(feed: id)
        }
        if count > 0 { today.offerUndo("Marked read · \(TodayModel.count(count))") }
    }

    func fileCount(of path: String) -> Int {
        if model.library.isActive(path), !model.library.loading, !model.library.files.isEmpty {
            return model.library.files.count
        }
        return state.folderCounts[path] ?? 0
    }

    func assignColors() {
        state.assignColors(to: model.library.wikiPaths)
    }

    func recordFileCount() {
        guard !model.library.loading else { return }
        state.folderCounts[model.library.wikiPath] = model.library.files.count
    }

    func addFolder() {
        let before = model.library.wikiPaths
        model.library.chooseWiki()
        guard model.library.wikiPaths != before else { return }
        assignColors()
        choose(.folder(model.library.wikiPath))
    }

    func setTabColor(_ color: TabColor) {
        guard case .folder(let path) = state.tab else { return }
        state.folderColors[path] = color
    }

    // MARK: - Navigation

    /// Selects a left-edge tab and navigates to its root folder.
    func choose(_ tab: PaperTab) {
        guard enter(tab) else { return }
        let root = router.root(for: tab)
        if state.tab == tab && currentFolder == root { return }
        navigate(to: root, tab: tab)
    }

    /// Opens a folder node, pushing it onto `history` and syncing the active tab.
    func openFolder(_ folder: NodeID) {
        if case .disk(let root, _) = folder {
            guard enter(.folder(root)) else { return }
        }
        let targetTab = router.tab(for: folder)
        navigate(to: folder, tab: targetTab)
    }

    /// Navigates backward in `history`.
    @discardableResult
    func goBack() -> Bool {
        guard let target = history.back() else { return false }
        syncAfterHistoryMove(to: target)
        return true
    }

    /// Navigates forward in `history`.
    @discardableResult
    func goForward() -> Bool {
        guard let target = history.forward() else { return false }
        syncAfterHistoryMove(to: target)
        return true
    }

    /// Navigates up to the parent folder when inside a subfolder.
    @discardableResult
    func goUp() -> Bool {
        let child = currentFolder
        guard let parent = router.parent(of: child) else { return false }
        openFolder(parent)
        if currentFolder == parent { selectedNode = child }
        return true
    }

    /// Command and a number key opens the tab at that 1-based index.
    func numberKey(_ number: Int) {
        guard tabs.indices.contains(number - 1) else { return }
        choose(tabs[number - 1])
    }

    /// Opens a folder node in place or a file node as a reader paper.
    func open(_ node: Node) {
        selectedNode = node.id
        switch node.kind {
        case .folder:
            openFolder(node.id)
        case .file(let fileKind):
            openFile(fileKind, nodeID: node.id)
        }
    }

    func openFile(_ fileKind: FileKind, nodeID: NodeID? = nil) {
        switch fileKind {
        case .article(let id):
            if let article = model.feeds.article(id) {
                model.articleActions.openAsPaper(article)
            } else {
                model.papers.open(.article(id))
            }
        case .note(let id, _):
            model.papers.open(.note(id))
        case .session(let id):
            if let uuid = UUID(uuidString: id) {
                model.papers.open(.session(uuid))
            }
        case .browser(let id):
            model.papers.open(.browser(id: id, initialURL: nil))
        case .page(let url):
            model.papers.open(openPaper(ofPage: url) ?? .browser(id: UUID(), initialURL: url))
        case .disk(let url):
            if case .disk(let root, let relative) = nodeID {
                if !model.library.isActive(root) {
                    model.library.changeWiki(to: root)
                }
                model.files.openRunFile(relative, in: root)
            } else {
                let root = model.library.vault.root.path
                let path = url.standardizedFileURL.resolvingSymlinksInPath().path
                if path.hasPrefix(root + "/") {
                    model.files.openFile(String(path.dropFirst(root.count + 1)))
                } else {
                    NSWorkspace.shared.open(url)
                }
            }
        }
    }

    /// The browser paper on the desk that opened with a page of Recently Read.
    func openPaper(ofPage url: URL) -> PaperItem? {
        marks.open.first { item in
            if case .browser(_, let initialURL) = item { return initialURL == url }
            return false
        }
    }

    /// Subscribes to a suggested feed with Undo. If its site has several feeds, opens the Add Feed prompt, which lists them.
    func subscribe(toSuggested feedID: String) {
        guard let site = model.feeds.activeSuggestions[feedID] else { return }
        if site.feedCount > 1 {
            promptAddFeed(site.host)
        } else {
            today.subscribe(toSuggested: feedID)
        }
    }

    /// Unsubscribes from `feedID` with Undo, returning to `Feeds/` if that feed's folder was open.
    func unsubscribe(feed feedID: String) {
        if currentFolder == .feed(feedID) {
            openFolder(.feeds)
        }
        if selectedNode == .feed(feedID) {
            selectedNode = nil
        }
        today.unsubscribe(feed: feedID)
    }

    /// Deletes note `noteID` with Undo, flushing any pending non-empty edit session first
    /// so Undo restores the latest text, and advancing `selectedNode` when selected.
    func deleteNote(id noteID: String) {
        guard let existing = model.notes.note(id: noteID) else { return }
        let targetNode = NodeID.note(noteID)
        if selectedNode == targetNode {
            let siblings = router.children(of: currentFolder).map(\.id)
            if let index = siblings.firstIndex(of: targetNode) {
                let remaining = siblings.filter { $0 != targetNode }
                selectedNode = remaining.indices.contains(index) ? remaining[index] : remaining.last
            } else {
                selectedNode = nil
            }
        }
        let pending = model.noteEdits.values.filter { $0.note.id == noteID && $0.hasChanges }
        if !pending.isEmpty {
            model.undoManager.disableUndoRegistration()
            for session in pending {
                if existing.isLink || !session.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    model.saveNoteEdit(session)
                } else {
                    session.text = session.note.body
                }
            }
            model.undoManager.enableUndoRegistration()
        }
        if let latest = model.notes.note(id: noteID) {
            today.delete([.note(latest)])
        }
    }

    /// Navigates to Today (or keeps the current Notes folder) and focuses the quick-capture bar.
    func newCapture() {
        if !router.supportsCapture(in: currentFolder) {
            choose(.today)
        }
        today.clearSelection()
        selectedNode = nil
        composerRequest = UUID()
    }

    /// Returns the `notes.folder` target for a newly captured note in the current folder.
    var captureNoteFolder: String {
        currentFolder.noteFolderPath ?? Note.defaultFolder
    }

    /// Creates a note subfolder under the current `Notes/` folder (or under `Notes`).
    @discardableResult
    func createNoteFolder(named name: String) -> NodeID {
        let base = currentFolder.noteFolderPath ?? Note.defaultFolder
        let full = base + "/" + name
        do {
            try router.database.registerNoteFolder(full)
        } catch {
            model.messages.report(error)
        }
        let id = NodeID.noteFolder(full)
        openFolder(id)
        return id
    }

    /// Creates a real directory on disk under the current disk folder.
    @discardableResult
    func createDiskFolder(named name: String) throws -> NodeID {
        guard case .disk(let root, let relative) = currentFolder,
              let parentURL = router.disk.url(for: currentFolder) else {
            throw PiperError("No disk folder is open.")
        }
        let targetURL = parentURL.appendingPathComponent(name, isDirectory: true)
        if FileManager.default.fileExists(atPath: targetURL.path) {
            throw PiperError("A folder named “\(name)” already exists.")
        }
        try FileManager.default.createDirectory(at: targetURL, withIntermediateDirectories: false)
        let childRelative = relative.isEmpty ? name : relative + "/" + name
        diskRevision += 1
        model.library.reload()
        let id = NodeID.disk(root: root, relative: childRelative)
        openFolder(id)
        return id
    }

    /// Moves a disk file to the macOS Trash and refreshes the folder view.
    func trashDiskFile(at url: URL) {
        do {
            try FileManager.default.trashItem(at: url, resultingItemURL: nil)
            diskRevision += 1
            model.library.reload()
            model.messages.show("Moved “\(url.lastPathComponent)” to Trash")
        } catch {
            model.messages.report(error)
        }
    }

    /// Returns the currently focused node as a `TodayItem` when it is a note or article,
    /// checking the focused reader paper first, then `selectedNode`.
    func focusedTodayItem() -> TodayItem? {
        if let focused = marks.focusedPaper {
            switch focused {
            case .note(let id):
                return model.notes.note(id: id).map(TodayItem.note)
            case .article(let id):
                guard let article = model.feeds.article(id) else { return nil }
                return .article(article, feed: model.feeds.feed(article.feedID))
            default:
                break
            }
        }
        guard let selectedNode else { return nil }
        return todayItem(for: selectedNode)
    }

    /// Converts a virtual note or article `NodeID` into a `TodayItem`.
    func todayItem(for nodeID: NodeID) -> TodayItem? {
        guard case .virtual(let path) = nodeID else { return nil }
        if path.hasPrefix("note/") {
            let id = String(path.dropFirst("note/".count))
            return model.notes.note(id: id).map(TodayItem.note)
        }
        if path.hasPrefix("article/") {
            let id = String(path.dropFirst("article/".count))
            guard let article = model.feeds.article(id) else { return nil }
            return .article(article, feed: model.feeds.feed(article.feedID))
        }
        return nil
    }

    /// Returns the focused disk file URL, checking the focused `.file` paper then `selectedNode`.
    func focusedDiskURL() -> URL? {
        if marks.focusedPaper == .file, let document = model.files.currentDocument {
            return try? model.library.vault.containedURL(document.id)
        }
        guard case .disk = selectedNode else { return nil }
        return router.disk.url(for: selectedNode!)
    }

    /// Returns all known folder nodes for the `Go to File` prompt.
    func allFolderNodes() -> [Node] {
        var result: [Node] = [
            Node(id: .today, title: "Today", kind: .folder),
            Node(id: .notes, title: "Notes", kind: .folder),
            Node(id: .favorites, title: "Favorites", kind: .folder),
            Node(id: .feeds, title: "Feeds", kind: .folder),
            Node(id: .feedsUnread, title: "Unread", subtitle: "Feeds", kind: .folder),
            Node(id: .feedsRecent, title: "Recently Read", subtitle: "Feeds", kind: .folder)
        ]
        if !model.agents.runner.sessions.isEmpty {
            result.append(Node(id: .agents, title: "Agents", kind: .folder))
        }
        for folder in router.database.allNoteFolders() where folder != Note.defaultFolder {
            result.append(Node(id: .noteFolder(folder), title: folder, subtitle: "Notes", kind: .folder))
        }
        for feed in model.feeds.feeds {
            result.append(Node(id: .feed(feed.id), title: feed.title, subtitle: "Feeds", kind: .folder))
        }
        for path in model.library.wikiPaths {
            result.append(Node(id: .disk(root: path, relative: ""), title: URL(fileURLWithPath: path).lastPathComponent, subtitle: "Folder", kind: .folder))
        }
        let root = model.library.wikiPath
        let rootName = URL(fileURLWithPath: root).lastPathComponent
        for folder in model.library.folders where !folder.isEmpty {
            let parent = (folder as NSString).deletingLastPathComponent
            result.append(Node(id: .disk(root: root, relative: folder), title: (folder as NSString).lastPathComponent,
                               subtitle: parent.isEmpty ? rootName : rootName + "/" + parent, kind: .folder))
        }
        return result
    }

    // MARK: - Private

    private func navigate(to folder: NodeID, tab: PaperTab) {
        history.push(folder)
        moveSelection(to: folder)
        var next = state
        next.tab = tab
        next.currentFolder = folder
        state = next
    }

    private func syncAfterHistoryMove(to folder: NodeID) {
        if case .disk(let root, _) = folder, !model.library.isActive(root) {
            model.library.changeWiki(to: root)
        }
        moveSelection(to: folder)
        var next = state
        next.tab = router.tab(for: folder)
        next.currentFolder = folder
        state = next
    }

    /// Keeps the selected row of the folder that the paper leaves, and selects the row it kept for `folder`.
    /// `state` still names the folder that the paper leaves, while `history` already names the next one.
    private func moveSelection(to folder: NodeID) {
        let leaving = state.currentFolder
        guard folder != leaving else { return }
        folderSelections[leaving] = selectedNode
        selectedNode = folderSelections[folder]
    }

    private func enter(_ tab: PaperTab) -> Bool {
        guard case .folder(let path) = tab, !model.library.isActive(path) else { return true }
        model.library.changeWiki(to: path)
        return model.library.isActive(path)
    }
}
