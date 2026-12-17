import AppKit
import Feeds
import Notes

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

    func identity(in model: AppModel) -> PaperItem { self }

    var isArticle: Bool {
        if case .article = self { return true }
        return false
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
    /// The path of the file in the file paper, while the file paper is open.
    var openFile: String?
    /// The last item whose paper went back.
    var flash: Flash?
    var feedFocused = false
    var focusedPaper: PaperItem?
    /// The paper that an item opens. `PaperDesk` sets it to `PaperItem.identity(in:)`.
    @ObservationIgnored var identity: (PaperItem) -> PaperItem = { $0 }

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

/// The state of the feed paper that its views read and change.
///
/// A tab click shows the index of the tab. A pick on the index shows the
/// scoped list. Escape, a click on the active tab, or Back to the List shows
/// the list again.
@MainActor @Observable
final class FeedPaperModel {

    // MARK: - Properties

    let model: AppModel
    /// The saved state. A folder tab reads as the tab of the active folder,
    /// because Piper scans one folder at a time.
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
    private var savedState: PaperDeskState
    /// True while the paper shows the index of the active tab in place of the list.
    var showsIndex = false {
        didSet { if showsIndex && !oldValue { indexCursor = currentEntry } }
    }
    /// The row of the index that Return picks. Up Arrow and Down Arrow move it.
    var indexCursor: IndexEntry?
    let marks = DeskMarks()
    /// A new value puts the cursor in the capture field of Today.
    var composerRequest: UUID?
    /// The selection, the search, and the verbs of Today.
    let today: TodayModel
    /// The address that Sources looks up when it opens, after a paste of a feed or site address.
    var sourcesAddress: String?
    /// A new value puts the cursor in the address field of Sources.
    var addressRequest: UUID?
    var selectedArticle: String?
    /// The row under the cursor of the folder tree, by its absolute path, for each folder tab.
    var treeCursors: [PaperTab: String] = [:]
    /// Puts the reader papers back in their cascade. `PaperDesk` sets it.
    @ObservationIgnored var tidy: () -> Void = {}
    /// The height of the paper as it shows, for the rule that shortens the folder tabs.
    var paperHeight = FeedPaperController.Metrics.feedSize.height
    /// The keys of the list that shows. The list sets them, and a move to another scope clears them.
    var listKeys: [PaperKey] = []
    @ObservationIgnored private let defaults: UserDefaults

    // MARK: - Initialization

    init(model: AppModel, defaults: UserDefaults = .standard) {
        self.model = model
        self.defaults = defaults
        today = TodayModel(model: model)
        savedState = PaperDeskState.restore(from: defaults)
        assignColors()
    }

    // MARK: - API

    /// The tabs of the column: the fixed tabs, then one tab for each folder.
    var tabs: [PaperTab] {
        PaperTab.column(folders: model.library.wikiPaths, showsAgents: !model.agents.runner.folders().isEmpty)
    }

    func color(of tab: PaperTab) -> TabColor {
        tab.color(folders: state.folderColors)
    }

    /// The count on a tab: the open captures, the unread articles, the
    /// sessions that wait for the reader, or the files of a folder.
    func count(of tab: PaperTab) -> Int {
        switch tab {
        case .today: return today.counts().open
        case .feeds: return allUnreadCount
        case .agents: return model.agents.runner.folders().reduce(0) { $0 + waitingSessions(in: $1) }
        case .folder(let path): return fileCount(of: path)
        }
    }

    /// The unread articles of the feeds that are not Off: the count of Feeds › All Unread.
    var allUnreadCount: Int {
        let unread = model.feeds.unreadCounts()
        return model.feeds.feeds.filter { $0.mode != .off }.reduce(0) { $0 + (unread[$1.id] ?? 0) }
    }

    /// True while the list of articles that shows has an unread article: All Unread, or the list of one feed.
    var listHasUnread: Bool {
        switch state.scope {
        case .allUnread: return allUnreadCount > 0
        case .feed(let id): return (model.feeds.unreadCounts()[id] ?? 0) > 0
        default: return false
        }
    }

    /// Mark All as Read on All Unread or on the list of one feed, with one undo step.
    func markAllRead() {
        switch state.scope {
        case .feed(let id): model.articleActions.markAllRead(feed: id)
        case .allUnread: model.articleActions.markAllUnreadRead()
        default: break
        }
    }

    /// The name of the first scope of the active tab, for "esc back to All".
    var baseTitle: String {
        state.tab == .feeds ? PaperScope.allUnreadTitle : TodayLens.all.title
    }

    func waitingSessions(in folder: String) -> Int {
        model.agents.runner.sessions(in: folder).filter { $0.state == .needsYou }.count
    }

    /// The number of files of a folder tab: the files of the active folder,
    /// or the count of the last scan of another folder.
    func fileCount(of path: String) -> Int {
        if path == model.library.wikiPath, !model.library.loading, !model.library.files.isEmpty { return model.library.files.count }
        return state.folderCounts[path] ?? 0
    }

    /// Gives each new folder a color. The feed paper calls it when the folder list changes.
    func assignColors() {
        state.assignColors(to: model.library.wikiPaths)
    }

    /// Saves the number of files of the active folder after a scan.
    func recordFileCount() {
        guard !model.library.loading else { return }
        state.folderCounts[model.library.wikiPath] = model.library.files.count
    }

    /// The + tab: adds folders with the Add Folder panel, then shows the tab
    /// of the first new folder.
    func addFolder() {
        let before = model.library.wikiPaths
        model.library.chooseWiki()
        guard model.library.wikiPaths != before else { return }
        assignColors()
        choose(.folder(model.library.wikiPath))
    }

    /// A click on a tab.
    ///
    /// Today and Feeds show their list at once, because the scope menu on
    /// the title holds their index. A click on the active Today or Feeds tab
    /// shows All or All Unread. On another tab, a click on the active tab
    /// moves between its index and its list, and a click on a new tab shows
    /// its index, or the list or the tree of a tab without one.
    func choose(_ tab: PaperTab) {
        if tab == state.tab {
            if tab.hasScopeMenu { showBase() } else { showsIndex = tab.hasIndex && !showsIndex }
            return
        }
        guard enter(tab) else { return }
        state.tab = tab
        setScope(state.defaultScope(for: tab, root: model.library.vault.root.path, sessionFolders: model.agents.runner.folders()))
        showsIndex = tab.hasIndex && !tab.hasScopeMenu
    }

    /// A pick on the index or the scope menu: the paper shows the list of the
    /// scope. A capture scope shows on Today with the lens All, and a feed
    /// scope shows on Feeds.
    func pick(_ scope: PaperScope) {
        switch scope {
        case .today:
            state.tab = .today
            state.lens = .all
        case .allUnread, .feed, .sources: state.tab = .feeds
        case .folder, .sessions: break
        }
        setScope(scope)
        showsIndex = false
    }

    func pickLens(_ lens: TodayLens) {
        if state.tab != .today { state.tab = .today }
        setScope(.today(section: nil))
        if state.lens != lens { today.clearSelection() }
        state.lens = lens
        showsIndex = false
    }

    func showSources(address: String? = nil) {
        sourcesAddress = address
        pick(.sources)
    }

    /// Shows Sources with the cursor in its address field, for Add Feed.
    func addFeed() {
        showSources()
        addressRequest = UUID()
    }

    // MARK: - Keyboard

    /// The rows of the index of the active tab that the keyboard can pick.
    var indexEntries: [IndexEntry] {
        IndexEntry.entries(tab: state.tab, sections: model.notes.folders(), feeds: model.feeds.feeds.map(\.id),
                           sessionFolders: model.agents.runner.folders())
    }

    /// The row of the index for the list that shows.
    var currentEntry: IndexEntry {
        IndexEntry.current(scope: state.scope, lens: state.lens)
    }

    func moveIndexCursor(_ delta: Int) {
        indexCursor = indexEntries.step(from: indexCursor, by: delta)
    }

    func pickIndexCursor() {
        guard let indexCursor else { return }
        pick(indexCursor)
    }

    func pick(_ entry: IndexEntry) {
        switch entry {
        case .scope(let scope): pick(scope)
        case .lens(let lens): pickLens(lens)
        }
    }

    /// Escape on the list: the list goes back to the first scope of its tab, All or All Unread.
    func showBase() {
        guard let entry = state.baseEntry else {
            showsIndex = false
            return
        }
        pick(entry)
    }

    /// Shows the index of the active tab, after Left Arrow.
    func showIndex() {
        guard state.tab.hasIndex else { return }
        showsIndex = true
    }

    /// Shows the row of the index before or after the list, after `[` or `]`.
    func cycleScope(_ delta: Int) {
        guard let entry = IndexEntry.cycle(currentEntry, by: delta, in: indexEntries) else { return }
        pick(entry)
    }

    /// Command and a number key shows the tab with that number, at its
    /// default scope. Command-1 is the first tab of the column.
    func numberKey(_ number: Int) {
        guard tabs.indices.contains(number - 1) else { return }
        let tab = tabs[number - 1]
        guard enter(tab) else { return }
        state.tab = tab
        setScope(state.defaultScope(for: tab, root: model.library.vault.root.path, sessionFolders: model.agents.runner.folders()))
        showsIndex = false
    }

    /// Escape, or Back to the List.
    func showList() {
        showsIndex = false
    }

    /// Puts the cursor in the capture field of Today.
    func newCapture() {
        if state.tab != .today || !state.scope.showsCaptures {
            state.tab = .today
            setScope(.today(section: nil))
        }
        showsIndex = false
        today.query = ""
        today.clearSelection()
        composerRequest = UUID()
    }

    /// Sets the color of the active folder tab.
    func setTabColor(_ color: TabColor) {
        guard case .folder(let path) = state.tab else { return }
        state.folderColors[path] = color
    }

    // MARK: - Folder Tree

    /// The rows of the tree of the active folder that show.
    var treeRows: [FolderTreeRow] {
        FolderTree.rows(paths: model.library.files.map(\.relativePath), folders: model.library.folders, root: model.library.wikiPath,
                        expanded: Set(state.expandedFolders))
    }

    /// The row under the cursor of the tree: the row that the reader moved
    /// to, or the first row.
    func treeCursor(in rows: [FolderTreeRow]) -> String? {
        if let cursor = treeCursors[state.tab], rows.contains(where: { $0.id == cursor }) { return cursor }
        return rows.first?.id
    }

    /// An arrow key or Return on the tree.
    func treeKey(_ key: FolderTreeKey) {
        let rows = treeRows
        perform(FolderTree.action(key, cursor: treeCursor(in: rows), rows: rows), in: rows)
    }

    /// A click on a row of the tree: a folder opens or closes, and a file opens as a file paper.
    func clickTreeRow(_ row: FolderTreeRow) {
        treeCursors[state.tab] = row.id
        perform(FolderTree.action(.enter, cursor: row.id, rows: [row]), in: [row])
    }

    func toggleFolder(_ row: FolderTreeRow) {
        perform(row.expanded ? .collapse(row.id) : .expand(row.id), in: [row])
    }

    private func perform(_ action: FolderTreeAction, in rows: [FolderTreeRow]) {
        switch action {
        case .select(let id):
            treeCursors[state.tab] = id
        case .expand(let id):
            setExpanded(id, true)
        case .collapse(let id):
            setExpanded(id, false)
        case .openFile(let id):
            guard let row = rows.first(where: { $0.id == id }) else { return }
            model.files.openFile(row.path)
        case .none:
            break
        }
    }

    private func setExpanded(_ id: String, _ open: Bool) {
        state.expandedFolders.removeAll { $0 == id }
        if open { state.expandedFolders.append(id) }
    }

    // MARK: - Private

    /// Shows a scope. A move to another scope clears the search and the selection.
    private func setScope(_ scope: PaperScope) {
        let old = state.scope
        if old != scope {
            selectedArticle = nil
            listKeys = []
            today.query = ""
            today.clearSelection()
        }
        state.scope = scope
    }

    /// Prepares a tab before it shows. The folder of a folder tab becomes the
    /// active folder, because Piper scans one folder at a time.
    private func enter(_ tab: PaperTab) -> Bool {
        guard case .folder(let path) = tab, path != model.library.wikiPath else { return true }
        model.library.changeWiki(to: path)
        return model.library.wikiPath == path
    }
}
