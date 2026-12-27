import CSQLite
import Feeds
import History
import PiperDatabase
import XCTest
@testable import Piper

/// Serves the fictional sites of a scan. An address with no answer gives 404, and `offline` fails each request.
final class SiteStub: URLProtocol {

    private static let lock = NSLock()
    nonisolated(unsafe) private static var answers: [String: String] = [:]
    nonisolated(unsafe) private static var requests: [String] = []
    nonisolated(unsafe) private static var isOffline = false

    static func reset(_ new: [String: String]) {
        lock.withLock { (answers, requests, isOffline) = (new, [], false) }
    }

    static func setOffline(_ offline: Bool) { lock.withLock { isOffline = offline } }
    static func count(_ url: String) -> Int { lock.withLock { requests.filter { $0 == url }.count } }
    static var total: Int { lock.withLock { requests.count } }

    static func session() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [SiteStub.self]
        return URLSession(configuration: configuration)
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let url = request.url!
        let (answer, offline) = Self.lock.withLock {
            Self.requests.append(url.absoluteString)
            return (Self.answers[url.absoluteString], Self.isOffline)
        }
        if offline {
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
            return
        }
        let response = HTTPURLResponse(url: url, statusCode: answer == nil ? 404 : 200, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data((answer ?? "").utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

/// Tracks concurrent in-flight requests across `FeedStore` and `SiteScan`, with an optional hold gate.
final class GatedSiteStub: URLProtocol {

    private final class Handle: @unchecked Sendable {
        weak var owner: GatedSiteStub?

        init(_ owner: GatedSiteStub) {
            self.owner = owner
        }
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var answers: [String: String] = [:]
    nonisolated(unsafe) private static var holding = false
    nonisolated(unsafe) private static var delay: Duration?
    nonisolated(unsafe) private static var _currentInFlight = 0
    nonisolated(unsafe) private static var _maxInFlight = 0
    nonisolated(unsafe) private static var held: [UUID: @Sendable () -> Void] = [:]
    nonisolated(unsafe) private static var waiters: [(target: Int, continuation: CheckedContinuation<Void, Never>)] = []

    static var currentInFlight: Int { lock.withLock { _currentInFlight } }
    static var maxInFlight: Int { lock.withLock { _maxInFlight } }

    static func configure(answers new: [String: String], holding hold: Bool, delay newDelay: Duration? = nil) {
        lock.withLock {
            answers = new
            holding = hold
            delay = newDelay
            _currentInFlight = 0
            _maxInFlight = 0
            held.removeAll()
            waiters.removeAll()
        }
    }

    static func session() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [GatedSiteStub.self]
        configuration.httpMaximumConnectionsPerHost = 32
        return URLSession(configuration: configuration)
    }

    static func waitForInFlight(_ target: Int) async {
        await withCheckedContinuation { continuation in
            let ready = lock.withLock { () -> Bool in
                if _currentInFlight >= target { return true }
                waiters.append((target, continuation))
                return false
            }
            if ready { continuation.resume() }
        }
    }

    static func releaseAll() {
        let callbacks = lock.withLock { () -> [@Sendable () -> Void] in
            holding = false
            let list = Array(held.values)
            held.removeAll()
            return list
        }
        for callback in callbacks { callback() }
    }

    private let requestID = UUID()
    private var finished = false

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let url = request.url!
        let handle = Handle(self)
        let (shouldHold, delay, ready) = Self.lock.withLock { () -> (Bool, Duration?, [CheckedContinuation<Void, Never>]) in
            Self._currentInFlight += 1
            Self._maxInFlight = max(Self._maxInFlight, Self._currentInFlight)
            var woken: [CheckedContinuation<Void, Never>] = []
            Self.waiters.removeAll { waiter in
                guard Self._currentInFlight >= waiter.target else { return false }
                woken.append(waiter.continuation)
                return true
            }
            if Self.holding {
                let configuredDelay = Self.delay
                Self.held[requestID] = {
                    if let configuredDelay {
                        Task {
                            try? await Task.sleep(for: configuredDelay)
                            handle.owner?.deliver(url: url)
                        }
                    } else {
                        Task { handle.owner?.deliver(url: url) }
                    }
                }
                return (true, nil, woken)
            }
            return (false, Self.delay, woken)
        }
        for continuation in ready { continuation.resume() }
        if shouldHold { return }
        if let delay {
            Task {
                try? await Task.sleep(for: delay)
                handle.owner?.deliver(url: url)
            }
        } else {
            deliver(url: url)
        }
    }

    override func stopLoading() {
        Self.lock.withLock {
            guard !finished else { return }
            finished = true
            Self.held[requestID] = nil
            Self._currentInFlight -= 1
        }
    }

    private func deliver(url: URL) {
        let body = Self.lock.withLock { () -> String?? in
            guard !finished else { return nil }
            finished = true
            Self.held[requestID] = nil
            Self._currentInFlight -= 1
            return .some(Self.answers[url.absoluteString])
        }
        guard let matched = body else { return }
        let response = HTTPURLResponse(url: url, statusCode: matched == nil ? 404 : 200, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data((matched ?? "").utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

@MainActor
final class SiteScanTests: XCTestCase {

    private static let rivers = "https://rivers.example/feed"
    private static let birds = "https://birds.example/feed"
    private static let day: TimeInterval = 86_400
    private nonisolated static let mainHistory = "Safari/History.db"
    private nonisolated static let workHistory = "Containers/com.apple.Safari/Data/Library/Safari/Profiles/11111111-AAAA/History.db"
    private nonisolated static let historySchema = """
    CREATE TABLE history_items (id INTEGER PRIMARY KEY, url TEXT UNIQUE);
    CREATE TABLE history_visits (history_item INTEGER, title TEXT, visit_time REAL);
    """

    private var library: URL!
    private var database: PiperDatabase!
    private var feeds: FeedStore!
    private var preferences: UserDefaults!
    private var scan: SiteScan!
    private let now = Date(timeIntervalSince1970: Date().timeIntervalSince1970.rounded())

    override func setUp() async throws {
        library = FileManager.default.temporaryDirectory.appendingPathComponent("SiteScanTests-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: library.appendingPathComponent("Safari"), withIntermediateDirectories: true)
        try history(Self.historySchema)
        database = try PiperDatabase(url: library.appendingPathComponent("piper.sqlite"))
        feeds = FeedStore(database: database, session: SiteStub.session()) { XCTFail("\($0)") }
        preferences = temporaryDefaults()
        scan = SiteScan(feeds: feeds, preferences: preferences, session: SiteStub.session(), library: library,
                        defaultBrowser: { DefaultBrowser(name: "Safari", isSupported: true) })
        SiteStub.reset([
            "https://rivers.example": Self.page(feeds: ["/feed", "/links"]),
            Self.rivers: Self.rss("Slow Rivers", posts: ["https://rivers.example/bed", "https://rivers.example/walking"]),
            "https://rivers.example/links": Self.rss("Links", posts: ["https://rivers.example/link"]),
            Self.birds: Self.rss("City Birds", posts: ["https://birds.example/swifts", "https://birds.example/gulls"]),
        ])
    }

    override func tearDown() async throws {
        database.close()
        try? FileManager.default.removeItem(at: library)
    }

    // MARK: - Suggestions

    func testAScanSuggestsAReadSiteAndMarksItsReadPost() async throws {
        try visit("https://www.rivers.example/bed/?utm_source=x", "The old bed", daysAgo: 1)

        await runScan()

        XCTAssertEqual(scan.state, .idle)
        XCTAssertEqual(feeds.suggestedFeeds.map(\.title), ["Slow Rivers"])
        XCTAssertTrue(feeds.feeds.isEmpty)
        XCTAssertNil(feeds.round)
        XCTAssertEqual(feeds.suggestions.first?.feedCount, 2)
        XCTAssertEqual(feeds.suggestions.first?.checkedAt, now)
        XCTAssertEqual(state("https://rivers.example/bed"), .read)
        XCTAssertEqual(state("https://rivers.example/walking"), .unread)
        let page = try XCTUnwrap(feeds.readPages(now: now).first)
        XCTAssertEqual(page.url, "rivers.example/bed")
        XCTAssertEqual(page.title, "The old bed")
        XCTAssertEqual(page.feedID, Self.rivers)
        XCTAssertNotNil(page.articleID)
    }

    func testASiteIsCheckedForFeedsOnceAWeek() async throws {
        try visit("https://rivers.example/bed", "Bed", daysAgo: 0)
        try visit("https://nofeed.example/a", "A", daysAgo: 0)
        for hours in [0.0, 1, 24 * 6.9] { await runScan(after: hours * 3_600) }
        XCTAssertEqual(SiteStub.count("https://rivers.example"), 1)
        XCTAssertEqual(SiteStub.count("https://nofeed.example"), 1)

        try visit("https://rivers.example/walking", "Walking", daysAgo: -7)
        await runScan(after: 7.1 * Self.day)
        XCTAssertEqual(SiteStub.count("https://rivers.example"), 2)
    }

    func testAnOfflineCheckDoesNotCount() async throws {
        try visit("https://rivers.example/bed", "Bed", daysAgo: 0)
        SiteStub.setOffline(true)
        await runScan()
        XCTAssertNil(feeds.suggestions.first?.checkedAt)
        SiteStub.setOffline(false)

        await runScan(after: 3_600)
        XCTAssertEqual(feeds.suggestedFeeds.count, 1)
    }

    func testAFailedSuggestedFetchWaits() async throws {
        feeds.restore(FeedSnapshot(feed: Feed(id: "https://down.example/feed", title: "Down", home: "https://down.example", mode: .suggested),
                                   articles: [], sites: [
            Suggestion(host: "down.example", feedURL: "https://down.example/feed", title: "Down", visits: 1, score: 1, checkedAt: now, feedCount: 1)
        ]))
        try visit("https://down.example/a", "A", daysAgo: 0)
        await runScan()
        await runScan()
        XCTAssertEqual(feeds.feed("https://down.example/feed")?.failures, 1)
        XCTAssertEqual(SiteStub.count("https://down.example/feed"), 1)
    }

    func testAnIgnoredSiteIsNotCheckedFetchedOrLogged() async throws {
        try visit("https://rivers.example/bed", "Bed", daysAgo: 0)
        await runScan()
        let article = try XCTUnwrap(feeds.articles(.feed(Self.rivers)).first)
        feeds.setArticleState(.fav, ids: [article.id])
        feeds.ignore(Self.rivers)
        XCTAssertTrue(feeds.readPages(now: now).isEmpty)
        let requests = SiteStub.total

        await runScan(after: 8 * Self.day)
        await runScan()

        XCTAssertEqual(feeds.suggestedFeeds.count, 1, "The favorite keeps the feed.")
        XCTAssertTrue(feeds.activeSuggestions.isEmpty)
        XCTAssertTrue(feeds.readPages(now: now).isEmpty)
        XCTAssertEqual(SiteStub.total, requests)
    }

    func testASiteWithNoVisitInTheWeekLosesItsSuggestedFeed() async throws {
        try visit("https://rivers.example/bed", "Bed", daysAgo: 6)
        await runScan()
        XCTAssertEqual(feeds.suggestedFeeds.count, 1)

        await runScan(after: 2 * Self.day)
        XCTAssertTrue(feeds.suggestedFeeds.isEmpty)
        XCTAssertTrue(feeds.readPages(now: .distantPast).isEmpty)
    }

    func testAFavoriteKeepsTheFeedOfASiteThatLeftTheWeek() async throws {
        try visit("https://rivers.example/bed", "Bed", daysAgo: 6)
        await runScan()
        feeds.setArticleState(.fav, ids: [try XCTUnwrap(feeds.articles(.feed(Self.rivers)).first).id])

        await runScan(after: 2 * Self.day)
        XCTAssertEqual(feeds.suggestedFeeds.count, 1)
        XCTAssertTrue(feeds.activeSuggestions.isEmpty)
    }

    // MARK: - Matching

    func testASubscribedSiteMatchesOutsideTheBestThirty() async throws {
        subscribeToBirds()
        try visit("https://birds.example/swifts", "Swifts", daysAgo: 6)
        for index in 0..<31 {
            for _ in 0..<2 { try visit("https://s\(index).example/a", "A", daysAgo: 0) }
        }
        await runScan()

        XCTAssertEqual(state("https://birds.example/swifts"), .read)
        XCTAssertEqual(state("https://birds.example/gulls"), .unread)
        XCTAssertEqual(feeds.readPages(now: now).map(\.url), ["birds.example/swifts"])
        XCTAssertEqual(SiteStub.count("https://birds.example"), 0)
    }

    func testAnArticleThatTheUserMarksUnreadStaysUnreadUntilTheNextVisit() async throws {
        subscribeToBirds()
        try visit("https://birds.example/swifts", "Swifts", daysAgo: 1)
        await runScan()
        let id = try XCTUnwrap(article("https://birds.example/swifts")).id
        feeds.setRead(false, ids: [id])

        await runScan()
        XCTAssertEqual(feeds.article(id)?.state, .unread)

        try visit("https://birds.example/swifts", "Swifts", daysAgo: 0)
        await runScan()
        XCTAssertEqual(feeds.article(id)?.state, .read)
    }

    func testAVisitDoesNotChangeAFavorite() async throws {
        subscribeToBirds()
        let id = try XCTUnwrap(article("https://birds.example/swifts")).id
        feeds.setArticleState(.fav, ids: [id])
        try visit("https://birds.example/swifts", "Swifts", daysAgo: 0)
        await runScan()
        XCTAssertEqual(feeds.article(id)?.state, .fav)
    }

    func testAPageThatComesToTheFeedLaterIsMarkedThen() async throws {
        feeds.restore(FeedSnapshot(feed: Feed(id: Self.birds, title: "City Birds", home: "https://birds.example", nextFetch: .distantFuture), articles: []))
        try visit("https://birds.example/swifts", "Swifts", daysAgo: 1)
        await runScan()
        XCTAssertNil(try XCTUnwrap(feeds.readPages(now: now).first).articleID)

        subscribeToBirds()
        await runScan()
        XCTAssertEqual(state("https://birds.example/swifts"), .read)
    }

    func testAPageWithNoPathOrNoTitleIsNotInTheLog() async throws {
        subscribeToBirds()
        try visit("https://birds.example/", "Home", daysAgo: 0)
        try visit("https://birds.example/untitled", nil, daysAgo: 0)
        try visit("https://birds.example/about", "About", daysAgo: 1)
        try visit("https://birds.example/about", nil, daysAgo: 0)
        await runScan()
        let pages = feeds.readPages(now: now)
        XCTAssertEqual(pages.map(\.url), ["birds.example/about"])
        XCTAssertEqual(pages.first?.title, "About")
        XCTAssertEqual(pages.first?.readAt, now)
    }

    func testASubscriptionToAPartOfAHostHoldsOnlyItsPages() {
        let site = ReadLog.Site(feedID: "f", host: "video.example", path: "/channel/a")
        let visits = ["https://video.example/watch", "https://video.example/channel/a/live", "https://video.example/channel/ab"]
            .map { Visit(url: $0, title: "T", date: now) }
        XCTAssertEqual(ReadLog(visits: visits, links: [], sites: [site], stored: []).pages.map(\.url), ["video.example/channel/a/live"])
    }

    // MARK: - Unsubscribe

    func testUnsubscribeIgnoresTheSiteAndUndoRestoresItsReadPages() async throws {
        subscribeToBirds()
        try visit("https://birds.example/swifts", "Swifts", daysAgo: 1)
        await runScan()
        let id = try XCTUnwrap(article("https://birds.example/swifts")).id
        feeds.setRead(false, ids: [id])
        let pages = feeds.readPages(now: now)
        let snapshot = try XCTUnwrap(feeds.snapshot(of: Self.birds))

        feeds.unsubscribe(Self.birds)
        XCTAssertEqual(feeds.ignoredHosts, ["birds.example"])
        await runScan()
        XCTAssertEqual(SiteStub.count("https://birds.example"), 0)
        XCTAssertTrue(feeds.suggestedFeeds.isEmpty)

        feeds.restore(snapshot)
        XCTAssertTrue(feeds.ignoredHosts.isEmpty)
        XCTAssertFalse(feeds.suggestions.contains(where: \.ignored))
        XCTAssertEqual(feeds.readPages(now: now), pages)
        await runScan()
        XCTAssertEqual(feeds.article(id)?.state, .unread)
    }

    func testSubscribeClearsTheIgnoredState() async throws {
        subscribeToBirds()
        feeds.unsubscribe(Self.birds)
        await feeds.subscribe(url: Self.birds, title: nil, home: "https://birds.example")?.value
        XCTAssertFalse(feeds.suggestions.contains(where: \.ignored))
    }

    // MARK: - Switch

    func testTheSwitchRemovesTheSuggestionsAndTheLogAndStopsTheScan() async throws {
        subscribeToBirds()
        try visit("https://birds.example/swifts", "Swifts", daysAgo: 0)
        try visit("https://rivers.example/bed", "Bed", daysAgo: 0)
        await runScan()
        XCTAssertEqual(feeds.readPages(now: now).count, 2)

        scan.usesHistory = false
        XCTAssertTrue(feeds.suggestedFeeds.isEmpty)
        XCTAssertTrue(feeds.suggestions.isEmpty)
        XCTAssertTrue(feeds.readPages(now: now).isEmpty)
        XCTAssertEqual(feeds.feeds.map(\.id), [Self.birds])
        XCTAssertNil(scan.scan())
    }

    func testTheSwitchStopsAScanThatRuns() async throws {
        try visit("https://rivers.example/bed", "Bed", daysAgo: 0)
        let running = scan.scan(now: now)
        scan.usesHistory = false
        await running?.value
        XCTAssertEqual(scan.state, .idle)
        XCTAssertTrue(feeds.suggestions.isEmpty)
        XCTAssertTrue(feeds.suggestedFeeds.isEmpty)
    }

    func testRefreshAndScanShareTheFourSlotCapAndCancelCleanlyWhileWaiting() async throws {
        var answers: [String: String] = [:]
        for index in 0..<6 {
            let subURL = "https://sub-\(index).example/feed"
            answers[subURL] = Self.rss("Sub \(index)", posts: ["https://sub-\(index).example/post"])
            let siteHost = "disc-\(index).example"
            answers["https://\(siteHost)"] = "<link rel=\"alternate\" type=\"application/rss+xml\" href=\"https://\(siteHost)/feed\">"
            answers["https://\(siteHost)/feed"] = Self.rss("Disc \(index)", posts: ["https://\(siteHost)/a"])
            try visit("https://\(siteHost)/a", "Post \(index)", daysAgo: 0)
        }
        GatedSiteStub.configure(answers: answers, holding: true, delay: .milliseconds(5))
        let gatedFeeds = FeedStore(database: database, session: GatedSiteStub.session()) { XCTFail("\($0)") }
        for index in 0..<6 {
            let subURL = "https://sub-\(index).example/feed"
            gatedFeeds.restore(FeedSnapshot(feed: Feed(id: subURL, title: "Sub \(index)", nextFetch: .distantFuture), articles: []))
        }
        let gatedScan = SiteScan(feeds: gatedFeeds, preferences: preferences, session: GatedSiteStub.session(), library: library,
                                 defaultBrowser: { DefaultBrowser(name: "Safari", isSupported: true) })

        // Hold all 4 limiter slots with FeedStore refreshes, then start SiteScan and cancel it while queued.
        let heldRefresh = gatedFeeds.refreshAll()
        await GatedSiteStub.waitForInFlight(FeedStore.parallelFetches)
        XCTAssertEqual(gatedFeeds.fetching.count, FeedStore.parallelFetches)

        let cancelledScan = try XCTUnwrap(gatedScan.scan(now: now))
        try await Task.sleep(for: .milliseconds(40))
        XCTAssertEqual(GatedSiteStub.currentInFlight, FeedStore.parallelFetches)
        XCTAssertEqual(GatedSiteStub.maxInFlight, FeedStore.parallelFetches)

        gatedScan.usesHistory = false
        await cancelledScan.value
        XCTAssertEqual(gatedScan.state, .idle)
        XCTAssertEqual(GatedSiteStub.currentInFlight, FeedStore.parallelFetches)

        GatedSiteStub.releaseAll()
        await heldRefresh.value
        XCTAssertTrue(gatedFeeds.fetching.isEmpty)
        XCTAssertLessThanOrEqual(GatedSiteStub.maxInFlight, FeedStore.parallelFetches)

        // Re-enable history and run FeedStore.refreshAll() and SiteScan.scan() concurrently: combined maxInFlight stays <= 4.
        GatedSiteStub.configure(answers: answers, holding: false, delay: .milliseconds(8))
        let concurrentRefresh = gatedFeeds.refreshAll()
        gatedScan.usesHistory = true
        await concurrentRefresh.value
        while gatedScan.state == .scanning {
            try await Task.sleep(for: .milliseconds(10))
        }

        XCTAssertEqual(gatedScan.state, .idle)
        XCTAssertLessThanOrEqual(GatedSiteStub.maxInFlight, FeedStore.parallelFetches)
        XCTAssertEqual(GatedSiteStub.maxInFlight, FeedStore.parallelFetches)
        XCTAssertEqual(gatedFeeds.suggestedFeeds.count, 6)
    }

    func testAHistoryThatPiperCannotReadRemovesNothing() async throws {
        try visit("https://rivers.example/bed", "Bed", daysAgo: 0)
        await runScan()
        try history("DROP TABLE history_visits")
        await runScan()
        guard case .failed = scan.state else { return XCTFail("\(scan.state)") }
        XCTAssertEqual(feeds.suggestedFeeds.count, 1)
        XCTAssertEqual(feeds.readPages(now: now).count, 1)
    }

    // MARK: - Profiles

    func testAScanJoinsTheVisitsOfTheProfilesAndMarksWhatEachOneRead() async throws {
        try history(Self.historySchema, in: Self.workHistory)
        try visit("https://rivers.example/bed", "Bed", daysAgo: 1)
        try visit("https://rivers.example/bed", "Bed", daysAgo: 0, in: Self.workHistory)
        try visit("https://rivers.example/walking", "Walking", daysAgo: 2, in: Self.workHistory)

        await runScan()

        XCTAssertEqual(scan.state, .idle)
        XCTAssertEqual(feeds.suggestions.map(\.visits), [3])
        XCTAssertEqual(state("https://rivers.example/bed"), .read)
        XCTAssertEqual(state("https://rivers.example/walking"), .read)
        XCTAssertEqual(feeds.readPages(now: now).map(\.url), ["rivers.example/bed", "rivers.example/walking"])
        XCTAssertEqual(feeds.readPages(now: now).first?.readAt, now)
    }

    func testABlockedProfileDoesNotStopTheScanOrAskForAccess() async throws {
        try history(Self.historySchema, in: Self.workHistory)
        try visit("https://rivers.example/bed", "Bed", daysAgo: 0, in: Self.workHistory)
        try block(Self.mainHistory)

        await runScan()

        XCTAssertEqual(scan.state, .idle)
        XCTAssertFalse(scan.needsAccess)
        XCTAssertEqual(feeds.readPages(now: now).count, 1)
    }

    func testABrokenProfileDoesNotStopTheScan() async throws {
        try history(Self.historySchema, in: Self.workHistory)
        try history("DROP TABLE history_visits", in: Self.workHistory)
        try visit("https://rivers.example/bed", "Bed", daysAgo: 0)

        await runScan()

        XCTAssertEqual(scan.state, .idle)
        XCTAssertEqual(feeds.readPages(now: now).count, 1)
    }

    func testAScanFailsAndRemovesNothingWhenEachProfileIsBrokenOrBlocked() async throws {
        try history(Self.historySchema, in: Self.workHistory)
        try visit("https://rivers.example/bed", "Bed", daysAgo: 0)
        await runScan()

        try history("DROP TABLE history_visits")
        try history("DROP TABLE history_visits", in: Self.workHistory)
        await runScan()
        guard case .failed(let reason) = scan.state else { return XCTFail("\(scan.state)") }
        XCTAssertTrue(reason.hasPrefix("Cannot read History.db"), reason)
        XCTAssertFalse(scan.needsAccess)

        try block(Self.mainHistory)
        try block(Self.workHistory)
        await runScan()
        XCTAssertEqual(scan.state, .failed("Piper needs Full Disk Access to read Safari. Open Settings > Feeds."))
        XCTAssertTrue(scan.needsAccess)
        XCTAssertEqual(feeds.suggestedFeeds.count, 1)
        XCTAssertEqual(feeds.readPages(now: now).count, 1)
    }

    // MARK: - Recently Read

    func testANoAccessNoticeOffersPrivacySettings() async throws {
        try block(Self.mainHistory)
        await runScan()
        let notice = RecentNotice(scan: scan, feeds: feeds)
        XCTAssertEqual(notice.title, "Piper cannot read Safari history")
        XCTAssertEqual(notice.detail, "Safari needs Full Disk Access. The history stays on this Mac.")
        XCTAssertEqual(notice.action, .privacySettings)
        XCTAssertEqual(RecentNotice.summary(scan: scan, feeds: feeds), notice.title)
    }

    func testAnUnsupportedBrowserIsNamed() async throws {
        scan = SiteScan(feeds: feeds, preferences: preferences, session: SiteStub.session(), library: library,
                        defaultBrowser: { DefaultBrowser(name: "Ardia", isSupported: false) })
        await runScan()
        let notice = RecentNotice(scan: scan, feeds: feeds)
        XCTAssertEqual(notice.title, "Piper cannot read Ardia history")
        XCTAssertEqual(notice.detail, "Ardia is your default browser. Piper does not support its history.")
    }

    func testTheNoticeSaysThatHistoryIsOffOrThatAScanRuns() async throws {
        let running = scan.scan(now: now)
        XCTAssertEqual(RecentNotice(scan: scan, feeds: feeds).title, "Reading your history")
        await running?.value
        scan.usesHistory = false
        XCTAssertEqual(RecentNotice(scan: scan, feeds: feeds).title, "Browser history is off")
        XCTAssertEqual(RecentNotice(scan: scan, feeds: feeds).action, .useHistory)
    }

    func testAnEmptyLogCountsTheCheckedSites() async throws {
        await runScan()
        XCTAssertEqual(RecentNotice(scan: scan, feeds: feeds).title, "Nothing read this week")
        XCTAssertEqual(RecentNotice.summary(scan: scan, feeds: feeds), "Last 7 days · Safari")

        try visit("https://one.example/a", "A", daysAgo: 0)
        try visit("https://two.example/a", "A", daysAgo: 0)
        await runScan()
        let notice = RecentNotice(scan: scan, feeds: feeds)
        XCTAssertEqual(notice.title, "No sites with a feed this week")
        XCTAssertEqual(notice.detail, "Piper checked 2 sites from the last 7 days. None of them offers a feed.")
        XCTAssertEqual(notice.action, .addFeed)
    }

    // MARK: - Helpers

    private func runScan(after seconds: TimeInterval = 0) async {
        await scan.scan(now: now.addingTimeInterval(seconds))?.value
    }

    private func subscribeToBirds() {
        let articles = ["swifts", "gulls"].map { name in
            Article(id: name, feedID: Self.birds, url: "https://birds.example/\(name)", title: name, summary: "",
                    published: now, arrived: now)
        }
        feeds.restore(FeedSnapshot(feed: Feed(id: Self.birds, title: "City Birds", home: "https://birds.example",
                                              nextFetch: .distantFuture), articles: articles))
    }

    private func article(_ url: String) -> Article? {
        (feeds.feeds + feeds.suggestedFeeds).flatMap { feeds.articles(.feed($0.id)) }.first { $0.url == url }
    }

    private func state(_ url: String) -> ArticleState? { article(url)?.state }

    private func visit(_ url: String, _ title: String?, daysAgo: Double, in file: String = mainHistory) throws {
        let time = now.timeIntervalSince1970 - daysAgo * Self.day - 978_307_200
        try history("""
        INSERT OR IGNORE INTO history_items (url) VALUES ('\(url)');
        INSERT INTO history_visits SELECT id, \(title.map { "'\($0)'" } ?? "NULL"), \(time) FROM history_items WHERE url = '\(url)';
        """, in: file)
    }

    private func block(_ file: String) throws {
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: library.appendingPathComponent(file).path)
    }

    private func history(_ sql: String, in file: String = mainHistory) throws {
        let url = library.appendingPathComponent(file)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        var handle: OpaquePointer?
        defer { sqlite3_close(handle) }
        XCTAssertEqual(sqlite3_open(url.path, &handle), SQLITE_OK)
        XCTAssertEqual(sqlite3_exec(handle, sql, nil, nil, nil), SQLITE_OK, String(cString: sqlite3_errmsg(handle)))
    }

    private static func page(feeds: [String]) -> String {
        let links = feeds.map { "<link rel=\"alternate\" type=\"application/rss+xml\" title=\"Feed\" href=\"https://rivers.example\($0)\">" }
        return "<html><head>\(links.joined())</head><body><p>Home</p></body></html>"
    }

    private static func rss(_ title: String, posts: [String]) -> String {
        let items = posts.map { "<item><title>Post</title><link>\($0)</link><guid>\($0)</guid></item>" }
        return "<?xml version=\"1.0\"?><rss version=\"2.0\"><channel><title>\(title)</title><link>https://rivers.example</link>\(items.joined())</channel></rss>"
    }
}
