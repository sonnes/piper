import Foundation
import Observation
import PiperDatabase
import Testing
@testable import Feeds

/// Serves fixed answers to the requests of a test session.
final class StubProtocol: URLProtocol {

    struct Answer {
        let status: Int
        let data: Data
        var headers: [String: String] = [:]

        init(status: Int, body: String, headers: [String: String] = [:]) {
            self.init(status: status, data: Data(body.utf8), headers: headers)
        }

        init(status: Int, data: Data, headers: [String: String] = [:]) {
            self.status = status
            self.data = data
            self.headers = headers
        }
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var answers: [String: Answer] = [:]
    nonisolated(unsafe) private static var requests: [URLRequest] = []

    /// Adds answers. Suites run in parallel, so a test never removes the answers of another.
    static func serve(_ new: [String: Answer]) {
        lock.withLock { answers.merge(new) { $1 } }
    }

    static func lastRequest(to url: String) -> URLRequest? {
        lock.withLock { requests.last { $0.url?.absoluteString == url } }
    }

    static func session() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubProtocol.self]
        return URLSession(configuration: configuration)
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let url = request.url!
        let answer = Self.lock.withLock {
            Self.requests.append(request)
            return Self.answers[url.absoluteString] ?? Answer(status: 404, body: "")
        }
        let response = HTTPURLResponse(url: url, statusCode: answer.status, httpVersion: nil, headerFields: answer.headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: answer.data)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

/// Fails each request, as a computer with no network does.
final class OfflineProtocol: URLProtocol {

    static func session() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [OfflineProtocol.self]
        return URLSession(configuration: configuration)
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
    }

    override func stopLoading() {}
}

private let rss = """
<?xml version="1.0"?>
<rss version="2.0"><channel><title>Garden Letters</title><link>https://gardenletters.example/</link>
<item><title>Planting garlic</title><link>https://gardenletters.example/garlic</link><guid>g1</guid>
<description>&lt;p&gt;The ground must be &lt;b&gt;cool&lt;/b&gt;.&lt;/p&gt;</description>
<pubDate>Thu, 12 Nov 2026 09:12:00 GMT</pubDate></item>
<item><title>Seed catalogs</title><link>https://gardenletters.example/seeds</link><guid>g2</guid></item>
<item><title>No link</title><guid>g3</guid></item>
</channel></rss>
"""

/// Records that an observed value changed. The change handler can run on any thread.
private final class ObservedChange: @unchecked Sendable {
    var fired = false
}

private func temporaryDatabase() -> URL {
    FileManager.default.temporaryDirectory.appendingPathComponent("FeedsTests-\(UUID().uuidString)/piper.sqlite")
}

@Suite(.serialized) @MainActor struct PiperDatabaseBackedStoreTests {

    private func makeStore() throws -> (FeedStore, PiperDatabase) {
        let database = try PiperDatabase(url: temporaryDatabase())
        let store = FeedStore(database: database, session: StubProtocol.session()) { Issue.record("\($0)") }
        return (store, database)
    }

    @Test func insertKeepsStateOfKnownArticles() throws {
        let (store, database) = try makeStore()
        try database.saveFeed(Feed(id: "https://a.example/feed", title: "A").record)
        let article = Article(id: "1", feedID: "https://a.example/feed", url: "https://a.example/1", title: "One",
                              summary: "", published: nil, arrived: Date())
        #expect(try database.insertOrUpdateArticles([article.record]) == 1)
        store.setArticleState(.fav, ids: ["1"])
        #expect(try database.insertOrUpdateArticles([article.record]) == 0)
        #expect(store.articles(.allUnread).isEmpty)
        #expect(store.articles(.feed("https://a.example/feed")).first?.state == .fav)
    }

    @Test func articlesWithTheSameDateKeepTheFeedOrder() throws {
        let (store, database) = try makeStore()
        try database.saveFeed(Feed(id: "f", title: "F").record)
        let date = Date(timeIntervalSince1970: 1_000_000)
        try database.insertOrUpdateArticles(["c", "a", "b"].map {
            Article(id: $0, feedID: "f", url: $0, title: $0, summary: "", published: date, arrived: date).record
        }, dateArrived: date)
        store.setRead(true, ids: ["c"])
        #expect(store.articles(.feed("f")).map(\.id) == ["c", "a", "b"])
        #expect(store.articles(.allUnread, keeping: ["c"]).map(\.id) == ["c", "a", "b"])
    }

    @Test func unreadCountsCountOnlyUnreadArticlesOfEachFeed() throws {
        let (store, database) = try makeStore()
        try database.saveFeed(Feed(id: "f", title: "F").record)
        try database.saveFeed(Feed(id: "g", title: "G").record)
        try database.insertOrUpdateArticles([("1", "f"), ("2", "f"), ("3", "g")].map {
            Article(id: $0.0, feedID: $0.1, url: $0.0, title: $0.0, summary: "", published: nil, arrived: Date()).record
        })
        store.setRead(true, ids: ["3"])
        #expect(store.unreadCounts() == ["f": 2])
    }

    @Test func unsubscribeRemovesTheArticlesOfTheFeed() throws {
        let (store, _) = try makeStore()
        store.restore(FeedSnapshot(feed: Feed(id: "f", title: "F"), articles: [
            Article(id: "1", feedID: "f", url: "u", title: "t", summary: "", published: nil, arrived: Date())
        ]))
        #expect(store.articles(.feed("f")).count == 1)
        store.unsubscribe("f")
        #expect(store.articles(.feed("f")).isEmpty)
    }

    @Test func pruneRemovesOnlyOldReadNonFavArticles() throws {
        let (store, database) = try makeStore()
        try database.saveFeed(Feed(id: "f", title: "F").record)
        let now = Date()
        let old = now.addingTimeInterval(-31 * 86_400)
        let recent = now.addingTimeInterval(-29 * 86_400)
        try database.saveArticle(Article(id: "old-read", feedID: "f", url: "u1", title: "1", summary: "", published: nil, arrived: old).record, initialState: .read, dateArrived: old)
        try database.saveArticle(Article(id: "old-unread", feedID: "f", url: "u2", title: "2", summary: "", published: nil, arrived: old).record, initialState: .unread, dateArrived: old)
        try database.saveArticle(Article(id: "old-fav", feedID: "f", url: "u3", title: "3", summary: "", published: nil, arrived: old).record, initialState: .fav, dateArrived: old)
        try database.saveArticle(Article(id: "recent-read", feedID: "f", url: "u4", title: "4", summary: "", published: nil, arrived: recent).record, initialState: .read, dateArrived: recent)

        store.prune(now: now)
        #expect(Set(store.articles(.feed("f")).map(\.id)) == ["old-unread", "old-fav", "recent-read"])
    }

    @Test func everyReadOfArticlesObservesTheRevision() throws {
        let (store, database) = try makeStore()
        try database.saveFeed(Feed(id: "f", title: "F").record)
        try database.insertOrUpdateArticles([Article(id: "1", feedID: "f", url: "u", title: "t", summary: "s",
                                                     published: Date(), arrived: Date()).record])
        let reads: [(String, () -> Void)] = [
            ("article", { _ = store.article("1") }),
            ("articles", { _ = store.articles(.allUnread) }),
            ("listArticles", { _ = store.listArticles(.allUnread) }),
            ("allArticles", { _ = store.allArticles(ofFeed: "f") }),
            ("articleCounts", { _ = store.articleCounts(days: 7) }),
            ("todayUnreadCount", { _ = store.todayUnreadCount(days: 7) })
        ]
        for (name, read) in reads {
            let changed = ObservedChange()
            withObservationTracking(read) { changed.fired = true }
            store.setRead(true, ids: ["1"])
            #expect(changed.fired, "\(name) must observe the revision")
            store.setRead(false, ids: ["1"])
        }
    }

    @Test func feedLookupObservesTheFeedListAndFindsTheFeedByID() throws {
        let (store, _) = try makeStore()
        store.restore(FeedSnapshot(feed: Feed(id: "f", title: "F"), articles: []))
        let changed = ObservedChange()
        withObservationTracking { _ = store.feed("f") } onChange: { changed.fired = true }
        store.rename("Renamed", of: "f")
        #expect(changed.fired)
        #expect(store.feed("f")?.title == "Renamed")
        #expect(store.feed("missing") == nil)
    }

    @Test func listArticlesLeaveOutTheBodies() throws {
        let (store, database) = try makeStore()
        try database.saveFeed(Feed(id: "f", title: "F").record)
        try database.insertOrUpdateArticles([Article(id: "1", feedID: "f", url: "https://f.example/1", title: "One",
                                                     summary: "Short", contentHTML: "<p>Long</p>", contentText: "Long",
                                                     published: Date(), arrived: Date()).record])
        let listed = try #require(store.listArticles(.feed("f")).first)
        #expect(listed.title == "One")
        #expect(listed.url == "https://f.example/1")
        #expect(listed.summary.isEmpty)
        #expect(listed.contentHTML == nil)
        #expect(listed.contentText == nil)
        #expect(store.article("1")?.contentText == "Long")
        #expect(store.listArticles(.allUnread).map(\.id) == store.articles(.allUnread).map(\.id))
    }

    @Test func freshStoreStartsWithNoFeeds() throws {
        let (store, _) = try makeStore()
        #expect(store.feeds.isEmpty)
    }

    @Test func allUnreadHasNoLimitAndFeedStopsAtFeedLimit() throws {
        let (store, database) = try makeStore()
        try database.saveFeed(Feed(id: "f", title: "F").record)
        let count = Article.feedLimit + 100
        let now = Date()
        try database.insertOrUpdateArticles((0..<count).map {
            let date = now.addingTimeInterval(-Double($0) * 3_600)
            return Article(id: "a\($0)", feedID: "f", url: "https://f.example/\($0)", title: "A \($0)", summary: "",
                           published: date, arrived: date).record
        }, dateArrived: now)
        #expect(store.articles(.allUnread).count == count)
        #expect(store.articles(.feed("f")).count == Article.feedLimit)
    }

    @Test func feedStatsGivePostsPerWeek() {
        let stats = FeedStats.compute(feeds: [Feed(id: "f", title: "F"), Feed(id: "q", title: "Q")], counts: ["f": 8, "q": 1])
        #expect(stats["f"] == FeedStats(postsPerWeek: 2))
        #expect(abs((stats["q"]?.postsPerWeek ?? 0) - 0.25) < 0.0001)
    }

    @Test func articleCountsCountRecentArticlesOfEachFeed() throws {
        let (store, database) = try makeStore()
        try database.saveFeed(Feed(id: "f", title: "F").record)
        let now = Date()
        try database.insertOrUpdateArticles([("a", now), ("b", now.addingTimeInterval(-3 * 86_400)), ("c", now.addingTimeInterval(-40 * 86_400))].map {
            Article(id: $0.0, feedID: "f", url: $0.0, title: $0.0, summary: "", published: $0.1, arrived: now).record
        }, dateArrived: now)
        #expect(store.articleCounts(days: 28, now: now) == ["f": 2])
    }

    // MARK: - Suggested feeds

    /// A store with the subscription `on` and the suggested feed `https://garden.example/feed`,
    /// which has the unread article `new` and the read article `seen`.
    private func makeStoreWithSuggestion() throws -> (FeedStore, PiperDatabase) {
        let (store, database) = try makeStore()
        store.restore(FeedSnapshot(feed: Feed(id: "on", title: "On", nextFetch: .distantFuture), articles: [article("mine", feed: "on")]))
        store.restore(FeedSnapshot(feed: Feed(id: Self.garden, title: "Garden", nextFetch: .distantFuture, mode: .suggested),
                          articles: [article("new", feed: Self.garden), article("seen", feed: Self.garden, state: .read)]))
        return (store, database)
    }

    private static let garden = "https://garden.example/feed"
    private static let gardenSite = Suggestion(host: "garden.example", feedURL: garden, title: "Garden", visits: 3, score: 1)

    private func article(_ id: String, feed: String, state: ArticleState = .unread) -> Article {
        Article(id: id, feedID: feed, url: "https://garden.example/\(id)", title: "Marigold \(id)", summary: "",
                published: Date(), arrived: Date(), state: state)
    }

    private func searchIDs(_ database: PiperDatabase) throws -> Set<String> {
        Set(try database.search("Marigold").map(\.refID))
    }

    @Test func aSuggestedFeedIsInNoSubscriptionListCountExportOrSearch() throws {
        let (store, database) = try makeStoreWithSuggestion()

        #expect(store.feeds.map(\.id) == ["on"])
        #expect(store.suggestedFeeds.map(\.id) == [Self.garden])
        #expect(store.feed(Self.garden)?.title == "Garden")
        #expect(store.subscription(Self.garden) == nil)
        #expect(store.subscription("on") != nil)
        #expect(store.articles(.allUnread, keeping: ["seen"]).map(\.id) == ["mine"])
        #expect(store.listArticles(.allUnread, keeping: ["seen"]).map(\.id) == ["mine"])
        #expect(store.todayUnreadCount(days: 7, keeping: ["seen"]) == 1)
        #expect(!OPMLImport.export(store.feeds).contains("garden.example"))
        #expect(try searchIDs(database) == ["mine"])
        #expect(store.articles(.feed(Self.garden)).count == 2)
    }

    @Test func subscribeTurnsASuggestionOnAndUndoTurnsItBack() async throws {
        StubProtocol.serve([Self.garden: .init(status: 304, body: "")])
        let (store, database) = try makeStoreWithSuggestion()

        await store.subscribe(url: Self.garden, title: nil)?.value
        #expect(store.feed(Self.garden)?.mode == .on)
        #expect(store.feed(Self.garden)?.title == "Garden")
        #expect(store.suggestedFeeds.isEmpty)
        #expect(try searchIDs(database) == ["mine", "new", "seen"])
        #expect(store.article("seen")?.state == .read)
        #expect(store.todayUnreadCount(days: 7) == 2)
        #expect(store.subscribe(url: Self.garden, title: nil) == nil)

        store.returnToSuggestion(Self.garden)
        #expect(store.feeds.map(\.id) == ["on"])
        #expect(store.suggestedFeeds.map(\.id) == [Self.garden])
        #expect(try searchIDs(database) == ["mine"])
        #expect(store.article("seen")?.state == .read)
        #expect(store.article("new")?.state == .unread)
    }

    @Test func anImportTurnsASuggestionOnInItsFolder() throws {
        let (store, database) = try makeStoreWithSuggestion()

        let added = store.subscribe([
            OPMLImport.Entry(feedURL: Self.garden, title: "My Garden", homePageURL: nil, folder: "Plants"),
            OPMLImport.Entry(feedURL: "on", title: "On", homePageURL: nil)
        ])

        #expect(added == 1)
        #expect(store.subscription(Self.garden)?.folder == "Plants")
        #expect(store.subscription(Self.garden)?.title == "My Garden")
        #expect(try searchIDs(database) == ["mine", "new", "seen"])
    }

    @Test func todayAndRenameLeaveASuggestionAsItIs() throws {
        let (store, _) = try makeStoreWithSuggestion()
        store.setMode(.on, of: Self.garden)
        store.setMode(.suggested, of: "on")
        store.rename("Other", of: Self.garden)
        #expect(store.feed(Self.garden)?.mode == .suggested)
        #expect(store.feed(Self.garden)?.title == "Garden")
        #expect(store.feed("on")?.mode == .on)
    }

    @Test func aFetchAndAnUndoneDeleteKeepASuggestionOutOfSearch() async throws {
        StubProtocol.serve(["https://letters.example/feed": .init(status: 200, body: rss)])
        let (store, database) = try makeStoreWithSuggestion()
        store.restore(FeedSnapshot(feed: Feed(id: "https://letters.example/feed", title: "Letters", mode: .suggested), articles: []))

        await store.refresh(id: "https://letters.example/feed").value
        #expect(store.articles(.feed("https://letters.example/feed")).count == 2)
        #expect(try database.search("garlic").isEmpty)
        #expect(store.round == nil)

        let deleted = store.articles(.feed(Self.garden))
        store.deleteArticles(ids: deleted.map(\.id))
        store.restoreArticles(deleted)
        #expect(store.articles(.feed(Self.garden)).count == 2)
        #expect(try searchIDs(database) == ["mine"])
    }

    @Test func ignoreDeletesTheSuggestedFeedAndKeepsTheHostIgnored() throws {
        let (store, _) = try makeStoreWithSuggestion()
        store.replaceSuggestions([Self.gardenSite])

        store.ignore(Self.garden)
        #expect(store.feed(Self.garden) == nil)
        #expect(store.article("new") == nil)

        store.replaceSuggestions([Self.gardenSite])
        #expect(store.suggestions.map(\.ignored) == [true])
    }

    @Test func ignoreKeepsAFavoriteAndASubscription() throws {
        let (store, _) = try makeStoreWithSuggestion()
        store.setArticleState(.fav, ids: ["seen"])

        store.ignore(Self.garden)
        #expect(store.suggestedFeeds.map(\.id) == [Self.garden])
        #expect(store.articles(.favorites).map(\.id) == ["seen"])
        #expect(store.suggestions.map(\.ignored) == [true])

        store.ignore("on")
        #expect(store.subscription("on") != nil)
    }

    @Test func readPagesCoverTheLastSevenDays() throws {
        let (store, _) = try makeStoreWithSuggestion()
        let now = Date()
        let pages = [1.0, 6, 8].map { days in
            ReadPage(url: "garden.example/\(days)", feedID: Self.garden, articleID: nil, title: "Page",
                     readAt: Date(timeIntervalSince1970: (now.timeIntervalSince1970 - days * 86_400).rounded()))
        }
        store.replaceSuggestions([Self.gardenSite])
        store.replaceReadPages(pages)
        #expect(store.readPages(now: now) == Array(pages.prefix(2)))
    }

    @Test func replaceSuggestionsKeepsIgnoredHosts() throws {
        let (store, _) = try makeStore()
        store.replaceSuggestions([Suggestion(host: "a.example", feedURL: "a", title: nil, visits: 3, score: 1)])
        store.ignore("a")
        store.replaceSuggestions([Suggestion(host: "a.example", feedURL: "x", title: nil, visits: 9, score: 9),
                                  Suggestion(host: "b.example", feedURL: nil, title: nil, visits: 1, score: 2)])
        let suggestions = store.suggestions
        #expect(suggestions.map(\.host) == ["b.example", "a.example"])
        #expect(suggestions.last?.ignored == true)
        #expect(suggestions.last?.visits == 3)
    }
}

@Suite(.serialized) struct FeedFetchTests {

    @Test func articlesSkipItemsWithNoLinkAndStripHTML() async throws {
        let parsed = try #require(try await FeedParser.parse(ParserData(url: "https://gardenletters.example/feed", data: Data(rss.utf8))))
        let articles = FeedFetch.articles(of: parsed, feedID: "f", now: Date())
        #expect(articles.count == 2)
        let garlic = try #require(articles.first { $0.title == "Planting garlic" })
        #expect(garlic.summary == "The ground must be cool .")
        #expect(garlic.published != nil)
    }

    @Test func articleIDsAreStableAcrossFetches() async throws {
        let parsed = try #require(try await FeedParser.parse(ParserData(url: "u", data: Data(rss.utf8))))
        let first = FeedFetch.articles(of: parsed, feedID: "f", now: Date()).map(\.id).sorted()
        let second = FeedFetch.articles(of: parsed, feedID: "f", now: Date()).map(\.id).sorted()
        #expect(first == second)
        #expect(FeedFetch.articles(of: parsed, feedID: "other", now: Date()).map(\.id).sorted() != first)
    }

    @Test func waitGrowsWithFailures() {
        let now = Date(timeIntervalSince1970: 0)
        #expect(FeedFetch.nextFetch(after: 0, now: now).timeIntervalSince1970 == 1800)
        #expect(FeedFetch.nextFetch(after: 2, now: now).timeIntervalSince1970 == 7200)
        #expect(FeedFetch.nextFetch(after: 99, now: now).timeIntervalSince1970 == 86_400)
    }

    @Test func conditionalGetSendsValidatorsAndReads304() async throws {
        StubProtocol.serve(["https://a.example/feed": .init(status: 304, body: "")])
        let feed = Feed(id: "https://a.example/feed", title: "A", etag: "\"v1\"", lastModified: "Thu, 12 Nov 2026 09:00:00 GMT")
        let result = try await FeedFetch.get(feed, session: StubProtocol.session())
        guard case .notModified = result else { Issue.record("Expected notModified"); return }
        #expect(StubProtocol.lastRequest(to: feed.id)?.value(forHTTPHeaderField: "If-None-Match") == "\"v1\"")
        #expect(StubProtocol.lastRequest(to: feed.id)?.value(forHTTPHeaderField: "If-Modified-Since") == "Thu, 12 Nov 2026 09:00:00 GMT")
    }
}

@Suite(.serialized) struct FeedDiscoveryTests {

    @Test func pageLinksToItsFeed() async throws {
        StubProtocol.serve([
            "https://gardenletters.example": .init(status: 200, body: """
            <html><head><title>Garden Letters</title>
            <link rel="alternate" type="application/rss+xml" title="Garden Letters" href="/feed.xml">
            </head><body></body></html>
            """),
            "https://gardenletters.example/feed.xml": .init(status: 200, body: rss)
        ])
        let found = try await FeedDiscovery.find("gardenletters.example", session: StubProtocol.session())
        #expect(found.map(\.url) == ["https://gardenletters.example/feed.xml"])
        #expect(found.first?.title == "Garden Letters")
        #expect(found.first?.format == "RSS")
        #expect(found.first?.articles == 3)
    }

    @Test func feedAddressIsReadAsItIs() async throws {
        StubProtocol.serve(["https://gardenletters.example/feed.xml": .init(status: 200, body: rss)])
        let found = try await FeedDiscovery.find("feed://gardenletters.example/feed.xml", session: StubProtocol.session())
        #expect(found.map(\.url) == ["https://gardenletters.example/feed.xml"])
    }

    @Test func pageWithNoFeedFindsNothing() async throws {
        StubProtocol.serve(["https://plain.example": .init(status: 200, body: "<html><head></head><body>Hi</body></html>")])
        let found = try await FeedDiscovery.find("https://plain.example", session: StubProtocol.session())
        #expect(found.isEmpty)
    }
}

@Suite(.serialized) @MainActor struct FeedStoreTests {

    @Test func subscribeFetchesAndCountsUnread() async throws {
        StubProtocol.serve(["https://store.example/feed.xml": .init(status: 200, body: rss, headers: ["ETag": "\"v1\""])])
        let store = FeedStore(url: temporaryDatabase(), session: StubProtocol.session()) { Issue.record("\($0)") }
        let fetch = try #require(store.subscribe(url: "https://store.example/feed.xml", title: nil))
        #expect(store.subscribe(url: "https://store.example/feed.xml", title: nil) == nil)
        await fetch.value
        let feed = try #require(store.feeds.first)
        #expect(feed.title == "Garden Letters")
        #expect(feed.etag == "\"v1\"")
        #expect(feed.home == "https://gardenletters.example/")
        #expect(store.articles(.allUnread).count == 2)

        store.setRead(true, ids: store.articles(.allUnread).map(\.id))
        #expect(store.articles(.allUnread).isEmpty)
    }

    @Test func failedFetchRecordsTheReason() async throws {
        let store = FeedStore(url: temporaryDatabase(), session: StubProtocol.session()) { Issue.record("\($0)") }
        await store.subscribe(url: "https://gone.example/feed", title: "Gone")?.value
        let feed = try #require(store.feeds.first)
        #expect(feed.failures == 1)
        #expect(feed.error == "The server answered 404.")
    }

    @Test func aRefreshPrunesAtMostOnceAnHour() async throws {
        StubProtocol.serve(["https://prune.example/feed": .init(status: 304, body: "")])
        let url = temporaryDatabase()
        let store = FeedStore(url: url, session: StubProtocol.session()) { Issue.record("\($0)") }
        await store.subscribe(url: "https://prune.example/feed", title: "Prune")?.value
        let database = try PiperDatabase(url: url)
        let old = Date().addingTimeInterval(-40 * 86_400)
        try database.saveArticle(Article(id: "old", feedID: "https://prune.example/feed", url: "u", title: "Old",
                                         summary: "", published: old, arrived: old).record, initialState: .read, dateArrived: old)

        // The first refresh pruned. The second refresh in the same hour does not.
        await store.refreshAll().value
        #expect(store.article("old") != nil)
        store.prune()
        #expect(store.article("old") == nil)
    }

    @Test func refreshAllShowsARoundOfTheFeedsThatReachToday() async throws {
        let empty = """
        <?xml version="1.0"?><rss version="2.0"><channel><title>Round A</title></channel></rss>
        """
        StubProtocol.serve(["https://round-a.example/feed": .init(status: 200, body: empty),
                            "https://round-off.example/feed": .init(status: 200, body: rss)])
        let store = FeedStore(url: temporaryDatabase(), session: StubProtocol.session()) { Issue.record("\($0)") }
        await store.subscribe(url: "https://round-a.example/feed", title: "A")?.value
        await store.subscribe(url: "https://round-gone.example/feed", title: "Gone")?.value
        await store.subscribe(url: "https://round-off.example/feed", title: "Off")?.value
        store.setMode(.off, of: "https://round-off.example/feed")
        #expect(store.round == nil)

        StubProtocol.serve(["https://round-a.example/feed": .init(status: 200, body: rss)])
        let fetch = store.refreshAll()
        let started = try #require(store.round)
        #expect(Set(started.feeds) == ["https://round-a.example/feed", "https://round-gone.example/feed"])
        #expect(!started.isFinished)
        await fetch.value

        let round = try #require(store.round)
        #expect(round.isFinished)
        #expect(round.failed == ["https://round-gone.example/feed"])
        #expect(round.newPosts == 2)
    }
}

@Suite struct OPMLImportTests {

    @Test func readsFeedsInFolders() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("Subscriptions-\(UUID().uuidString).opml")
        try """
        <?xml version="1.0"?><opml version="1.1"><head><title>Subs</title></head><body>
        <outline text="Garden Letters" type="rss" xmlUrl="https://gardenletters.example/feed.xml" htmlUrl="https://gardenletters.example/"/>
        <outline text="Tools"><outline text="Small Tools" type="rss" xmlUrl="https://smalltools.example/rss"/></outline>
        </body></opml>
        """.write(to: file, atomically: true, encoding: .utf8)
        let feeds = try OPMLImport.feeds(in: file)
        #expect(feeds.map(\.feedURL) == ["https://gardenletters.example/feed.xml", "https://smalltools.example/rss"])
        #expect(feeds.first?.homePageURL == "https://gardenletters.example/")
    }

    @Test func missingFileExplainsTheFix() {
        #expect(throws: FeedError.self) { try OPMLImport.feeds(in: URL(fileURLWithPath: "/nonexistent/Subscriptions.opml")) }
    }
}

/// A PNG image of one pixel.
private let pixel = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==")!

@Suite(.serialized) struct FaviconTests {

    @Test func pageIconsComeBeforeTheFallback() async {
        StubProtocol.serve(["https://icons.example/": .init(status: 200, body: """
        <html><head>
        <link rel="icon" type="image/svg+xml" href="/icon.svg">
        <link rel="icon" href="/img/icon-32.png">
        <link rel="apple-touch-icon" href="/touch.png">
        </head></html>
        """)])
        let candidates = await FaviconStore.candidates("icons.example", session: StubProtocol.session())
        #expect(candidates.map(\.absoluteString) == [
            "https://icons.example/img/icon-32.png",
            "https://icons.example/favicon.ico",
            "https://icons.example/touch.png"
        ])
    }

    @Test func findSkipsAnAnswerThatIsNotAnImage() async {
        StubProtocol.serve([
            "https://broken-icon.example/": .init(status: 200, body: "<link rel=\"icon\" href=\"/a.png\">"),
            "https://broken-icon.example/a.png": .init(status: 200, body: "<html>Not found</html>"),
            "https://broken-icon.example/favicon.ico": .init(status: 200, data: pixel)
        ])
        let data = await FaviconStore.find("broken-icon.example", session: StubProtocol.session())
        #expect(data == pixel)
    }

    @Test func siteWithNoIconFindsNothing() async {
        let data = await FaviconStore.find("no-icon.example", session: StubProtocol.session())
        #expect(data == nil)
    }

    @Test @MainActor func storeKeepsTheIconOnDisk() async {
        StubProtocol.serve(["https://kept-icon.example/favicon.ico": .init(status: 200, data: pixel)])
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("FaviconTests-\(UUID().uuidString)")
        let store = FaviconStore(folder: folder, session: StubProtocol.session())
        #expect(store.image(for: "www.Kept-Icon.example") == nil)
        #expect(await store.load("www.Kept-Icon.example").value == pixel)
        #expect(await store.loadImage(for: "www.Kept-Icon.example") != nil)
        #expect(store.image(for: "kept-icon.example") != nil)

        let restarted = FaviconStore(folder: folder, session: OfflineProtocol.session())
        #expect(await restarted.load("kept-icon.example").value == pixel)
    }
}
