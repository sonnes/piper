@testable import Feeds
import PiperDatabase
import XCTest
@testable import Piper

/// The read marks of feed articles: a mark that the reader chose can be
/// undone, and the mark of an opened article cannot.
@MainActor
final class ArticleActionsTests: XCTestCase {

    private var root: URL!
    private var model: AppModel!
    private let feed = "https://f.example/feed"

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("piper-article-actions-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let dbURL = root.appendingPathComponent("piper.sqlite")
        let database = try PiperDatabase(url: dbURL)
        try database.saveFeed(Feed(id: feed, title: "Fieldstone Weekly", nextFetch: .distantFuture).record)
        try database.insertOrUpdateArticles(["one", "two", "three"].map {
            Article(id: $0, feedID: feed, url: "https://f.example/\($0)", title: "Post \($0)", summary: "",
                    published: Date(), arrived: Date()).record
        })
        try database.saveFeed(Feed(id: "https://o.example/feed", title: "Other", nextFetch: .distantFuture).record)
        try database.saveFeed(Feed(id: "https://off.example/feed", title: "Hidden", nextFetch: .distantFuture, mode: .off).record)
        try database.insertOrUpdateArticles([("o1", "https://o.example/feed"), ("x1", "https://off.example/feed")].map {
            Article(id: $0.0, feedID: $0.1, url: "https://example.com/\($0.0)", title: $0.0, summary: "",
                    published: Date(), arrived: Date()).record
        })
        model = AppModel(database: database, wikiPath: root.path, preferences: temporaryDefaults())
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: root)
    }

    private var unread: Set<String> {
        Set(model.feeds.articles(.feed(feed)).filter { !$0.read }.map(\.id))
    }

    func testMarkAllAsReadThenUndoRestoresTheUnreadArticles() {
        model.articleActions.setRead(true, ids: ["one"], undoable: false)
        model.articleActions.markAllRead(feed: feed)
        XCTAssertTrue(unread.isEmpty)
        model.undoManager.undo()
        XCTAssertEqual(unread, ["two", "three"])
        model.undoManager.redo()
        XCTAssertTrue(unread.isEmpty)
    }

    /// Mark All as Read in All Unread marks the unread articles of each feed
    /// that is not Off, with one undo step.
    func testMarkAllUnreadAsReadSkipsAnOffFeedAndUndoesInOneStep() {
        model.articleActions.markAllUnreadRead()
        let unreadIDs = Set(model.feeds.articles(.allUnread).map(\.id))
        XCTAssertEqual(unreadIDs, ["x1"])
        model.undoManager.undo()
        XCTAssertEqual(Set(model.feeds.articles(.allUnread).map(\.id)), ["one", "two", "three", "o1", "x1"])
        XCTAssertFalse(model.undoManager.canUndo)
    }

    /// The Feeds tab, the All Unread row of the index, and the All Unread
    /// entry of the scope menu give the same count. An Off feed counts in none.
    func testTheFeedsCountsSkipAnOffFeed() throws {
        let paper = FeedPaperModel(model: model, defaults: temporaryDefaults())
        paper.choose(.feeds)
        let menu = try XCTUnwrap(paper.menuItems.first { $0.entry == .scope(.allUnread) })
        XCTAssertEqual(paper.allUnreadCount, 4, "one, two, three, and o1. The Off feed has x1.")
        XCTAssertEqual(paper.count(of: .feeds), paper.allUnreadCount)
        XCTAssertEqual(menu.count, paper.allUnreadCount)
    }

    /// A pick of another view clears the selection of Today.
    func testAPickOfAnotherViewClearsTheSelection() {
        let paper = FeedPaperModel(model: model, defaults: temporaryDefaults())
        paper.today.select(.article("one"))
        paper.pickLens(.all)
        XCTAssertEqual(paper.today.selection, [.article("one")], "The same view keeps the selection.")
        paper.pickLens(.favorites)
        XCTAssertTrue(paper.today.selection.isEmpty)
    }

    func testMarkAsUnreadCanBeUndone() {
        model.articleActions.setRead(true, ids: ["one"], undoable: false)
        model.articleActions.setRead(false, ids: ["one"], undoable: true)
        XCTAssertTrue(unread.contains("one"))
        model.undoManager.undo()
        XCTAssertFalse(unread.contains("one"))
    }

    func testOpeningAnArticleMarksItReadWithNoUndoStep() throws {
        model.articleActions.openURL = { _ in }
        model.articleActions.openInBrowser(try XCTUnwrap(model.feeds.article("one")))
        XCTAssertFalse(unread.contains("one"))
        XCTAssertFalse(model.undoManager.canUndo)
    }

    func testToggleFavoriteSwitchesBetweenFavAndReadWithUndo() throws {
        let article = try XCTUnwrap(model.feeds.article("one"))
        model.articleActions.toggleFavorite(article)
        XCTAssertEqual(model.feeds.article("one")?.state, .fav)
        model.articleActions.toggleFavorite(try XCTUnwrap(model.feeds.article("one")))
        XCTAssertEqual(model.feeds.article("one")?.state, .read)
        model.undoManager.undo()
        XCTAssertEqual(model.feeds.article("one")?.state, .fav)
    }
}
