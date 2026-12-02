import CSQLite
import Foundation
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

private func temporaryDatabase() -> URL {
    FileManager.default.temporaryDirectory.appendingPathComponent("FeedsTests-\(UUID().uuidString)/Feeds.sqlite")
}

@Suite(.serialized) struct FeedDatabaseTests {

    @Test func insertKeepsReadMarksOfKnownArticles() throws {
        let database = try FeedDatabase(url: temporaryDatabase())
        try database.save(Feed(id: "https://a.example/feed", title: "A"))
        let article = Article(id: "1", feedID: "https://a.example/feed", url: "https://a.example/1", title: "One",
                              summary: "", published: nil, arrived: Date())
        #expect(try database.insert([article]) == 1)
        try database.setRead(true, ids: ["1"])
        #expect(try database.insert([article]) == 0)
        #expect(try database.articles(.allUnread).isEmpty)
        #expect(try database.articles(.feed("https://a.example/feed")).first?.read == true)
    }

    @Test func articlesWithTheSameDateKeepTheFeedOrder() throws {
        let database = try FeedDatabase(url: temporaryDatabase())
        try database.save(Feed(id: "f", title: "F"))
        let date = Date(timeIntervalSince1970: 1_000_000)
        try database.insert(["c", "a", "b"].map {
            Article(id: $0, feedID: "f", url: $0, title: $0, summary: "", published: date, arrived: date)
        })
        try database.setRead(true, ids: ["c"])
        #expect(try database.articles(.feed("f")).map(\.id) == ["c", "a", "b"])
        #expect(try database.articles(.allUnread, keeping: ["c"]).map(\.id) == ["c", "a", "b"])
    }

    @Test func unreadCountsCountOnlyUnreadArticlesOfEachFeed() throws {
        let database = try FeedDatabase(url: temporaryDatabase())
        try database.save(Feed(id: "f", title: "F"))
        try database.save(Feed(id: "g", title: "G"))
        try database.insert([("1", "f"), ("2", "f"), ("3", "g")].map {
            Article(id: $0.0, feedID: $0.1, url: $0.0, title: $0.0, summary: "", published: nil, arrived: Date())
        })
        try database.setRead(true, ids: ["3"])
        #expect(try database.unreadCounts() == ["f": 2])
    }

    @Test func deleteFeedRemovesItsArticles() throws {
        let database = try FeedDatabase(url: temporaryDatabase())
        try database.save(Feed(id: "f", title: "F"))
        try database.insert([Article(id: "1", feedID: "f", url: "u", title: "t", summary: "", published: nil, arrived: Date())])
        try database.delete(feed: "f")
        #expect(try database.articles(.feed("f")).isEmpty)
    }

    @Test func pruneRemovesOnlyOldReadArticles() throws {
        let database = try FeedDatabase(url: temporaryDatabase())
        try database.save(Feed(id: "f", title: "F"))
        let now = Date()
        let old = now.addingTimeInterval(-31 * 86_400)
        let recent = now.addingTimeInterval(-29 * 86_400)
        try database.insert([("old-read", old), ("old-unread", old), ("recent-read", recent)].map {
            Article(id: $0.0, feedID: "f", url: $0.0, title: $0.0, summary: "", published: nil, arrived: $0.1)
        })
        try database.setRead(true, ids: ["old-read", "recent-read"])
        try database.prune(before: now.addingTimeInterval(-Double(FeedStore.keepDays) * 86_400))
        #expect(Set(try database.articles(.feed("f")).map(\.id)) == ["old-unread", "recent-read"])
    }

    @Test func feedModeSavesAndAnOldDatabaseGetsTheColumn() throws {
        let url = temporaryDatabase()
        #expect(Feed(id: "n", title: "N").mode == .on)
        do {
            let database = try FeedDatabase(url: url)
            try database.save(Feed(id: "f", title: "F", mode: .off))
            #expect(try database.feeds().first?.mode == .off)
        }
        #expect(try FeedDatabase(url: url).feeds().first?.mode == .off)

        // A database of an older version has no mode column. Each feed takes On.
        // A mode that this version does not know also reads as On.
        let old = temporaryDatabase()
        try FileManager.default.createDirectory(at: old.deletingLastPathComponent(), withIntermediateDirectories: true)
        var handle: OpaquePointer?
        #expect(sqlite3_open(old.path, &handle) == SQLITE_OK)
        sqlite3_exec(handle, """
        CREATE TABLE feeds (id TEXT PRIMARY KEY, title TEXT NOT NULL, home TEXT, etag TEXT, last_modified TEXT,
          failures INTEGER NOT NULL DEFAULT 0, next_fetch REAL NOT NULL, error TEXT);
        INSERT INTO feeds (id, title, next_fetch) VALUES ('g', 'G', 0);
        """, nil, nil, nil)
        sqlite3_close(handle)
        #expect(try FeedDatabase(url: old).feeds().map(\.mode) == [.on])
        #expect(sqlite3_open(old.path, &handle) == SQLITE_OK)
        sqlite3_exec(handle, "UPDATE feeds SET mode = 'weekly'", nil, nil, nil)
        sqlite3_close(handle)
        #expect(try FeedDatabase(url: old).feeds().map(\.mode) == [.on])
    }

    /// All Unread reads every unread article. The list of one feed stops at `feedLimit`.
    @Test func allUnreadHasNoLimit() throws {
        let database = try FeedDatabase(url: temporaryDatabase())
        try database.save(Feed(id: "f", title: "F"))
        let count = FeedDatabase.feedLimit + 100
        let now = Date()
        try database.insert((0..<count).map {
            let date = now.addingTimeInterval(-Double($0) * 3_600)
            return Article(id: "a\($0)", feedID: "f", url: "https://f.example/\($0)", title: "A \($0)", summary: "",
                           published: date, arrived: date)
        })
        #expect(try database.articles(.allUnread).count == count)
        #expect(try database.articles(.feed("f")).count == FeedDatabase.feedLimit)
    }

    /// The line under Today counts the unread articles of On feeds that are older than the days of Today.
    @Test func olderUnreadCountSkipsReadRecentAndOffArticles() throws {
        let database = try FeedDatabase(url: temporaryDatabase())
        try database.save(Feed(id: "on", title: "On"))
        try database.save(Feed(id: "off", title: "Off", mode: .off))
        let now = Date()
        let old = now.addingTimeInterval(-10 * 86_400)
        try database.insert([("a", "on", old), ("b", "on", old), ("c", "on", now), ("d", "off", old)].map {
            Article(id: $0.0, feedID: $0.1, url: $0.0, title: $0.0, summary: "", published: $0.2, arrived: now)
        })
        try database.setRead(true, ids: ["b"])
        #expect(try database.olderUnreadCount(before: now.addingTimeInterval(-7 * 86_400)) == 1)
    }

    @Test func feedStatsGivePostsPerWeek() {
        let stats = FeedStats.compute(feeds: [Feed(id: "f", title: "F"), Feed(id: "q", title: "Q")], counts: ["f": 8, "q": 1])
        #expect(stats["f"] == FeedStats(postsPerWeek: 2))
        #expect(abs((stats["q"]?.postsPerWeek ?? 0) - 0.25) < 0.0001)
    }

    @Test func articleCountsCountRecentArticlesOfEachFeed() throws {
        let database = try FeedDatabase(url: temporaryDatabase())
        try database.save(Feed(id: "f", title: "F"))
        let now = Date()
        try database.insert([("a", now), ("b", now.addingTimeInterval(-3 * 86_400)), ("c", now.addingTimeInterval(-40 * 86_400))].map {
            Article(id: $0.0, feedID: "f", url: $0.0, title: $0.0, summary: "", published: $0.1, arrived: now)
        })
        #expect(try database.articleCounts(since: now.addingTimeInterval(-28 * 86_400)) == ["f": 2])
    }

    @Test func replaceSuggestionsKeepsIgnoredHosts() throws {
        let database = try FeedDatabase(url: temporaryDatabase())
        try database.replaceSuggestions([Suggestion(host: "a.example", feedURL: nil, title: nil, visits: 3, score: 1)])
        try database.ignore(host: "a.example")
        try database.replaceSuggestions([Suggestion(host: "a.example", feedURL: "x", title: nil, visits: 9, score: 9),
                                         Suggestion(host: "b.example", feedURL: nil, title: nil, visits: 1, score: 2)])
        let suggestions = try database.suggestions()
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
        #expect(store.icon(for: "www.Kept-Icon.example") == nil)
        #expect(await store.load("www.Kept-Icon.example").value == pixel)
        #expect(store.icon(for: "kept-icon.example") == pixel)

        let restarted = FaviconStore(folder: folder, session: OfflineProtocol.session())
        #expect(await restarted.load("kept-icon.example").value == pixel)
    }
}
