import Feeds
import History
import Notes
import PiperDatabase
import XCTest
@testable import Piper

@MainActor
final class SourcesTests: XCTestCase {

    private var root: URL!

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("piper-feed-mgmt-tests-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: root)
    }

    func testTheRateSaysPostsAWeekOrAMonth() {
        XCTAssertEqual(FeedStats.rate(FeedStats(postsPerWeek: 2)), "2 posts a week")
        XCTAssertEqual(FeedStats.rate(FeedStats(postsPerWeek: 1)), "1 post a week")
        XCTAssertEqual(FeedStats.rate(FeedStats(postsPerWeek: 0.5)), "2 posts a month")
        XCTAssertEqual(FeedStats.rate(FeedStats(postsPerWeek: 0)), "No posts in 4 weeks")
        XCTAssertEqual(FeedStats.rate(nil), "No posts in 4 weeks")
    }

    func testOPMLExportAndImportRoundTripsFeedsAndFolders() throws {
        let original = [
            Feed(id: "https://alpha.example/feed.xml", folder: "Tech & Code", title: "Alpha & Beta", home: "https://alpha.example"),
            Feed(id: "https://plain.example/rss", folder: nil, title: "Plain Journal", home: nil)
        ]
        let xml = OPMLImport.export(original, title: "My Feeds")
        XCTAssertTrue(xml.contains("Alpha &amp; Beta"))
        XCTAssertTrue(xml.contains("Tech &amp; Code"))

        let opmlURL = root.appendingPathComponent("Exported.opml")
        try xml.write(to: opmlURL, atomically: true, encoding: .utf8)

        let entries = try OPMLImport.entries(in: opmlURL)
        XCTAssertEqual(entries.count, 2)
        let alpha = try XCTUnwrap(entries.first { $0.feedURL == "https://alpha.example/feed.xml" })
        XCTAssertEqual(alpha.title, "Alpha & Beta")
        XCTAssertEqual(alpha.homePageURL, "https://alpha.example")
        XCTAssertEqual(alpha.folder, "Tech & Code")

        let plain = try XCTUnwrap(entries.first { $0.feedURL == "https://plain.example/rss" })
        XCTAssertEqual(plain.title, "Plain Journal")
        XCTAssertNil(plain.folder)
    }

    func testUnsubscribeCopiesFavoritesToNotesAndUndoRestoresEverything() throws {
        let dbURL = root.appendingPathComponent("piper.sqlite")
        let database = try PiperDatabase(url: dbURL)
        let feedURL = "https://fieldnotes.example/feed.xml"
        try database.saveFeed(Feed(id: feedURL, title: "Field Notes", home: "https://fieldnotes.example", nextFetch: .distantFuture).record)
        let now = Date(timeIntervalSince1970: 1_760_000_000)
        try database.insertOrUpdateArticles([
            Article(id: "a-unread", feedID: feedURL, url: "https://fieldnotes.example/unread",
                    title: "Unread Essay", summary: "Summary", published: now, arrived: now, state: .unread).record,
            Article(id: "a-fav", feedID: feedURL, url: "https://fieldnotes.example/fav",
                    title: "Starred Essay", summary: "Keep", contentText: "Cached body",
                    published: now, arrived: now, state: .fav).record
        ], initialState: .unread, dateArrived: now)
        try database.setStatus(.fav, for: "a-fav")

        let model = AppModel(database: database, wikiPath: root.path, preferences: temporaryDefaults())
        let today = TodayModel(model: model)

        today.unsubscribe(feed: feedURL, now: now)
        XCTAssertNil(model.feeds.feed(feedURL))
        XCTAssertTrue(model.feeds.allArticles(ofFeed: feedURL).isEmpty)
        XCTAssertEqual(today.undo?.message, "Unsubscribed from Field Notes (1 favorite kept in Notes)")

        // Favorited article was copied into Notes as a saved link with cached page text.
        XCTAssertEqual(model.notes.all().count, 1)
        let savedNote = try XCTUnwrap(model.notes.all().first)
        XCTAssertEqual(savedNote.title, "Starred Essay")
        XCTAssertEqual(savedNote.source, "Field Notes")
        XCTAssertEqual(try model.notes.pageText(for: XCTUnwrap(URL(string: "https://fieldnotes.example/fav"))), "Cached body")

        // Undo restores the feed, both articles with their states, and removes the temporary link note.
        today.runUndo()
        XCTAssertEqual(model.feeds.feed(feedURL)?.title, "Field Notes")
        XCTAssertEqual(model.feeds.article("a-unread")?.state, .unread)
        XCTAssertEqual(model.feeds.article("a-fav")?.state, .fav)
        XCTAssertTrue(model.notes.all().isEmpty)
    }

    func testRenameFeedAndToggleTodaySupportUndo() throws {
        let dbURL = root.appendingPathComponent("piper.sqlite")
        let database = try PiperDatabase(url: dbURL)
        let feedURL = "https://df.example/feed"
        try database.saveFeed(Feed(id: feedURL, title: "DF", nextFetch: .distantFuture, mode: .on).record)

        let model = AppModel(database: database, wikiPath: root.path, preferences: temporaryDefaults())
        let today = TodayModel(model: model)

        today.renameFeed("Daring Fireball", feed: feedURL)
        XCTAssertEqual(model.feeds.feed(feedURL)?.title, "Daring Fireball")
        XCTAssertEqual(today.undo?.message, "Renamed to Daring Fireball")

        today.runUndo()
        XCTAssertEqual(model.feeds.feed(feedURL)?.title, "DF")

        today.setFeedInToday(false, feed: feedURL)
        XCTAssertEqual(model.feeds.feed(feedURL)?.mode, .off)
        today.setFeedInToday(true, feed: feedURL)
        XCTAssertEqual(model.feeds.feed(feedURL)?.mode, .on)
        XCTAssertEqual(today.undo?.message, "Showing DF in Today")
    }

    func testASuggestedFeedIsInNoListCountOrExport() throws {
        let database = try PiperDatabase(url: root.appendingPathComponent("piper.sqlite"))
        let model = AppModel(database: database, wikiPath: root.path, preferences: temporaryDefaults())
        let today = TodayModel(model: model)
        let article = Article(id: "a", feedID: "s", url: "https://s.example/a", title: "A", summary: "",
                              published: Date(), arrived: Date())
        model.feeds.restore(FeedSnapshot(feed: Feed(id: "s", title: "Suggested", nextFetch: .distantFuture, mode: .suggested), articles: [article]))
        let source = DatabaseSource(notes: model.notes, feeds: model.feeds, sessions: model.agents.runner, keptUnread: { ["a"] })

        XCTAssertTrue(source.children(of: .today).isEmpty)
        XCTAssertEqual(source.todayCount(), 0)
        XCTAssertTrue(source.children(of: .feedsUnread).isEmpty)
        XCTAssertFalse(source.children(of: .feeds).contains { $0.id == .feed("s") })
        XCTAssertEqual(model.articleActions.markAllUnreadRead(), 0)

        let file = root.appendingPathComponent("export.opml")
        try model.exportOPML(to: file)
        XCTAssertFalse(try String(contentsOf: file, encoding: .utf8).contains("Suggested"))

        // The actions of a subscription do not change a suggestion.
        today.unsubscribe(feed: "s")
        today.setFeedInToday(true, feed: "s")
        XCTAssertEqual(model.feeds.feed("s")?.mode, .suggested)
    }

    func testSubscribeToASuggestionAndIgnoreHaveUndo() throws {
        let model = try modelWithSuggestion(feedCount: 1)
        let paper = FeedPaperModel(model: model, defaults: temporaryDefaults())
        let page = ReadPage(url: "s.example/a", feedID: "https://s.example/feed", articleID: "a", title: "A", readAt: Date())
        model.feeds.replaceReadPages([page], readArticleIDs: ["a"])
        let pages = model.feeds.readPages()

        paper.subscribe(toSuggested: page.feedID)
        XCTAssertEqual(model.feeds.feed(page.feedID)?.mode, .on)
        XCTAssertEqual(paper.today.undo?.message, "Subscribed to Slow Rivers")
        paper.today.runUndo()
        XCTAssertEqual(model.feeds.feed(page.feedID)?.mode, .suggested)
        XCTAssertNotNil(model.feeds.activeSuggestions[page.feedID])

        paper.today.ignore(suggested: page.feedID)
        XCTAssertNil(model.feeds.feed(page.feedID))
        XCTAssertTrue(model.feeds.readPages().isEmpty)
        XCTAssertEqual(paper.today.undo?.message, "Slow Rivers is ignored")
        paper.today.runUndo()
        XCTAssertNotNil(model.feeds.activeSuggestions[page.feedID])
        XCTAssertEqual(model.feeds.readPages(), pages)
        XCTAssertEqual(model.feeds.article("a")?.state, .read)
    }

    func testASiteWithSeveralFeedsOpensAddFeed() throws {
        let model = try modelWithSuggestion(feedCount: 3)
        let paper = FeedPaperModel(model: model, defaults: temporaryDefaults())
        var address: String?
        paper.promptAddFeed = { address = $0 }

        paper.subscribe(toSuggested: "https://s.example/feed")
        XCTAssertEqual(address, "s.example")
        XCTAssertEqual(model.feeds.feed("https://s.example/feed")?.mode, .suggested)
        XCTAssertNil(paper.today.undo)
    }

    func testMarkAllAsReadLeavesSuggestedPostsAndGoToFileListsRecentlyRead() throws {
        let model = try modelWithSuggestion(feedCount: 1)
        let paper = FeedPaperModel(model: model, defaults: temporaryDefaults())
        XCTAssertEqual(paper.router.children(of: .today).map(\.id), [.article("a")])
        XCTAssertEqual(paper.count(of: .today), 0)
        XCTAssertEqual(paper.count(of: .feeds), 0)

        for folder in [NodeID.today, .feeds, .feedsUnread] { paper.markAllRead(in: folder) }
        XCTAssertEqual(model.feeds.article("a")?.state, .unread)

        XCTAssertTrue(paper.allFolderNodes().contains { $0.id == .feedsRecent && $0.title == "Recently Read" })
        XCTAssertEqual(paper.router.tab(for: .feedsRecent), .feeds)
        XCTAssertEqual(paper.router.parent(of: .feedsRecent), .feeds)
        paper.openFolder(.feedsRecent)
        XCTAssertFalse(paper.showsFeedList)
    }

    func testAPageOpensOneBrowserPaper() throws {
        let model = try modelWithSuggestion(feedCount: 1)
        let paper = FeedPaperModel(model: model, defaults: temporaryDefaults())
        let url = try XCTUnwrap(URL(string: "https://s.example/old"))
        var opened: [PaperItem] = []
        model.papers.handler = { item in
            opened.append(item)
            paper.marks.open.insert(item)
        }

        paper.openFile(.page(url: url))
        paper.openFile(.page(url: url))
        XCTAssertEqual(opened.count, 2)
        XCTAssertEqual(Set(opened).count, 1)
        guard case .browser(_, url) = opened[0] else { return XCTFail("\(opened)") }
    }

    /// A model with one suggested site, which has one unread post.
    private func modelWithSuggestion(feedCount: Int) throws -> AppModel {
        let model = AppModel(database: try PiperDatabase(url: root.appendingPathComponent("piper.sqlite")),
                             wikiPath: root.path, preferences: temporaryDefaults())
        let id = "https://s.example/feed"
        let feed = Feed(id: id, title: "Slow Rivers", home: "https://s.example", nextFetch: .distantFuture, mode: .suggested)
        let article = Article(id: "a", feedID: id, url: "https://s.example/a", title: "A", summary: "", published: Date(), arrived: Date())
        let site = Suggestion(host: "s.example", feedURL: id, title: nil, visits: 2, score: 1, checkedAt: Date(), feedCount: feedCount)
        model.feeds.restore(FeedSnapshot(feed: feed, articles: [article], sites: [site]))
        return model
    }

    // MARK: - Browser history

    func testHistoryIsOnByDefault() {
        XCTAssertTrue(makeScan(temporaryDefaults(), browser: nil).usesHistory)
    }

    func testAStoredBrowserChoiceBecomesTheSwitch() {
        for (choice, expected) in [("none", false), ("auto", true), ("/Library/Safari/History.db", true)] {
            let preferences = temporaryDefaults()
            preferences.set(choice, forKey: AppDefaults.Key.historySource)

            XCTAssertEqual(makeScan(preferences, browser: nil).usesHistory, expected, choice)
            XCTAssertNil(preferences.object(forKey: AppDefaults.Key.historySource), choice)
            XCTAssertEqual(makeScan(preferences, browser: nil).usesHistory, expected, choice)
        }
    }

    func testTheSwitchStaysOffAndStopsTheScan() {
        let preferences = temporaryDefaults()
        let scan = makeScan(preferences, browser: nil)
        scan.usesHistory = false

        XCTAssertNil(scan.scan())
        XCTAssertEqual(scan.state, .idle)
        XCTAssertFalse(makeScan(preferences, browser: nil).usesHistory)
    }

    func testAStoredBlockListGetsTheAdultSitesOnce() {
        let preferences = temporaryDefaults()
        preferences.set(["mybank.example"], forKey: AppDefaults.Key.blockedSites)

        let scan = makeScan(preferences, browser: nil)
        XCTAssertEqual(scan.blockedSites, BlockedSites.addingAdultSites(to: ["mybank.example"]))

        scan.blockedSites = ["mybank.example"]
        XCTAssertEqual(makeScan(preferences, browser: nil).blockedSites, ["mybank.example"])
    }

    func testADefaultBlockListThatTheUserCutStaysCut() {
        let preferences = temporaryDefaults()
        let scan = makeScan(preferences, browser: nil)
        XCTAssertEqual(scan.blockedSites, BlockedSites.defaults)

        scan.blockedSites = ["chase.com"]
        XCTAssertEqual(makeScan(preferences, browser: nil).blockedSites, ["chase.com"])
    }

    func testAScanNamesAnUnsupportedDefaultBrowserAndReadsNoOther() async throws {
        try makeSafariHistory()
        let scan = makeScan(temporaryDefaults(), browser: DefaultBrowser(name: "Ardia", isSupported: false))

        await scan.scan()?.value

        XCTAssertEqual(scan.state, .failed("Piper cannot read the history of Ardia, your default browser."))
        XCTAssertNil(scan.source)
    }

    func testAScanAsksForAccessToABlockedDefaultBrowser() async throws {
        let history = try makeSafariHistory()
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: history.path)
        let scan = makeScan(temporaryDefaults(), browser: DefaultBrowser(name: "Safari", isSupported: true))

        await scan.scan()?.value

        XCTAssertEqual(scan.state, .failed("Piper needs Full Disk Access to read Safari. Open Settings > Feeds."))
        XCTAssertEqual(scan.source?.needsAccess, true)
    }

    func testAScanOfADefaultBrowserWithNoHistoryReadsNoOther() async throws {
        try makeSafariHistory()
        let scan = makeScan(temporaryDefaults(), browser: DefaultBrowser(name: "Firefox", isSupported: true))

        await scan.scan()?.value

        XCTAssertEqual(scan.state, .failed("Piper found no history of Firefox, your default browser."))
    }

    /// A scan of the Library folder of the test, never of the browsers of the user.
    private func makeScan(_ preferences: UserDefaults, browser: DefaultBrowser?) -> SiteScan {
        SiteScan(feeds: FeedStore(database: nil) { _ in }, preferences: preferences,
                 library: root, defaultBrowser: { browser })
    }

    @discardableResult
    private func makeSafariHistory() throws -> URL {
        let file = root.appendingPathComponent("Safari/History.db")
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data().write(to: file)
        return file
    }
}
