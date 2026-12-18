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

    /// The Feeds tab and the Unread folder node give the same count. An Off feed counts in neither.
    func testTheFeedsCountsSkipAnOffFeed() throws {
        let paper = FeedPaperModel(model: model, defaults: temporaryDefaults())
        paper.choose(.feeds)
        let unreadRow = try XCTUnwrap(paper.router.children(of: .feeds).first { $0.id == .feedsUnread })
        XCTAssertEqual(paper.allUnreadCount, 4, "one, two, three, and o1. The Off feed has x1.")
        XCTAssertEqual(paper.count(of: .feeds), paper.allUnreadCount)
        XCTAssertEqual(unreadRow.badgeCount, paper.allUnreadCount)
    }

    /// Navigating to another folder starts with no selected node.
    func testNavigatingToAnotherFolderClearsSelection() {
        let paper = FeedPaperModel(model: model, defaults: temporaryDefaults())
        paper.selectedNode = .article("one")
        paper.choose(.today)
        XCTAssertEqual(paper.selectedNode, .article("one"), "Choosing the active root keeps the selection.")
        paper.choose(.feeds)
        XCTAssertNil(paper.selectedNode)
    }

    /// Mark All as Read offers Undo. With the feed paper behind, the Undo goes to the toast.
    func testMarkAllAsReadOffersUndoOnThePaperOrInTheToast() throws {
        let paper = FeedPaperModel(model: model, defaults: temporaryDefaults())
        paper.marks.feedFocused = true
        paper.openFolder(.feed(feed))
        paper.markAllRead()
        XCTAssertTrue(unread.isEmpty)
        XCTAssertEqual(paper.today.undo?.message, "Marked read · 3 items")
        XCTAssertNil(model.messages.last?.action, "The feed paper shows the Undo itself.")
        paper.today.runUndo()
        XCTAssertEqual(unread, ["one", "two", "three"])

        paper.marks.feedFocused = false
        paper.markAllRead(in: .feed(feed))
        XCTAssertTrue(unread.isEmpty)
        let toast = try XCTUnwrap(model.messages.last)
        XCTAssertEqual(toast.text, "Marked read · 3 items")
        let undo = try XCTUnwrap(toast.action)
        XCTAssertEqual(undo.title, "Undo")
        undo.perform()
        XCTAssertEqual(unread, ["one", "two", "three"])
    }

    /// Back, Forward, and Up return to the row that each folder had selected.
    func testFolderNavigationKeepsTheSelectedRowOfEachFolder() {
        let paper = FeedPaperModel(model: model, defaults: temporaryDefaults())
        paper.choose(.feeds)
        paper.selectedNode = .feedsUnread
        paper.openFolder(.feed(feed))
        XCTAssertNil(paper.selectedNode)
        paper.selectedNode = .article("two")

        paper.goBack()
        XCTAssertEqual(paper.selectedNode, .feedsUnread)
        paper.goForward()
        XCTAssertEqual(paper.selectedNode, .article("two"))
        paper.goUp()
        XCTAssertEqual(paper.currentFolder, .feeds)
        XCTAssertEqual(paper.selectedNode, .feed(feed), "Up selects the folder it left.")
    }

    /// An article takes K, E, and B on its row and on its paper. E marks it read or unread.
    func testTheArticleKeysFavoriteMarkReadAndOpen() throws {
        var toggled: [String] = []
        let keys = PaperKey.articleKeys(actions: model.articleActions, toggleRead: { toggled.append($0.id) }) {
            self.model.feeds.article("one")
        }
        XCTAssertEqual(keys.map(\.key), [CommandKey("k", []), CommandKey("e", []), CommandKey("b", [])])
        XCTAssertTrue(keys.allSatisfy { $0.isOn() })
        try XCTUnwrap(keys.first { $0.key == .toggleRead }).run()
        XCTAssertEqual(toggled, ["one"])

        let none = PaperKey.articleKeys(actions: model.articleActions, toggleRead: { _ in }) { nil }
        XCTAssertFalse(none.contains { $0.isOn() })
    }

    /// F opens Move To on a note, an article, or a file row, and Delete takes a file row to the Trash.
    func testMoveToAndDeleteKeysMatchTheirRows() {
        let note = Node(id: .note("n"), title: "n", kind: .file(.note(id: "n", hasURL: false)))
        let article = Node(id: .article("one"), title: "one", kind: .file(.article(id: "one")))
        let file = Node(id: .disk(root: root.path, relative: "a.md"), title: "a.md",
                        kind: .file(.disk(url: root.appendingPathComponent("a.md"))))
        let folder = Node(id: .feeds, title: "Feeds", kind: .folder)
        XCTAssertEqual([note, article, file, folder].map(FolderPaperView.canMove), [true, true, true, false])
        XCTAssertEqual([note, article, file, folder].map(FolderPaperView.isDiskFile), [false, false, true, false])
        XCTAssertEqual([note, article, file, folder].map(FolderPaperView.hasHoverActions), [true, true, true, false])

        var moved = false
        let key = PaperKey.moveTo(isOn: { true }) { moved = true }
        XCTAssertEqual(key.key, CommandKey("f", []))
        key.run()
        XCTAssertTrue(moved)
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
