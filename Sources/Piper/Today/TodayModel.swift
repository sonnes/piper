import Agents
import AppKit
import Feeds
import Notes
import Observation
import PiperCore
import Vault

/// A place that File puts an item: a note folder, a disk folder as a new file,
/// or a Markdown file to append to.
enum FileTarget: Hashable, Identifiable {
    case noteFolder(String)
    case folder(root: String, folder: String)
    case file(String)

    var id: Self { self }

    var title: String {
        switch self {
        case .noteFolder(let name): return name
        case .folder(let root, let folder):
            let name = URL(fileURLWithPath: root).lastPathComponent
            return folder.isEmpty ? name : name + " / " + folder
        case .file(let path): return path
        }
    }

    var detail: String {
        switch self {
        case .noteFolder: return "notes"
        case .folder: return "folder"
        case .file: return "append"
        }
    }

    static func targets(noteFolders: [String], roots: [String], active: String, folders: [String], files: [VaultFile],
                        query: String) -> [FileTarget] {
        let all = noteFolders.map(FileTarget.noteFolder)
            + roots.flatMap { root in
                [FileTarget.folder(root: root, folder: "")]
                    + (root == active ? folders.sorted().map { .folder(root: root, folder: $0) } : [])
            }
            + files.filter(\.isMarkdown).map(\.relativePath).sorted().map(FileTarget.file)
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return all }
        return all.filter { $0.title.localizedCaseInsensitiveContains(query) }
    }
}

/// An Undo button that shows for a few seconds after Read or Delete.
struct UndoOffer: Identifiable {
    let id = UUID()
    let message: String
}

/// What the list of Today shows.
struct TodayList {
    let groups: [TodayGroup]
    let counts: TodayCounts
    let order: [TodayItem.Ref]
    let items: [TodayItem.Ref: TodayItem]

    init(groups: [TodayGroup], counts: TodayCounts) {
        self.groups = groups
        self.counts = counts
        let rows = groups.flatMap(\.items)
        order = rows.map(\.id)
        items = Dictionary(rows.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    func rows(_ refs: Set<TodayItem.Ref>) -> [TodayItem] {
        order.filter(refs.contains).compactMap { items[$0] }
    }
}

/// The state of Today and the verbs of its rows.
@MainActor @Observable
final class TodayModel {

    // MARK: - Properties

    static let undoSeconds: TimeInterval = 5
    let model: AppModel
    var selection: Set<TodayItem.Ref> = []
    var anchor: TodayItem.Ref?
    var multiple = false
    var query = ""
    /// Read articles kept visible until the list reloads on appear or scope change.
    private(set) var keeping: Set<String> = []
    var undo: UndoOffer?
    /// True while the feed paper shows the Undo of `undo`. Else Undo goes to the toast. `FeedPaperModel` sets it.
    @ObservationIgnored var showsUndo: () -> Bool = { true }
    var filing: [TodayItem] = []
    @ObservationIgnored private var undoTimer: Timer?
    @ObservationIgnored private(set) var builds = 0
    @ObservationIgnored private var inputCache: (key: InputKey, value: TodayListBuilder.Input)?
    @ObservationIgnored private var listCache: (key: ListKey, value: TodayList)?
    @ObservationIgnored private var countsCache: (key: CountsKey, value: TodayCounts)?
    @ObservationIgnored private var olderCache: (key: OlderKey, value: Bool)?

    private var notes: NotesStore { model.notes }
    private var feeds: FeedStore { model.feeds }
    private var messages: Messages { model.messages }
    private var undoManager: UndoManager { model.undoManager }

    // MARK: - Initialization

    init(model: AppModel) {
        self.model = model
    }

    // MARK: - List

    func list(lens: TodayLens, folder: String? = nil, now: Date = Date()) -> TodayList {
        let key = ListKey(input: inputKey, lens: lens, folder: folder, query: query, day: Calendar.current.startOfDay(for: now))
        if let listCache, listCache.key == key { return listCache.value }
        let built = build(lens: lens, folder: folder, query: query, now: now)
        let value = TodayList(groups: built.groups, counts: built.counts)
        listCache = (key, value)
        return value
    }

    func counts(now: Date = Date()) -> TodayCounts {
        let key = CountsKey(input: inputKey, day: Calendar.current.startOfDay(for: now))
        if let countsCache, countsCache.key == key { return countsCache.value }
        let counts: TodayCounts
        if let listCache, listCache.key.counts == key, listCache.key.folder == nil, listCache.key.query.isEmpty {
            counts = listCache.value.counts
        } else {
            counts = build(lens: .all, folder: nil, query: "", now: now).counts
        }
        countsCache = (key, counts)
        return counts
    }

    func hasOlderUnread(now: Date = Date()) -> Bool {
        let key = OlderKey(feeds: feeds.revision, day: Calendar.current.startOfDay(for: now))
        if let olderCache, olderCache.key == key { return olderCache.value }
        let value = feeds.olderUnreadCount(days: TodayListBuilder.articleDays, now: now) > 0
        olderCache = (key, value)
        return value
    }

    func open(article id: String) {
        if !keeping.contains(id) { keeping.insert(id) }
    }

    func resetKeeping() {
        if !keeping.isEmpty { keeping.removeAll() }
    }

    private var inputKey: InputKey {
        InputKey(feeds: feeds.revision, notes: notes.revision, keeping: keeping)
    }

    private func build(lens: TodayLens, folder: String?, query: String, now: Date) -> (groups: [TodayGroup], counts: TodayCounts) {
        builds += 1
        return TodayListBuilder.build(input(), lens: lens, folder: folder, query: query, now: now)
    }

    private func input() -> TodayListBuilder.Input {
        let key = inputKey
        if let inputCache, inputCache.key == key { return inputCache.value }
        let value = TodayListBuilder.Input(
            notes: notes.all(),
            unreadArticles: feeds.articles(.allUnread, keeping: keeping),
            favoriteArticles: feeds.articles(.favorites),
            feeds: feeds.feeds
        )
        inputCache = (key, value)
        return value
    }

    // MARK: - Selection

    func select(_ ref: TodayItem.Ref) {
        selection = [ref]
        anchor = ref
        multiple = false
    }

    func extend(to ref: TodayItem.Ref, range: Bool, in order: [TodayItem.Ref]) {
        if range, let anchor, let start = order.firstIndex(of: anchor), let end = order.firstIndex(of: ref) {
            selection.formUnion(order[min(start, end)...max(start, end)])
        } else {
            if selection.contains(ref) { selection.remove(ref) } else { selection.insert(ref) }
            anchor = ref
        }
        multiple = !selection.isEmpty
    }

    func move(_ delta: Int, extending: Bool, in order: [TodayItem.Ref]) {
        guard let ref = order.step(from: anchor, by: delta) else { return }
        if extending {
            selection.insert(ref)
            multiple = true
        } else {
            selection = [ref]
            multiple = false
        }
        anchor = ref
    }

    func clearSelection() {
        selection.removeAll()
        anchor = nil
        multiple = false
    }

    func keepSelection(in order: [TodayItem.Ref]) {
        selection.formIntersection(order)
        if selection.isEmpty { multiple = false }
    }

    // MARK: - Favorite & Read

    func toggleFavorite(_ items: [TodayItem]) {
        let articles = items.compactMap(\.article)
        guard !articles.isEmpty else { return }
        let allFav = articles.allSatisfy(\.isFavorite)
        model.articleActions.toggleFavorite(articles)
        messages.show(allFav ? "Removed favorite" : "Favorited")
    }

    func toggleRead(_ items: [TodayItem]) {
        let articles = items.compactMap(\.article)
        guard !articles.isEmpty else { return }
        let markUnread = articles.allSatisfy(\.read)
        model.articleActions.setRead(!markUnread, ids: articles.map(\.id), undoable: true)
        selection.subtract(articles.map { .article($0.id) })
        offerUndo(markUnread ? "Marked unread · \(Self.count(articles.count))" : "Marked read · \(Self.count(articles.count))")
    }

    // MARK: - File

    func fileTargets(query: String) -> [FileTarget] {
        FileTarget.targets(noteFolders: notes.folders(), roots: model.library.wikiPaths, active: model.library.wikiPath,
                           folders: model.library.folders, files: model.library.files, query: query)
    }

    @discardableResult
    func file(_ items: [TodayItem], to target: FileTarget, now: Date = Date()) -> Bool {
        guard !items.isEmpty else { return false }
        undoManager.beginUndoGrouping()
        defer { undoManager.endUndoGrouping() }
        do {
            messages.show(try fileItems(items, to: target, now: now))
        } catch {
            messages.report(error)
            return false
        }
        selection.subtract(items.map(\.id))
        return true
    }

    private func fileItems(_ items: [TodayItem], to target: FileTarget, now: Date) throws -> String {
        switch target {
        case .noteFolder(let folder):
            // Only notes move into a note folder. An article stays in its feed.
            let moving = items.compactMap(\.note)
            guard !moving.isEmpty else {
                throw PiperError("An article cannot move to a note folder. Choose a folder or a file.")
            }
            for note in moving {
                try notes.move(id: note.id, to: folder)
            }
            let skipped = items.count - moving.count
            return skipped == 0 ? "Moved to \(folder)" : "Moved \(Self.count(moving.count)) to \(folder) · \(Self.count(skipped)) stayed in Feeds"
        case .folder(let root, let folder):
            let title = items.count == 1 ? Self.fileTitle(items[0]) : "Notes \(CaptureText.day(now))"
            let text = items.count == 1 ? fileText(items[0], now: now) : items.map { appendText($0) }.joined(separator: "\n")
            try model.articleActions.saveAsFile(text, named: ArticleMarkdown.fileName(for: title), root: root, folder: folder)
            markRead(items)
            return "Saved to " + target.title
        case .file(let path):
            let file = model.library.vault.root.appendingPathComponent(path).path
            try model.articleActions.append(items.map { appendText($0) }.joined(separator: "\n"), toFile: file)
            markRead(items)
            return "Added to " + path
        }
    }

    // MARK: - Send

    func send(_ items: [TodayItem], action: SkillFolders.Action?) {
        for item in items {
            do {
                let body = Self.sendText(item)
                guard !body.isEmpty else { continue }
                let session = try model.send.text(body, action: action)
                messages.show("Draft in \(session.folderName)")
            } catch {
                messages.report(error)
            }
        }
    }

    func ask(_ item: TodayItem) {
        let body = Self.sendText(item)
        guard !body.isEmpty else { return }
        model.agents.openDraft(text: body + "\n\n", folder: model.library.agentFolder)
    }

    // MARK: - Copy and Delete

    func copy(_ items: [TodayItem], asList: Bool = false, to pasteboard: NSPasteboard = .general) {
        let texts = items.map(Self.copyText)
        let text = asList
            ? texts.enumerated().map { "\($0.offset + 1). " + $0.element.replacingOccurrences(of: "\n", with: "\n   ") }.joined(separator: "\n\n")
            : texts.joined(separator: "\n\n")
        messages.copy(text, to: pasteboard)
    }

    static func canDelete(_ item: TodayItem) -> Bool {
        item.note != nil
    }

    func delete(_ items: [TodayItem]) {
        let deletable = items.filter(Self.canDelete)
        guard !deletable.isEmpty else { return }
        undoManager.beginUndoGrouping()
        defer { undoManager.endUndoGrouping() }
        do {
            for note in deletable.compactMap(\.note) {
                try notes.delete(id: note.id)
            }
        } catch {
            return messages.report(error)
        }
        selection.subtract(deletable.map(\.id))
        offerUndo("Deleted \(Self.count(deletable.count))")
    }

    // MARK: - Feeds

    func hideInToday(feed id: String) {
        setFeedInToday(false, feed: id)
    }

    func setFeedInToday(_ shown: Bool, feed id: String) {
        let target: FeedMode = shown ? .on : .off
        guard let feed = feeds.feed(id), feed.mode != target else { return }
        setMode(target, of: id)
        offerUndo(shown ? "Showing \(feed.title) in Today" : "Hid \(feed.title) in Today")
    }

    func renameFeed(_ title: String, feed id: String) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let feed = feeds.feed(id), feed.title != trimmed else { return }
        applyFeedTitle(trimmed, of: id)
        offerUndo("Renamed to \(trimmed)")
    }

    /// Unsubscribes from `id`, saving any favorited articles as link notes in `Notes`
    /// and registering an undo group that restores the feed, its articles, and `Notes`.
    func unsubscribe(feed id: String, now: Date = Date()) {
        guard let feed = feeds.feed(id) else { return }
        let snapshot = feeds.allArticles(ofFeed: id)
        let favorites = snapshot.filter(\.isFavorite)

        undoManager.beginUndoGrouping()
        var savedFavorites = 0
        for article in favorites {
            guard let url = URL(string: article.url), url.isWeb else { continue }
            do {
                let saved = try notes.saveLink(url: url, title: article.title, source: feed.title, now: now)
                if saved.isNew {
                    savedFavorites += 1
                    if let text = article.contentText, !text.isEmpty {
                        try? notes.savePage(url: url, text: text, savedAt: now)
                    }
                }
            } catch {
                messages.report(error)
            }
        }
        performUnsubscribe(feed: feed, articles: snapshot)
        undoManager.endUndoGrouping()

        let suffix = savedFavorites > 0
            ? " (\(savedFavorites) \(savedFavorites == 1 ? "favorite" : "favorites") kept in Notes)"
            : ""
        offerUndo("Unsubscribed from \(feed.title)\(suffix)")
    }

    private func performUnsubscribe(feed: Feed, articles: [Article]) {
        feeds.unsubscribe(feed.id)
        undoManager.registerUndo(withTarget: self) { today in
            today.performRestoreFeed(feed, articles: articles)
        }
    }

    private func performRestoreFeed(_ feed: Feed, articles: [Article]) {
        feeds.restoreFeed(feed, articles: articles)
        undoManager.registerUndo(withTarget: self) { today in
            today.performUnsubscribe(feed: feed, articles: articles)
        }
    }

    private func applyFeedTitle(_ title: String, of id: String) {
        guard let old = feeds.feed(id)?.title, old != title else { return }
        feeds.rename(title, of: id)
        undoManager.beginUndoGrouping()
        undoManager.registerUndo(withTarget: self) { today in
            today.applyFeedTitle(old, of: id)
        }
        undoManager.endUndoGrouping()
    }

    private func setMode(_ mode: FeedMode, of id: String) {
        guard let old = feeds.feed(id)?.mode, old != mode else { return }
        feeds.setMode(mode, of: id)
        undoManager.beginUndoGrouping()
        undoManager.registerUndo(withTarget: self) { today in today.setMode(old, of: id) }
        undoManager.endUndoGrouping()
    }

    // MARK: - Undo

    func runUndo() {
        guard undo != nil else { return }
        undo = nil
        undoTimer?.invalidate()
        undoManager.undo()
    }

    /// Shows Undo for the last change on the feed paper, or in the toast while the feed paper is behind.
    func offerUndo(_ message: String) {
        undoTimer?.invalidate()
        let offer = UndoOffer(message: message)
        undo = offer
        if !showsUndo() {
            messages.show(message) { [weak self] in
                if self?.undo?.id == offer.id { self?.runUndo() }
            }
        }
        undoTimer = Timer.scheduledTimer(withTimeInterval: Self.undoSeconds, repeats: false) { [weak self] _ in
            Task { @MainActor in
                if self?.undo?.id == offer.id { self?.undo = nil }
            }
        }
    }

    // MARK: - Private

    private func markRead(_ items: [TodayItem]) {
        model.articleActions.setRead(true, ids: items.compactMap(\.article).filter { !$0.read }.map(\.id), undoable: true)
    }

    private func fileText(_ item: TodayItem, now: Date) -> String {
        switch item.kind {
        case .article:
            guard let article = item.article, let url = URL(string: article.url) else { return item.title }
            return ArticleMarkdown.file(title: article.title, url: url, summary: article.summary, date: now)
        case .note:
            let text = Self.noteText(item, markdown: true)
            return text.hasSuffix("\n") ? text : text + "\n"
        }
    }

    private func appendText(_ item: TodayItem) -> String {
        switch item.kind {
        case .article:
            let url = item.url?.absoluteString ?? item.article?.url ?? ""
            return "- [\(Self.linkTitle(item.title))](\(url))\n"
        case .note:
            let text = Self.noteText(item, markdown: true)
            return text.hasSuffix("\n") ? text : text + "\n"
        }
    }

    /// The body of a note. A link note with an empty body gives its address,
    /// as a Markdown link when the text goes into a file.
    static func noteText(_ item: TodayItem, markdown: Bool) -> String {
        guard let note = item.note else { return item.title }
        guard note.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, let url = note.url, !url.isEmpty else {
            return note.body
        }
        let title = note.displayTitle
        guard markdown, title != url else { return url }
        return "[\(linkTitle(title))](\(url))"
    }

    static func copyText(_ item: TodayItem) -> String {
        switch item.kind {
        case .note: return noteText(item, markdown: false)
        case .article: return item.url?.absoluteString ?? item.article?.url ?? item.title
        }
    }

    static func sendText(_ item: TodayItem) -> String {
        switch item.kind {
        case .note: return item.note == nil ? "" : noteText(item, markdown: false)
        case .article: return item.article?.url ?? ""
        }
    }

    private static func fileTitle(_ item: TodayItem) -> String {
        CaptureText.firstLine(item.title)
    }

    private static func linkTitle(_ title: String) -> String {
        CaptureText.firstLine(title).replacingOccurrences(of: "]", with: "\\]")
    }

    static func count(_ value: Int) -> String {
        value == 1 ? "1 item" : "\(value) items"
    }
}

// MARK: - Keys

private extension TodayModel {
    struct InputKey: Equatable {
        let feeds: Int
        let notes: Int
        let keeping: Set<String>
    }

    struct ListKey: Equatable {
        let input: InputKey
        let lens: TodayLens
        let folder: String?
        let query: String
        let day: Date

        var counts: CountsKey { CountsKey(input: input, day: day) }
    }

    struct OlderKey: Equatable {
        let feeds: Int
        let day: Date
    }

    struct CountsKey: Equatable {
        let input: InputKey
        let day: Date
    }
}
