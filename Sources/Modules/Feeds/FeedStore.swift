import Foundation
import Observation
import PiperCore
import PiperDatabase

/// The subscriptions, the suggested feeds, and their articles, backed by one shared `PiperDatabase`.
///
/// The database calls run on the main thread. A fetch and its parse run in a
/// detached task, and the result comes back to the main thread. Each database
/// error goes to `report`. A read that fails then gives an empty value.
@MainActor @Observable
public final class FeedStore {

    // MARK: - Properties

    nonisolated public static let keepDays = Int(PiperDatabase.readArticleRetentionDays)
    nonisolated public static let parallelFetches = 4
    /// The fetches of one refresh reload the store at most once in this time.
    static let reloadDelay: Duration = .milliseconds(250)
    /// A refresh prunes the database at most once in this time.
    static let pruneInterval: TimeInterval = 3600

    /// Caps active feed fetches and site discovery probes across the app.
    public let limiter = FeedFetchLimiter(limit: FeedStore.parallelFetches)

    /// Subscribed feeds.
    public private(set) var feeds: [Feed] = []
    /// The feeds of the sites that the user reads and does not subscribe to.
    public private(set) var suggestedFeeds: [Feed] = []
    public private(set) var suggestions: [Suggestion] = []
    /// The IDs of the feeds that a fetch holds now.
    public private(set) var fetching: Set<String> = []
    /// The last fetch that started when Piper opened, or after Refresh All.
    public private(set) var round: FetchRound?
    /// Changes on each write, so a list of articles can read the database again.
    public private(set) var revision = 0
    /// Article IDs currently open on the desk that retention pruning must not delete.
    @ObservationIgnored public var protectedArticleIDs: () -> Set<String> = { [] }
    /// Session IDs currently open on the desk that retention pruning must not delete.
    @ObservationIgnored public var protectedSessionIDs: () -> Set<String> = { [] }

    /// `feeds` and `suggestedFeeds` by ID. `feed(_:)` reads both lists first, so a view still observes them.
    @ObservationIgnored private var feedsByID: [String: Feed] = [:]
    @ObservationIgnored private let database: PiperDatabase?
    @ObservationIgnored private let report: @MainActor (Error) -> Void
    @ObservationIgnored private let session: URLSession
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var reloadScheduled = false
    @ObservationIgnored private var lastPrune: Date?
    /// Feeds queued for a fetch slot, subscriptions ahead of suggested feeds.
    private var fetchQueue: [Feed] = []
    @ObservationIgnored private var activeWorkers = 0
    @ObservationIgnored private var batchFetched = false
    @ObservationIgnored private var refreshWaiters: [UUID: RefreshWaiter] = [:]

    private final class RefreshWaiter {
        var remaining: Set<String>
        var continuation: CheckedContinuation<Void, Never>?

        init(remaining: Set<String>) {
            self.remaining = remaining
        }
    }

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

    /// Returns a feed by ID: a subscription or a suggested feed.
    public func feed(_ id: String) -> Feed? {
        _ = feeds
        _ = suggestedFeeds
        return feedsByID[id]
    }

    /// Returns a subscribed feed by ID. Nil for a suggested feed.
    public func subscription(_ id: String) -> Feed? {
        feed(id).flatMap { $0.isSubscribed ? $0 : nil }
    }

    /// Adds the feed, or subscribes to it if it is a suggested feed, and fetches it now.
    /// Returns the fetch, or nil if the user subscribes to the feed.
    @discardableResult
    public func subscribe(url: String, title: String?, home: String? = nil) -> Task<Void, Never>? {
        guard subscription(url) == nil else { return nil }
        let feed = newSubscription(OPMLImport.Entry(feedURL: url, title: title, homePageURL: home))
        saveSubscriptions([feed])
        return refresh([feed])
    }

    /// Adds each feed that the user does not subscribe to. Returns the count of new feeds.
    @discardableResult
    public func subscribe(_ specifiers: [OPMLFeedSpecifier]) -> Int {
        subscribe(specifiers.map { OPMLImport.Entry(feedURL: $0.feedURL, title: $0.title, homePageURL: $0.homePageURL) })
    }

    /// Adds each OPML feed entry that the user does not subscribe to, preserving any folder name. Returns the count of new feeds.
    @discardableResult
    public func subscribe(_ entries: [OPMLImport.Entry]) -> Int {
        var seen: Set<String> = Set(feeds.map(\.id))
        var new: [Feed] = []
        for entry in entries where seen.insert(entry.feedURL).inserted {
            new.append(newSubscription(entry))
        }
        guard !new.isEmpty else { return 0 }
        saveSubscriptions(new)
        refresh(new)
        return new.count
    }

    /// Saves new subscriptions. Their sites are not ignored any more.
    private func saveSubscriptions(_ feeds: [Feed]) {
        write { database in
            try database.transaction {
                for feed in feeds {
                    try database.saveFeedUpdatingSearch(feed.record)
                    try database.clearIgnored(host: feed.host, feedURL: feed.id)
                }
            }
        }
    }

    /// The subscription that an entry makes. A suggested feed keeps what its fetches found.
    private func newSubscription(_ entry: OPMLImport.Entry) -> Feed {
        var feed = feed(entry.feedURL) ?? Feed(id: entry.feedURL, title: Feed.placeholderTitle(for: entry.feedURL))
        feed.mode = .on
        feed.folder = entry.folder?.nilIfEmptyOrWhitespace
        feed.title = entry.title?.nilIfEmptyOrWhitespace ?? feed.title
        feed.home = feed.home ?? entry.homePageURL
        return feed
    }

    /// Turns a new subscription back into a suggested feed, for undo. The articles keep their
    /// states, and they leave search.
    public func returnToSuggestion(_ id: String) {
        guard var feed = subscription(id) else { return }
        feed.mode = .suggested
        feed.folder = nil
        write { database in try database.transaction { try database.saveFeedUpdatingSearch(feed.record) } }
    }

    /// Deletes a subscription and ignores its site, so that a scan does not suggest it.
    public func unsubscribe(_ id: String) {
        guard let feed = subscription(id) else { return }
        ignoreSite(of: feed) { try $0.deleteFeed(id: id) }
        dropFromQueue([id])
    }

    /// Ignores the site of a suggested feed, and deletes the feed. A feed with a favorite article stays,
    /// so the favorite stays.
    public func ignore(_ id: String) {
        guard let feed = feed(id), !feed.isSubscribed else { return }
        ignoreSite(of: feed) { database in
            try database.deleteReadPages(feedID: id)
            try database.deleteSuggestedFeed(id: id)
        }
        dropFromQueue([id])
    }

    private func ignoreSite(of feed: Feed, delete: (PiperDatabase) throws -> Void) {
        var sites = sites(of: feed)
        if !sites.contains(where: { $0.host == feed.host }) {
            sites.append(Suggestion(host: feed.host, feedURL: feed.id, title: feed.title, visits: 0, score: 0))
        }
        write { database in
            try database.transaction {
                for site in sites {
                    var record = site.record
                    record.ignored = true
                    try database.saveSuggestion(record)
                }
                try delete(database)
            }
        }
    }

    /// The rows of the hosts that lead to a feed.
    private func sites(of feed: Feed) -> [Suggestion] {
        suggestions.filter { $0.host == feed.host || $0.feedURL == feed.id }
    }

    /// The feed with all that `unsubscribe` and `ignore` remove. Take it before the change.
    public func snapshot(of id: String) -> FeedSnapshot? {
        guard let feed = feed(id) else { return nil }
        let pages = read([]) { try $0.readPages(since: .distantPast) }.filter { $0.feedID == id }
        return FeedSnapshot(feed: feed, articles: allArticles(ofFeed: id), readPages: pages.map(ReadPage.init),
                            sites: sites(of: feed))
    }

    /// Restores a feed, its articles with their states, its read pages, and the ignored state of its site, for undo.
    public func restore(_ snapshot: FeedSnapshot) {
        let feed = snapshot.feed
        let articles = snapshot.articles
        let sites = sites(of: feed)
        write { database in
            try database.transaction {
                for site in sites { try database.deleteSuggestion(host: site.host) }
                for site in snapshot.sites { try database.saveSuggestion(site.record) }
                try database.saveFeed(feed.record)
                for article in articles {
                    try database.saveArticle(article.record, initialState: article.state, dateArrived: article.arrived,
                                             indexInSearch: false)
                    try database.setStatus(article.state, for: article.id, dateArrived: article.arrived)
                }
                if feed.isSubscribed { try database.indexArticles(feedID: feed.id) }
                try database.saveReadPages(snapshot.readPages.map(\.record))
            }
        }
    }

    /// Renames a subscribed feed. Custom titles survive subsequent feed refreshes.
    public func rename(_ title: String, of id: String) {
        guard let trimmed = title.nilIfEmptyOrWhitespace,
              var feed = subscription(id), feed.title != trimmed else { return }
        feed.title = trimmed
        write { try $0.saveFeed(feed.record) }
    }

    /// Sets how the posts of a subscribed feed reach Today. `subscribe` and `returnToSuggestion`
    /// change the mode from and to `suggested`, because they also change search.
    public func setMode(_ mode: FeedMode, of id: String) {
        guard mode != .suggested, var feed = subscription(id), feed.mode != mode else { return }
        feed.mode = mode
        write { try $0.saveFeed(feed.record) }
    }

    // MARK: - Articles

    public func articles(_ filter: FeedFilter, keeping: Set<String> = []) -> [Article] {
        _ = revision
        return read([]) { database in
            switch filter {
            case .allUnread:
                return try withoutSuggestions(database.articlesWithStatus(state: .unread, keeping: keeping).map(Article.init))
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
                return try withoutSuggestions(database.articleListWithStatus(state: .unread, keeping: keeping).map(Article.init))
            case .feed(let id):
                return try database.articleListWithStatus(feedID: id, keeping: keeping, limit: Article.feedLimit).map(Article.init)
            case .favorites:
                return try database.articleListWithStatus(state: .fav, keeping: keeping).map(Article.init)
            }
        }
    }

    /// The posts that Today suggests, newest first and without their bodies: the newest unread post, or
    /// post of `keeping`, from `days` before now, of each site that Piper suggests now.
    public func suggestedPosts(days: Int, limit: Int, keeping: Set<String> = [], now: Date = Date()) -> [Article] {
        _ = revision
        let active = activeSuggestions
        guard !active.isEmpty else { return [] }
        let since = now.addingTimeInterval(-Double(days) * 86_400)
        var sites: Set<String> = []
        return Array(read([]) { try $0.suggestedArticleList(since: since, keeping: keeping).map(Article.init) }
            .filter { active[$0.feedID] != nil && sites.insert($0.feedID).inserted }
            .prefix(limit))
    }

    /// The articles of the subscriptions, On and Off.
    private func withoutSuggestions(_ articles: [Article]) -> [Article] {
        let suggested = Set(suggestedFeeds.map(\.id))
        return suggested.isEmpty ? articles : articles.filter { !suggested.contains($0.feedID) }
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
        let subscribed = Set(feeds.map(\.id))
        write { database in
            try database.transaction {
                for article in articles {
                    try database.saveArticle(article.record, initialState: article.state, dateArrived: article.arrived,
                                             indexInSearch: subscribed.contains(article.feedID))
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

    /// Runs retention pruning on the underlying database.
    @discardableResult
    public func prune(now: Date = Date()) -> PruneResult? {
        let articles = protectedArticleIDs()
        let sessions = protectedSessionIDs()
        var result: PruneResult?
        write {
            result = try $0.prune(keepingArticles: articles, keepingSessions: sessions, now: now)
        }
        return result
    }

    // MARK: - Suggestions

    /// The hosts that the user reads and subscribes to.
    public var subscribedHosts: Set<String> {
        Set(feeds.map(\.host)).union(suggestions.filter { $0.feedURL.flatMap(subscription) != nil }.map(\.host))
    }

    /// The ignored hosts without a subscription.
    public var ignoredHosts: Set<String> {
        Set(suggestions.filter(\.ignored).map(\.host)).subtracting(subscribedHosts)
    }

    /// The sites that Piper suggests now, by the ID of their suggested feed. A suggested feed that stays
    /// only for a favorite article is not in it.
    public var activeSuggestions: [String: Suggestion] {
        let subscribed = subscribedHosts
        let active = suggestions.compactMap { site -> (String, Suggestion)? in
            guard site.visits > 0, !site.ignored, !subscribed.contains(site.host),
                  let id = site.feedURL, feed(id) != nil else { return nil }
            return (id, site)
        }
        return Dictionary(active, uniquingKeysWith: { first, _ in first })
    }

    /// Saves the sites of a scan. Adds a suggested feed for each new site with a feed, and
    /// removes the suggested feed of each site that has no visit now.
    public func replaceSuggestions(_ sites: [Suggestion]) {
        let (subscribed, ignored) = (subscribedHosts, ignoredHosts)
        let shown = sites.filter { $0.visits > 0 && !subscribed.contains($0.host) && !ignored.contains($0.host) }
        let wanted = Set(shown.compactMap(\.feedURL))
        let candidates = Set(suggestedFeeds.map(\.id)).subtracting(wanted)
        write { database in
            try database.transaction {
                try database.replaceSuggestions(sites.map(\.record))
                for feed in suggestedFeeds where !wanted.contains(feed.id) {
                    try database.deleteReadPages(feedID: feed.id)
                    try database.deleteSuggestedFeed(id: feed.id)
                }
                for site in shown {
                    guard let url = site.feedURL, feed(url) == nil else { continue }
                    let title = site.title?.nilIfEmptyOrWhitespace ?? Feed.placeholderTitle(for: url)
                    try database.saveFeed(Feed(id: url, title: title, home: "https://" + site.host, mode: .suggested).record)
                }
            }
        }
        dropFromQueue(candidates.filter { feed($0) == nil })
    }

    /// Removes each suggested feed, subject to the favorite rule, and all read pages. The ignored hosts stay.
    public func clearHistory() {
        let suggestedIDs = Set(suggestedFeeds.map(\.id)).union(fetchQueue.filter { !$0.isSubscribed }.map(\.id))
        write { database in
            try database.transaction {
                try database.replaceSuggestions([])
                try database.replaceReadPages([], readArticleIDs: [])
                for feed in suggestedFeeds { try database.deleteSuggestedFeed(id: feed.id) }
            }
        }
        dropFromQueue(suggestedIDs)
    }

    // MARK: - Read Pages

    /// The pages that the user read in the last `ReadPage.keepDays` days, newest first.
    public func readPages(now: Date = Date()) -> [ReadPage] {
        _ = revision
        let since = now.addingTimeInterval(-Double(ReadPage.keepDays) * 86_400)
        return read([]) { try $0.readPages(since: since).map(ReadPage.init) }
    }

    /// The state of the article of each read page, by article ID. An article that left its feed is not in it.
    public func readPageArticleStates() -> [String: ArticleState] {
        _ = revision
        return read([:]) { try $0.readPageArticleStates() }
    }

    /// Puts `pages` in place of the stored pages, and marks the unread articles of `readArticleIDs` as read.
    /// A page of a feed that the user left during the scan is skipped.
    public func replaceReadPages(_ pages: [ReadPage], readArticleIDs: [String] = []) {
        let active = activeSuggestions
        let kept = pages.filter { subscription($0.feedID) != nil || active[$0.feedID] != nil }
        write { database in
            try database.transaction {
                try database.replaceReadPages(kept.map(\.record), readArticleIDs: readArticleIDs)
            }
        }
    }

    /// The address of each article of the subscriptions and of the sites that Piper suggests now.
    public func articleLinks() -> [ArticleLink] {
        let active = activeSuggestions
        return read([]) { try $0.articleLinks() }.filter { subscription($0.feedID) != nil || active[$0.feedID] != nil }
    }

    // MARK: - Refresh

    /// Fetches each subscribed feed whose next fetch time has come.
    @discardableResult
    public func refreshDue(now: Date = Date()) -> Task<Void, Never> {
        refresh(feeds.filter { $0.nextFetch <= now })
    }

    /// Fetches the feed of each site that Piper suggests now, when its next fetch time has come.
    @discardableResult
    public func refreshSuggested(now: Date = Date()) -> Task<Void, Never> {
        let active = activeSuggestions
        return refresh(suggestedFeeds.filter { active[$0.id] != nil && $0.nextFetch <= now })
    }

    /// True while a fetch or the queue holds a subscription.
    public var isRefreshing: Bool {
        fetching.contains { subscription($0) != nil } || fetchQueue.contains { subscription($0.id) != nil }
    }

    /// Fetches each subscribed feed now, whatever its next fetch time.
    @discardableResult
    public func refreshAll() -> Task<Void, Never> {
        refresh(feeds, showsRound: true)
    }

    /// Fetches one feed now, subscribed or suggested, whatever its next fetch time.
    @discardableResult
    public func refresh(id: String) -> Task<Void, Never> {
        guard let feed = feed(id) else { return Task {} }
        return refresh([feed])
    }

    /// Enqueues each feed that is not already in flight or queued, and awaits the requested feeds.
    @discardableResult
    private func refresh(_ due: [Feed], showsRound: Bool = false) -> Task<Void, Never> {
        var seen: Set<String> = []
        let uniqueDue = due.filter { seen.insert($0.id).inserted }
        guard !uniqueDue.isEmpty else { return Task {} }
        for feed in uniqueDue { enqueue(feed) }
        if showsRound {
            let shown = uniqueDue.filter { $0.mode == .on }.map(\.id)
            if !shown.isEmpty { round = FetchRound(feeds: shown) }
        }
        let waiterID = UUID()
        refreshWaiters[waiterID] = RefreshWaiter(remaining: Set(uniqueDue.map(\.id)))
        startWorkersIfNeeded()
        return Task { [weak self] in
            await self?.awaitRefresh(waiterID)
        }
    }

    private func enqueue(_ feed: Feed) {
        guard !fetching.contains(feed.id) else { return }
        if let index = fetchQueue.firstIndex(where: { $0.id == feed.id }) {
            if !fetchQueue[index].isSubscribed, feed.isSubscribed {
                fetchQueue.remove(at: index)
                insertSubscribed(feed)
            } else {
                fetchQueue[index] = feed
            }
            return
        }
        if feed.isSubscribed {
            insertSubscribed(feed)
        } else {
            fetchQueue.append(feed)
        }
    }

    private func insertSubscribed(_ feed: Feed) {
        if let index = fetchQueue.firstIndex(where: { !$0.isSubscribed }) {
            fetchQueue.insert(feed, at: index)
        } else {
            fetchQueue.append(feed)
        }
    }

    private func dropFromQueue(_ ids: Set<String>) {
        guard !ids.isEmpty else { return }
        var dropped: [String] = []
        fetchQueue.removeAll { queued in
            guard ids.contains(queued.id) else { return false }
            round?.drop(queued.id)
            dropped.append(queued.id)
            return true
        }
        for id in dropped { completeFeed(id) }
    }

    private func startWorkersIfNeeded() {
        let pendingWorkers = activeWorkers - fetching.count
        let needed = fetchQueue.count - pendingWorkers
        guard needed > 0, activeWorkers < Self.parallelFetches else { return }
        let count = min(Self.parallelFetches - activeWorkers, needed)
        for _ in 0..<count {
            activeWorkers += 1
            Task { await runWorker() }
        }
    }

    private func runWorker() async {
        while !fetchQueue.isEmpty {
            await limiter.acquire()
            guard !fetchQueue.isEmpty else {
                await limiter.release()
                continue
            }
            let queued = fetchQueue.removeFirst()
            guard let current = feed(queued.id) else {
                round?.drop(queued.id)
                completeFeed(queued.id)
                await limiter.release()
                continue
            }
            fetching.insert(current.id)
            let result = await Self.fetch(current, session: session, releasing: limiter)
            batchFetched = true
            finish(current, result)
            completeFeed(current.id)
        }
        activeWorkers -= 1
        startWorkersIfNeeded()
    }

    private nonisolated static func fetch(_ feed: Feed, session: URLSession,
                                          releasing limiter: FeedFetchLimiter) async -> Swift.Result<FeedFetch.Result, Error> {
        let result: Swift.Result<FeedFetch.Result, Error>
        do {
            result = .success(try await FeedFetch.get(feed, session: session))
        } catch {
            result = .failure(error)
        }
        await limiter.release()
        return result
    }

    private func completeFeed(_ id: String) {
        if fetching.isEmpty, fetchQueue.isEmpty, batchFetched {
            batchFetched = false
            pruneIfDue()
            reload()
        }
        var completed: [CheckedContinuation<Void, Never>] = []
        for (waiterID, waiter) in refreshWaiters {
            waiter.remaining.remove(id)
            if waiter.remaining.isEmpty, let continuation = waiter.continuation {
                refreshWaiters[waiterID] = nil
                completed.append(continuation)
            }
        }
        if !completed.isEmpty, reloadScheduled {
            reload()
        }
        for continuation in completed {
            continuation.resume()
        }
    }

    private func awaitRefresh(_ id: UUID) async {
        guard let waiter = refreshWaiters[id] else { return }
        if waiter.remaining.isEmpty || Task.isCancelled {
            let completed = waiter.remaining.isEmpty
            refreshWaiters[id] = nil
            if completed, reloadScheduled { reload() }
            return
        }
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                guard let waiter = refreshWaiters[id] else {
                    continuation.resume()
                    return
                }
                if waiter.remaining.isEmpty || Task.isCancelled {
                    let completed = waiter.remaining.isEmpty
                    refreshWaiters[id] = nil
                    if completed, reloadScheduled { reload() }
                    continuation.resume()
                    return
                }
                waiter.continuation = continuation
            }
        } onCancel: { [weak self] in
            Task { @MainActor in self?.cancelRefreshWaiter(id) }
        }
    }

    private func cancelRefreshWaiter(_ id: UUID) {
        guard let waiter = refreshWaiters[id], let continuation = waiter.continuation else { return }
        refreshWaiters[id] = nil
        continuation.resume()
    }

    /// Prunes once an hour at most, because each prune deletes from four tables.
    private func pruneIfDue(now: Date = Date()) {
        if let lastPrune, now.timeIntervalSince(lastPrune) < Self.pruneInterval { return }
        lastPrune = now
        let articles = protectedArticleIDs()
        let sessions = protectedSessionIDs()
        write(reloading: false) {
            _ = try $0.prune(keepingArticles: articles, keepingSessions: sessions, now: now)
        }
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
                added = try database.insertOrUpdateArticles(articles.map(\.record), dateArrived: now,
                                                            indexInSearch: feed.isSubscribed)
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
        let stored = read([]) { try $0.feeds().map(Feed.init) }
        feedsByID = Dictionary(stored.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        feeds = stored.filter(\.isSubscribed)
        suggestedFeeds = stored.filter { !$0.isSubscribed }
        suggestions = read([]) { try $0.suggestions().map(Suggestion.init) }
        revision += 1
    }
}
