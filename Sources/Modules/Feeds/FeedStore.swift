import Foundation
import Observation
import PiperCore
import PiperDatabase

/// The subscriptions, their articles, and the built-in `saved` feed, backed by
/// one shared `PiperDatabase`.
///
/// The database calls run on the main thread. A fetch and its parse run in a
/// detached task, and the result comes back to the main thread. Each database
/// error goes to `report`. A read that fails then gives an empty value.
@MainActor @Observable
public final class FeedStore {

    // MARK: - Properties

    nonisolated public static let keepDays = Int(PiperDatabase.readArticleRetentionDays)
    static let parallelFetches = 4

    /// Every feed row, including the built-in `saved` feed.
    private var allFeeds: [Feed] = []
    /// Subscribed feeds, excluding the built-in `saved` feed.
    public var feeds: [Feed] { allFeeds.filter { !$0.isSaved } }
    /// The built-in `saved` feed that holds manually saved links.
    public var savedFeed: Feed? { allFeeds.first(where: \.isSaved) }
    public private(set) var suggestions: [Suggestion] = []
    /// The IDs of the feeds that a fetch holds now.
    public private(set) var fetching: Set<String> = []
    /// The last fetch that started when Piper opened, or after Refresh All.
    public private(set) var round: FetchRound?
    /// Changes on each write, so a list of articles can read the database again.
    public private(set) var revision = 0

    @ObservationIgnored private let database: PiperDatabase?
    @ObservationIgnored private let report: @MainActor (Error) -> Void
    @ObservationIgnored private let session: URLSession
    @ObservationIgnored private var timer: Timer?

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

    /// Returns a feed by ID, including the built-in `saved` feed.
    public func feed(_ id: String) -> Feed? { allFeeds.first { $0.id == id } }

    /// Adds the feed and fetches it now. Returns the fetch, or nil if the feed exists.
    @discardableResult
    public func subscribe(url: String, title: String?, home: String? = nil) -> Task<Void, Never>? {
        guard url != Feed.savedID, feed(url) == nil else { return nil }
        let feed = Feed(id: url, title: title?.nilIfEmptyOrWhitespace ?? Feed.placeholderTitle(for: url), home: home)
        write { try $0.saveFeed(feed.record) }
        return refresh([feed])
    }

    /// Adds each feed that Piper does not have. Returns the count of new feeds.
    @discardableResult
    public func subscribe(_ specifiers: [OPMLFeedSpecifier]) -> Int {
        let new = specifiers.filter { $0.feedURL != Feed.savedID && feed($0.feedURL) == nil }
            .map { Feed(id: $0.feedURL, title: $0.title?.nilIfEmptyOrWhitespace ?? $0.feedURL, home: $0.homePageURL) }
        guard !new.isEmpty else { return 0 }
        write { database in try new.forEach { try database.saveFeed($0.record) } }
        refresh(new)
        return new.count
    }

    public func unsubscribe(_ id: String) {
        guard id != Feed.savedID else { return }
        write { try $0.deleteFeed(id: id) }
    }

    /// Sets how the posts of the feed reach Today.
    public func setMode(_ mode: FeedMode, of id: String) {
        guard var feed = feed(id), feed.mode != mode else { return }
        feed.mode = mode
        write { try $0.saveFeed(feed.record) }
    }

    // MARK: - Articles

    public func articles(_ filter: FeedFilter, keeping: Set<String> = []) -> [Article] {
        read([]) { database in
            switch filter {
            case .allUnread:
                return try database.articlesWithStatus(state: .unread, keeping: keeping).map(Article.init)
            case .feed(let id):
                return try database.articlesWithStatus(feedID: id, keeping: keeping, limit: Article.feedLimit).map(Article.init)
            case .saved:
                return try database.articlesWithStatus(feedID: Feed.savedID, keeping: keeping).map(Article.init)
            case .favorites:
                return try database.articlesWithStatus(state: .fav, keeping: keeping).map(Article.init)
            }
        }
    }

    /// The article with the ID, with its current state.
    public func article(_ id: String) -> Article? {
        read(nil) { try $0.articleWithStatus(id: id).map(Article.init) }
    }

    /// Saves a link into the built-in `saved` feed, deduplicating by `uniqueID`.
    /// Existing saved articles keep their current `state`.
    @discardableResult
    public func saveLink(url: String, uniqueID: String, title: String? = nil, contentText: String? = nil,
                         contentHTML: String? = nil, authors: String? = nil,
                         summary: String = "", now: Date = Date()) -> (article: Article, isNew: Bool)? {
        var result: (Article, Bool)?
        write { database in
            if let existing = try database.articleWithStatus(feedID: Feed.savedID, uniqueID: uniqueID) {
                var record = existing.article
                if let title = title?.nilIfEmptyOrWhitespace { record.title = title }
                if let contentText = contentText?.nilIfEmptyOrWhitespace { record.contentText = contentText }
                if let contentHTML = contentHTML?.nilIfEmptyOrWhitespace { record.contentHTML = contentHTML }
                if let authors = authors?.nilIfEmptyOrWhitespace { record.authors = authors }
                if !summary.isEmpty { record.summary = String(summary.prefix(Article.summaryLimit)) }
                record.dateModified = now
                try database.saveArticle(record, initialState: existing.status.state, dateArrived: existing.status.dateArrived)
                result = (Article(ArticleWithStatus(article: record, status: existing.status)), false)
                return
            }
            let articleID = (Feed.savedID + "\n" + uniqueID).md5String
            let record = ArticleRecord(articleID: articleID, feedID: Feed.savedID, uniqueID: uniqueID,
                                       title: title?.nilIfEmptyOrWhitespace ?? url,
                                       summary: String(summary.prefix(Article.summaryLimit)),
                                       contentHTML: contentHTML?.nilIfEmptyOrWhitespace,
                                       contentText: contentText?.nilIfEmptyOrWhitespace,
                                       url: url,
                                       authors: authors?.nilIfEmptyOrWhitespace,
                                       datePublished: now)
            try database.saveArticle(record, initialState: .unread, dateArrived: now)
            let status = ArticleStatus(articleID: articleID, state: .unread, dateArrived: now)
            result = (Article(ArticleWithStatus(article: record, status: status)), true)
        }
        return result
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
        read([:]) { try $0.articleCounts(since: now.addingTimeInterval(-Double(days) * 86_400)) }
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

    /// A feed that a fetch holds now is skipped, and the built-in `saved` feed is never fetched.
    @discardableResult
    private func refresh(_ due: [Feed], showsRound: Bool = false) -> Task<Void, Never> {
        let waiting = due.filter { !$0.isSaved && !fetching.contains($0.id) }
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
            write { _ = try $0.prune() }
        }
    }

    private func finish(_ old: Feed, _ result: Swift.Result<FeedFetch.Result, Error>) {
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
            write { try $0.saveFeed(feed.record) }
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
            write { database in
                try database.saveFeed(feed.record)
                added = try database.insertOrUpdateArticles(articles.map(\.record), dateArrived: now)
            }
            round?.end(feed.id, newPosts: added, failed: false)
        case .failure(let error):
            feed.failures += 1
            feed.error = error.localizedDescription
            feed.nextFetch = FeedFetch.nextFetch(after: feed.failures, now: now)
            write { try $0.saveFeed(feed.record) }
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

    private func write(_ change: (PiperDatabase) throws -> Void) {
        guard let database else { return }
        do { try change(database) } catch { report(error) }
        reload()
    }

    private func reload() {
        allFeeds = read([]) { try $0.feeds().map(Feed.init) }
        suggestions = read([]) { try $0.suggestions().map(Suggestion.init) }
        revision += 1
    }
}
