import Foundation
import Observation
import PiperCore
import PiperDatabase

/// The subscriptions and their articles, backed by one shared `PiperDatabase`.
///
/// The database calls run on the main thread. A fetch and its parse run in a
/// detached task, and the result comes back to the main thread. Each database
/// error goes to `report`. A read that fails then gives an empty value.
@MainActor @Observable
public final class FeedStore {

    // MARK: - Properties

    nonisolated public static let keepDays = Int(PiperDatabase.readArticleRetentionDays)
    static let parallelFetches = 4
    /// The fetches of one refresh reload the store at most once in this time.
    static let reloadDelay: Duration = .milliseconds(250)
    /// A refresh prunes the database at most once in this time.
    static let pruneInterval: TimeInterval = 3600

    /// Subscribed feeds.
    public private(set) var feeds: [Feed] = [] {
        didSet { feedsByID = Dictionary(feeds.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first }) }
    }
    public private(set) var suggestions: [Suggestion] = []
    /// The IDs of the feeds that a fetch holds now.
    public private(set) var fetching: Set<String> = []
    /// The last fetch that started when Piper opened, or after Refresh All.
    public private(set) var round: FetchRound?
    /// Changes on each write, so a list of articles can read the database again.
    public private(set) var revision = 0

    /// `feeds` by ID. `feed(_:)` reads `feeds` first, so a view still observes the list.
    @ObservationIgnored private var feedsByID: [String: Feed] = [:]
    @ObservationIgnored private let database: PiperDatabase?
    @ObservationIgnored private let report: @MainActor (Error) -> Void
    @ObservationIgnored private let session: URLSession
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var reloadScheduled = false
    @ObservationIgnored private var lastPrune: Date?

    // MARK: - Initialization

    /// - Parameters:
    ///   - database: The shared `PiperDatabase`. Nil keeps the store empty.
    ///   - report: Takes each database error.
    public init(database: PiperDatabase?, session: URLSession = .shared, report: @escaping @MainActor (Error) -> Void) {
        self.database = database
        self.session = session
        self.report = report
        reload()
    }

    /// Opens a `PiperDatabase` at `url`, for tests and isolated callers.
    public convenience init(url: URL, session: URLSession = .shared, report: @escaping @MainActor (Error) -> Void) {
        var opened: PiperDatabase?
        do {
            opened = try PiperDatabase(url: url)
        } catch {
            report(error)
        }
        self.init(database: opened, session: session, report: report)
    }

    /// Starts the timer of the refresh, and refreshes each feed that is due.
    public func start() {
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refreshDue() }
        }
        refresh(feeds.filter { $0.nextFetch <= Date() }, showsRound: true)
    }

    // MARK: - Subscriptions

    /// Returns a feed by ID.
    public func feed(_ id: String) -> Feed? {
        _ = feeds
        return feedsByID[id]
    }

    /// Adds the feed and fetches it now. Returns the fetch, or nil if the feed exists.
    @discardableResult
    public func subscribe(url: String, title: String?, home: String? = nil) -> Task<Void, Never>? {
        guard feed(url) == nil else { return nil }
        let feed = Feed(id: url, title: title?.nilIfEmptyOrWhitespace ?? Feed.placeholderTitle(for: url), home: home)
        write { try $0.saveFeed(feed.record) }
        return refresh([feed])
    }

    /// Adds each feed that Piper does not have. Returns the count of new feeds.
    @discardableResult
    public func subscribe(_ specifiers: [OPMLFeedSpecifier]) -> Int {
        subscribe(specifiers.map { OPMLImport.Entry(feedURL: $0.feedURL, title: $0.title, homePageURL: $0.homePageURL) })
    }

    /// Adds each OPML feed entry that Piper does not have, preserving any folder name. Returns the count of new feeds.
    @discardableResult
    public func subscribe(_ entries: [OPMLImport.Entry]) -> Int {
        var seen: Set<String> = Set(feeds.map(\.id))
        var new: [Feed] = []
        for entry in entries where seen.insert(entry.feedURL).inserted {
            new.append(Feed(
                id: entry.feedURL,
                folder: entry.folder?.nilIfEmptyOrWhitespace,
                title: entry.title?.nilIfEmptyOrWhitespace ?? Feed.placeholderTitle(for: entry.feedURL),
                home: entry.homePageURL
            ))
        }
        guard !new.isEmpty else { return 0 }
        write { database in try new.forEach { try database.saveFeed($0.record) } }
        refresh(new)
        return new.count
    }

    public func unsubscribe(_ id: String) {
        write { try $0.deleteFeed(id: id) }
    }

    /// Restores a previously unsubscribed feed and its articles with their states, for undo.
    public func restoreFeed(_ feed: Feed, articles: [Article]) {
        write { database in
            try database.transaction {
                try database.saveFeed(feed.record)
                for article in articles {
                    try database.saveArticle(article.record, initialState: article.state, dateArrived: article.arrived)
                    try database.setStatus(article.state, for: article.id, dateArrived: article.arrived)
                }
            }
        }
    }

    /// Renames a subscribed feed. Custom titles survive subsequent feed refreshes.
    public func rename(_ title: String, of id: String) {
        guard let trimmed = title.nilIfEmptyOrWhitespace,
              var feed = feed(id), feed.title != trimmed else { return }
        feed.title = trimmed
        write { try $0.saveFeed(feed.record) }
    }

    /// Sets how the posts of the feed reach Today.
    public func setMode(_ mode: FeedMode, of id: String) {
        guard var feed = feed(id), feed.mode != mode else { return }
        feed.mode = mode
        write { try $0.saveFeed(feed.record) }
    }

    // MARK: - Articles

    public func articles(_ filter: FeedFilter, keeping: Set<String> = []) -> [Article] {
        _ = revision
        return read([]) { database in
            switch filter {
            case .allUnread:
                return try database.articlesWithStatus(state: .unread, keeping: keeping).map(Article.init)
            case .feed(let id):
                return try database.articlesWithStatus(feedID: id, keeping: keeping, limit: Article.feedLimit).map(Article.init)
            case .favorites:
                return try database.articlesWithStatus(state: .fav, keeping: keeping).map(Article.init)
            }
        }
    }

    /// The articles of a list without their bodies: `summary` is empty, and
    /// `contentHTML`, `contentText`, and `authors` are nil. Read `article(_:)` for the bodies.
    public func listArticles(_ filter: FeedFilter, keeping: Set<String> = []) -> [Article] {
        _ = revision
        return read([]) { database in
            switch filter {
            case .allUnread:
                return try database.articleListWithStatus(state: .unread, keeping: keeping).map(Article.init)
            case .feed(let id):
                return try database.articleListWithStatus(feedID: id, keeping: keeping, limit: Article.feedLimit).map(Article.init)
            case .favorites:
                return try database.articleListWithStatus(state: .fav, keeping: keeping).map(Article.init)
            }
        }
    }

    /// The count of unread articles, and of the articles of `keeping`, of feeds in mode On
    /// from `days` before now, without the articles of `excluding`.
    public func todayUnreadCount(days: Int, keeping: Set<String> = [], excluding: Set<String> = [], now: Date = Date()) -> Int {
        _ = revision
        let since = now.addingTimeInterval(-Double(days) * 86_400)
        return read(0) { try $0.todayUnreadCount(since: since, keeping: keeping, excluding: excluding) }
    }

    /// Every stored article of a single feed with no row limit, used when snapshotting before unsubscribe.
    public func allArticles(ofFeed id: String) -> [Article] {
        _ = revision
        return read([]) { try $0.articlesWithStatus(feedID: id).map(Article.init) }
    }

    /// The article with the ID, with its current state.
    public func article(_ id: String) -> Article? {
        _ = revision
        return read(nil) { try $0.articleWithStatus(id: id).map(Article.init) }
    }

    public func setArticleState(_ state: ArticleState, ids: [String]) {
        guard !ids.isEmpty else { return }
        write { try $0.setStatus(state, forArticleIDs: ids) }
    }

    public func setRead(_ read: Bool, ids: [String]) {
        setArticleState(read ? .read : .unread, ids: ids)
    }

    public func deleteArticles(ids: [String]) {
        guard !ids.isEmpty else { return }
        write { try $0.deleteArticles(ids: ids) }
    }

    /// Re-inserts previously deleted articles with their original states, for undo.
    public func restoreArticles(_ articles: [Article]) {
        guard !articles.isEmpty else { return }
        write { database in
            try database.transaction {
                for article in articles {
                    try database.saveArticle(article.record, initialState: article.state, dateArrived: article.arrived)
                    try database.setStatus(article.state, for: article.id, dateArrived: article.arrived)
                }
            }
        }
    }

    /// The count of articles of each feed in the days before now, by feed ID.
    public func articleCounts(days: Int, now: Date = Date()) -> [String: Int] {
        _ = revision
        return read([:]) { try $0.articleCounts(since: now.addingTimeInterval(-Double(days) * 86_400)) }
    }

    /// The count of unread articles of each feed, by feed ID.
    public func unreadCounts() -> [String: Int] {
        _ = revision
        return read([:]) { try $0.unreadCounts() }
    }

    /// The count of unread articles of subscribed feeds that are not Off, from
    /// more than the days before now.
    public func olderUnreadCount(days: Int, now: Date = Date()) -> Int {
        _ = revision
        return read(0) { try $0.olderUnreadCount(before: now.addingTimeInterval(-Double(days) * 86_400)) }
    }

    /// Runs retention pruning on the underlying database.
    @discardableResult
    public func prune(now: Date = Date()) -> PruneResult? {
        var result: PruneResult?
        write { result = try $0.prune(now: now) }
        return result
    }

    // MARK: - Suggestions

    public func replaceSuggestions(_ suggestions: [Suggestion]) {
        write { try $0.replaceSuggestions(suggestions.map(\.record)) }
    }

    public func ignore(_ suggestion: Suggestion) {
        write { try $0.ignoreSuggestion(host: suggestion.host) }
    }

    // MARK: - Refresh

    /// Fetches each subscribed feed whose next fetch time has come.
    @discardableResult
    public func refreshDue(now: Date = Date()) -> Task<Void, Never> {
        refresh(feeds.filter { $0.nextFetch <= now })
    }

    /// Fetches each subscribed feed now, whatever its next fetch time.
    @discardableResult
    public func refreshAll() -> Task<Void, Never> {
        refresh(feeds, showsRound: true)
    }

    /// Fetches one subscribed feed now, whatever its next fetch time.
    @discardableResult
    public func refresh(id: String) -> Task<Void, Never> {
        guard let feed = feed(id) else { return Task {} }
        return refresh([feed])
    }

    /// A feed that a fetch holds now is skipped.
    @discardableResult
    private func refresh(_ due: [Feed], showsRound: Bool = false) -> Task<Void, Never> {
        let waiting = due.filter { !fetching.contains($0.id) }
        guard !waiting.isEmpty else { return Task {} }
        fetching.formUnion(waiting.map(\.id))
        if showsRound {
            let shown = waiting.filter { $0.mode != .off }.map(\.id)
            if !shown.isEmpty { round = FetchRound(feeds: shown) }
        }
        let session = session
        return Task {
            await withTaskGroup(of: (Feed, Swift.Result<FeedFetch.Result, Error>).self) { group in
                var queue = waiting[...]
                func next() {
                    guard let feed = queue.popFirst() else { return }
                    group.addTask {
                        do { return (feed, .success(try await FeedFetch.get(feed, session: session))) }
                        catch { return (feed, .failure(error)) }
                    }
                }
                for _ in 0..<Self.parallelFetches { next() }
                for await (feed, result) in group {
                    finish(feed, result)
                    next()
                }
            }
            pruneIfDue()
            reload()
        }
    }

    /// Prunes once an hour at most, because each prune deletes from four tables.
    private func pruneIfDue(now: Date = Date()) {
        if let lastPrune, now.timeIntervalSince(lastPrune) < Self.pruneInterval { return }
        lastPrune = now
        write(reloading: false) { _ = try $0.prune(now: now) }
    }

    /// Saves the result of one fetch. The store reloads once for a group of fetches
    /// that end close together, not once for each fetch.
    private func finish(_ old: Feed, _ result: Swift.Result<FeedFetch.Result, Error>) {
        defer { scheduleReload() }
        fetching.remove(old.id)
        guard var feed = feed(old.id) else {
            round?.drop(old.id)
            return
        }
        let now = Date()
        switch result {
        case .success(.notModified):
            feed.failures = 0
            feed.error = nil
            feed.nextFetch = FeedFetch.nextFetch(after: 0, now: now)
            write(reloading: false) { try $0.saveFeed(feed.record) }
            round?.end(feed.id, newPosts: 0, failed: false)
        case .success(.fetched(let parsed, let etag, let lastModified)):
            feed.failures = 0
            feed.error = nil
            feed.etag = etag
            feed.lastModified = lastModified
            feed.nextFetch = FeedFetch.nextFetch(after: 0, now: now)
            if feed.home == nil { feed.home = parsed.homePageURL }
            if feed.hasPlaceholderTitle, let title = parsed.title?.nilIfEmptyOrWhitespace {
                feed.title = title
            }
            let articles = FeedFetch.articles(of: parsed, feedID: feed.id, now: now)
            var added = 0
            write(reloading: false) { database in
                try database.saveFeed(feed.record)
                added = try database.insertOrUpdateArticles(articles.map(\.record), dateArrived: now)
            }
            round?.end(feed.id, newPosts: added, failed: false)
        case .failure(let error):
            feed.failures += 1
            feed.error = error.localizedDescription
            feed.nextFetch = FeedFetch.nextFetch(after: feed.failures, now: now)
            write(reloading: false) { try $0.saveFeed(feed.record) }
            round?.end(feed.id, newPosts: 0, failed: true)
        }
    }

    // MARK: - Database

    private func read<Value>(_ empty: Value, _ query: (PiperDatabase) throws -> Value) -> Value {
        guard let database else { return empty }
        do {
            return try query(database)
        } catch {
            report(error)
            return empty
        }
    }

    /// - Parameter reloading: False leaves the reload to `scheduleReload()` or to the caller.
    private func write(reloading: Bool = true, _ change: (PiperDatabase) throws -> Void) {
        guard let database else { return }
        do { try change(database) } catch { report(error) }
        if reloading { reload() }
    }

    private func scheduleReload() {
        guard !reloadScheduled else { return }
        reloadScheduled = true
        Task { [weak self] in
            try? await Task.sleep(for: Self.reloadDelay)
            guard let self, self.reloadScheduled else { return }
            self.reload()
        }
    }

    private func reload() {
        reloadScheduled = false
        feeds = read([]) { try $0.feeds().map(Feed.init) }
        suggestions = read([]) { try $0.suggestions().map(Suggestion.init) }
        revision += 1
    }
}
