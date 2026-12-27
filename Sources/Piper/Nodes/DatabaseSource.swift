import Agents
import Feeds
import Foundation
import Notes
import Observation
import PiperCore

/// Exposes `PiperDatabase`-backed stores as virtual folders and files.
@MainActor @Observable
final class DatabaseSource {

    // MARK: - Properties

    static let todayArticleDays = 7
    /// The most suggested posts in Unread of Today.
    static let todaySuggestionLimit = 3

    private let notes: NotesStore
    private let feeds: FeedStore
    private let sessions: SessionRunner
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private let keptUnread: () -> Set<String>
    @ObservationIgnored private let openPapers: () -> Set<PaperItem>
    @ObservationIgnored private let openFile: () -> (root: String, relative: String)?
    @ObservationIgnored private let browserURL: (UUID) -> URL?

    // MARK: - Initialization

    init(notes: NotesStore, feeds: FeedStore, sessions: SessionRunner,
         now: @escaping () -> Date = Date.init,
         keptUnread: @escaping () -> Set<String> = { [] },
         openPapers: @escaping () -> Set<PaperItem> = { [] },
         openFile: @escaping () -> (root: String, relative: String)? = { nil },
         browserURL: @escaping (UUID) -> URL? = { _ in nil }) {
        self.notes = notes
        self.feeds = feeds
        self.sessions = sessions
        self.now = now
        self.keptUnread = keptUnread
        self.openPapers = openPapers
        self.openFile = openFile
        self.browserURL = browserURL
    }

    /// Keeps a note subfolder path (such as `"Notes/Projects"`) so it appears even when empty, also after Piper quits.
    func registerNoteFolder(_ folder: String) throws {
        let normalized = Self.normalizeNoteFolder(folder)
        guard normalized != Note.defaultFolder else { return }
        try notes.addFolder(normalized)
    }

    /// Every known note folder path, including empty folders that the reader created.
    func allNoteFolders() -> [String] {
        var unique = Set(notes.folders().map(Self.normalizeNoteFolder))
        unique.insert(Note.defaultFolder)
        return unique.sorted { lhs, rhs in
            if lhs == Note.defaultFolder { return true }
            if rhs == Note.defaultFolder { return false }
            return lhs.localizedCaseInsensitiveCompare(rhs) == .orderedAscending
        }
    }

    /// The count of rows of Today without the suggested posts, and without building the rows of the unread articles.
    func todayCount() -> Int {
        let open = openNodes()
        let unread = feeds.todayUnreadCount(days: Self.todayArticleDays, keeping: keptUnread(), excluding: open.articleIDs, now: now())
        return open.reading.count { $0.site?.isSuggested != true } + open.incomplete.count + unread
    }

    /// Normalizes a note folder name into the `"Notes"` hierarchy.
    static func normalizeNoteFolder(_ folder: String) -> String {
        let parts = folder.split(separator: "/").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        guard !parts.isEmpty else { return Note.defaultFolder }
        if parts.first == Note.defaultFolder {
            return parts.joined(separator: "/")
        }
        return ([Note.defaultFolder] + parts).joined(separator: "/")
    }
}

// MARK: - NodeSource

extension DatabaseSource: NodeSource {

    func title(of folder: NodeID) -> String {
        guard case .virtual(let path) = folder else { return "" }
        switch path {
        case "today": return "Today"
        case "notes": return "Notes"
        case "favorites": return "Favorites"
        case "feeds": return "Feeds"
        case "feeds/unread": return "Unread"
        case "feeds/favorites": return "Favorites"
        case "feeds/recent": return "Recently Read"
        case "agents": return "Agents"
        default:
            if path.hasPrefix("notes/") {
                let subpath = String(path.dropFirst("notes/".count))
                return (subpath as NSString).lastPathComponent
            }
            if let feedID = folder.feedID {
                return feeds.feed(feedID)?.title ?? feedID
            }
            return (path as NSString).lastPathComponent
        }
    }

    func breadcrumbs(of folder: NodeID) -> [NodeBreadcrumb] {
        guard case .virtual(let path) = folder else { return [] }
        if path == "today" || path == "favorites" || path == "feeds" || path == "agents" || path == "notes" {
            return [NodeBreadcrumb(id: folder, title: title(of: folder)) { [weak self] in
                self?.rootFolderNodes() ?? []
            }]
        }
        if path.hasPrefix("notes/") {
            var crumbs: [NodeBreadcrumb] = [
                NodeBreadcrumb(id: .notes, title: "Notes") { [weak self] in self?.rootFolderNodes() ?? [] }
            ]
            let parts = String(path.dropFirst("notes/".count)).split(separator: "/").map(String.init)
            var currentPath = "notes"
            for part in parts {
                let parentID = NodeID.virtual(currentPath)
                currentPath += "/" + part
                let crumbID = NodeID.virtual(currentPath)
                crumbs.append(NodeBreadcrumb(id: crumbID, title: part) { [weak self] in
                    self?.children(of: parentID).filter(\.isFolder) ?? []
                })
            }
            return crumbs
        }
        if path.hasPrefix("feeds/") {
            return [
                NodeBreadcrumb(id: .feeds, title: "Feeds") { [weak self] in self?.rootFolderNodes() ?? [] },
                NodeBreadcrumb(id: folder, title: title(of: folder)) { [weak self] in
                    self?.children(of: .feeds).filter(\.isFolder) ?? []
                }
            ]
        }
        return [NodeBreadcrumb(id: folder, title: title(of: folder)) { [] }]
    }

    func children(of folder: NodeID) -> [Node] {
        guard case .virtual(let path) = folder else { return [] }
        switch path {
        case "today":
            return todayChildren()
        case "notes":
            return noteChildren(in: Note.defaultFolder)
        case "favorites", "feeds/favorites":
            return articleNodes(feeds.listArticles(.favorites), section: nil)
        case "feeds":
            return feedsRootChildren()
        case "feeds/unread":
            return unreadFeedChildren()
        case "feeds/recent":
            return recentChildren()
        case "agents":
            return agentChildren()
        default:
            if let noteFolder = folder.noteFolderPath {
                return noteChildren(in: noteFolder)
            }
            if path.hasPrefix("feeds/") {
                let feedID = String(path.dropFirst("feeds/".count))
                return articleNodes(feeds.listArticles(.feed(feedID)), section: nil)
            }
            return []
        }
    }

    func supportsCapture(in folder: NodeID) -> Bool {
        guard case .virtual(let path) = folder else { return false }
        return path == "today" || path == "notes" || path.hasPrefix("notes/")
    }
}

// MARK: - Folder Builders

private extension DatabaseSource {

    func rootFolderNodes() -> [Node] {
        var roots = [
            Node(id: .today, title: "Today", kind: .folder),
            Node(id: .notes, title: "Notes", kind: .folder),
            Node(id: .favorites, title: "Favorites", kind: .folder),
            Node(id: .feeds, title: "Feeds", kind: .folder)
        ]
        if !sessions.sessions.isEmpty {
            roots.append(Node(id: .agents, title: "Agents", kind: .folder))
        }
        return roots
    }

    func todayChildren() -> [Node] {
        let cutoff = now().addingTimeInterval(-Double(Self.todayArticleDays) * 86_400)
        let open = openNodes()
        let activeFeedIDs = Set(feeds.feeds.filter { $0.mode == .on }.map(\.id))
        let kept = keptUnread()
        let subscribed = feeds.listArticles(.allUnread, keeping: kept)
            .filter { activeFeedIDs.contains($0.feedID) && $0.date >= cutoff }
        // An open suggested post keeps its place in the limit, so no other post takes it while it is read.
        let suggested = feeds.suggestedPosts(days: Self.todayArticleDays, limit: Self.todaySuggestionLimit, keeping: kept, now: now())
        let unread = (subscribed.map { articleNode($0, section: "Unread") } + suggested.map { suggestedNode($0, section: "Unread") })
            .filter { node in !open.articleIDs.contains { node.id == .article($0) } }
            .sorted { ($0.date ?? .distantPast) > ($1.date ?? .distantPast) }
        return open.reading + open.incomplete + unread
    }

    /// The nodes of the open papers in Today: Current Reading, then Incomplete.
    func openNodes() -> (reading: [Node], incomplete: [Node], articleIDs: Set<String>) {
        var readingNodes: [Node] = []
        var incompleteNodes: [Node] = []
        var shownArticleIDs: Set<String> = []
        let suggestions = feeds.activeSuggestions

        for item in openPapers() {
            switch item {
            case .article(let id):
                if let article = feeds.article(id) {
                    shownArticleIDs.insert(id)
                    readingNodes.append(suggestions[article.feedID] == nil
                        ? articleNode(article, section: "Current Reading")
                        : suggestedNode(article, section: "Current Reading"))
                }
            case .note(let id):
                if let note = notes.note(id: id) {
                    if note.isLink {
                        readingNodes.append(noteNode(note, section: "Current Reading"))
                    } else {
                        incompleteNodes.append(noteNode(note, section: "Incomplete"))
                    }
                }
            case .file:
                if let file = openFile() {
                    let url = URL(fileURLWithPath: file.root).appendingPathComponent(file.relative)
                    incompleteNodes.append(Node(
                        id: .disk(root: file.root, relative: file.relative),
                        title: url.lastPathComponent,
                        subtitle: URL(fileURLWithPath: file.root).lastPathComponent,
                        kind: .file(.disk(url: url)),
                        section: "Incomplete"
                    ))
                }
            case .session(let id):
                if let session = sessions.session(id) {
                    incompleteNodes.append(Node(
                        id: .session(session.id.uuidString),
                        title: session.title,
                        subtitle: "\(session.state.label) · \(session.folderName)",
                        kind: .file(.session(id: session.id.uuidString)),
                        date: session.updatedAt,
                        state: session.unread ? .unread : .read,
                        section: "Incomplete"
                    ))
                }
            case .browser(let id, let initialURL):
                let title = (browserURL(id) ?? initialURL).map(BrowserAddress.displayTitle) ?? "Browser"
                incompleteNodes.append(Node(
                    id: .browser(id),
                    title: title,
                    subtitle: "Browser",
                    kind: .file(.browser(id: id)),
                    section: "Incomplete"
                ))
            case .newSession:
                break
            }
        }
        readingNodes.sort { ($0.date ?? .distantPast) > ($1.date ?? .distantPast) }
        incompleteNodes.sort { ($0.date ?? .distantPast) > ($1.date ?? .distantPast) }

        return (readingNodes, incompleteNodes, shownArticleIDs)
    }

    func noteChildren(in folderPath: String) -> [Node] {
        let allNotes = notes.all()
        let prefix = folderPath + "/"
        var childNames: Set<String> = []
        for candidate in allNoteFolders() where candidate.hasPrefix(prefix) {
            let remainder = candidate.dropFirst(prefix.count)
            if let first = remainder.split(separator: "/").first {
                childNames.insert(String(first))
            }
        }
        for note in allNotes {
            let normalized = Self.normalizeNoteFolder(note.folder)
            guard normalized.hasPrefix(prefix) else { continue }
            let remainder = normalized.dropFirst(prefix.count)
            if let first = remainder.split(separator: "/").first {
                childNames.insert(String(first))
            }
        }

        let folderNodes = childNames.sorted { $0.localizedStandardCompare($1) == .orderedAscending }.map { name in
            let childPath = prefix + name
            let childPrefix = childPath + "/"
            let count = allNotes.filter {
                let normalized = Self.normalizeNoteFolder($0.folder)
                return normalized == childPath || normalized.hasPrefix(childPrefix)
            }.count
            return Node(id: .noteFolder(childPath), title: name, kind: .folder, badgeCount: count)
        }

        let directNotes = allNotes
            .filter { Self.normalizeNoteFolder($0.folder) == folderPath }
            .sorted { $0.modifiedAt > $1.modifiedAt }
            .map { noteNode($0, section: nil) }

        return folderNodes + directNotes
    }

    func feedsRootChildren() -> [Node] {
        let unreadCounts = feeds.unreadCounts()
        let subscriptions = feeds.feeds
        let stats = FeedStats.compute(feeds)
        let totalUnread = subscriptions.filter { $0.mode == .on }.reduce(0) { $0 + (unreadCounts[$1.id] ?? 0) }
        let favoritesCount = feeds.listArticles(.favorites).count

        let smartRows = [
            Node(id: .feedsUnread, title: "Unread", kind: .folder, badgeCount: totalUnread),
            Node(id: .feedsFavorites, title: "Favorites", kind: .folder, badgeCount: favoritesCount),
            Node(id: .feedsRecent, title: "Recently Read", kind: .folder)
        ]

        let feedRows = subscriptions
            .sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
            .map { feed in
                Node(
                    id: .feed(feed.id),
                    title: feed.title,
                    subtitle: Self.feedSubtitle(feed, stats: stats[feed.id]),
                    kind: .folder,
                    badgeCount: unreadCounts[feed.id] ?? 0,
                    section: "Subscriptions"
                )
            }

        return smartRows + feedRows
    }

    static func feedSubtitle(_ feed: Feed, stats: FeedStats?) -> String {
        if let error = feed.error, !error.isEmpty {
            return "\(feed.host) · \(error)"
        }
        if feed.mode == .off {
            return "\(feed.host) · Hidden in Today"
        }
        return "\(feed.host) · \(FeedStats.rate(stats))"
    }

    func unreadFeedChildren() -> [Node] {
        let currentDate = now()
        let calendar = Calendar.current
        let kept = keptUnread()
        let activeFeedIDs = Set(feeds.feeds.filter { $0.mode == .on }.map(\.id))
        let unread = feeds.listArticles(.allUnread, keeping: kept)
            .filter { activeFeedIDs.contains($0.feedID) }
            .sorted { $0.date > $1.date }
        return unread.map { article in
            let group = DayGroup.title(of: article.date, now: currentDate, calendar: calendar)
            return articleNode(article, section: group)
        }
    }

    /// The pages of the last days by day, newest first. A page that is not in its feed opens in a browser paper.
    func recentChildren() -> [Node] {
        let currentDate = now()
        let calendar = Calendar.current
        let states = feeds.readPageArticleStates()
        let suggestions = feeds.activeSuggestions
        return feeds.readPages(now: currentDate).compactMap { page in
            let kind: FileKind
            let id: NodeID
            let state = page.articleID.flatMap { states[$0] }
            if let articleID = page.articleID, state != nil {
                (id, kind) = (.article(articleID), .article(id: articleID))
            } else {
                guard let url = URL(string: "https://" + page.url) else { return nil }
                (id, kind) = (.page(page.url), .page(url: url))
            }
            return Node(
                id: id,
                title: page.title,
                subtitle: feeds.feed(page.feedID)?.title,
                kind: .file(kind),
                date: page.readAt,
                state: state ?? .read,
                section: DayGroup.day(of: page.readAt, now: currentDate, calendar: calendar),
                site: NodeSite(feedID: page.feedID, isSuggested: suggestions[page.feedID] != nil)
            )
        }
    }

    func agentChildren() -> [Node] {
        sessions.sessions
            .sorted { $0.updatedAt > $1.updatedAt }
            .map { session in
                Node(
                    id: .session(session.id.uuidString),
                    title: session.title,
                    subtitle: "\(session.state.label) · \(session.folderName)",
                    kind: .file(.session(id: session.id.uuidString)),
                    date: session.updatedAt,
                    state: session.unread ? .unread : .read
                )
            }
    }

    func noteNode(_ note: Note, section: String?) -> Node {
        let subtitle: String
        if let urlString = note.url {
            subtitle = URL(string: urlString).flatMap(Site.init)?.key ?? note.source ?? urlString
        } else {
            subtitle = "Note"
        }
        return Node(
            id: .note(note.id),
            title: note.displayTitle,
            subtitle: subtitle,
            kind: .file(.note(id: note.id, hasURL: note.isLink)),
            date: note.modifiedAt,
            section: section
        )
    }

    func articleNodes(_ articles: [Article], section: String?) -> [Node] {
        articles.sorted { $0.date > $1.date }.map { articleNode($0, section: section) }
    }

    /// The row of an article of a site that Piper suggests now.
    func suggestedNode(_ article: Article, section: String) -> Node {
        Node(
            id: .article(article.id),
            title: article.title,
            subtitle: (feeds.feed(article.feedID)?.title).map { "\($0) · Not subscribed" },
            kind: .file(.article(id: article.id)),
            date: article.date,
            state: article.state,
            section: section,
            site: NodeSite(feedID: article.feedID, isSuggested: true)
        )
    }

    func articleNode(_ article: Article, section: String?) -> Node {
        let subtitle = feeds.feed(article.feedID)?.title ?? URL(string: article.url).flatMap(Site.init)?.key
        return Node(
            id: .article(article.id),
            title: article.title,
            subtitle: subtitle,
            kind: .file(.article(id: article.id)),
            date: article.date,
            state: article.state,
            section: section
        )
    }
}
