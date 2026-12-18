import Agents
import Feeds
import Notes
import PiperDatabase
import XCTest
@testable import Piper

@MainActor
final class DatabaseSourceTests: XCTestCase {

    private var root: URL!
    private var database: PiperDatabase!
    private var notes: NotesStore!
    private var feeds: FeedStore!
    private var runner: SessionRunner!
    private var source: DatabaseSource!
    private let fixedNow = Date(timeIntervalSince1970: 1_760_000_000)

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("piper-db-source-tests-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        database = try PiperDatabase(url: root.appendingPathComponent("piper.sqlite"))

        try database.saveFeed(Feed(id: "https://on.example/feed", title: "Alpha Feed", nextFetch: .distantFuture, mode: .on).record)
        try database.saveFeed(Feed(id: "https://off.example/feed", title: "Beta Muted", nextFetch: .distantFuture, mode: .off).record)

        let recent = fixedNow.addingTimeInterval(-3600)
        let old = fixedNow.addingTimeInterval(-10 * 86_400)
        try database.insertOrUpdateArticles([
            Article(id: "a-recent", feedID: "https://on.example/feed", url: "https://on.example/1",
                    title: "Recent Post", summary: "", published: recent, arrived: recent, state: .unread).record,
            Article(id: "a-old", feedID: "https://on.example/feed", url: "https://on.example/2",
                    title: "Old Post", summary: "", published: old, arrived: old, state: .unread).record,
            Article(id: "a-fav", feedID: "https://on.example/feed", url: "https://on.example/3",
                    title: "Favorite Post", summary: "", published: recent, arrived: recent, state: .fav).record,
            Article(id: "a-off", feedID: "https://off.example/feed", url: "https://off.example/1",
                    title: "Muted Post", summary: "", published: recent, arrived: recent, state: .unread).record
        ], initialState: .unread, dateArrived: recent)
        try database.setStatus(.fav, for: "a-fav")

        notes = NotesStore(database: database)
        feeds = FeedStore(database: database) { _ in }
        runner = SessionRunner(storage: nil)
        source = DatabaseSource(notes: notes, feeds: feeds, sessions: runner) { [fixedNow] in fixedNow }
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: root)
    }

    func testTodayReturnsOnlyRecentUnreadAndOpenPapers() throws {
        let rootNote = try notes.add(body: "Root note", folder: "Notes", now: fixedNow)
        _ = try notes.add(body: "Nested note", folder: "Notes/Projects", now: fixedNow)
        let saved = try notes.saveLink(url: try XCTUnwrap(URL(string: "https://example.com/saved")),
                                       title: "Saved Link", now: fixedNow).note

        let children = source.children(of: .today)
        XCTAssertTrue(source.supportsCapture(in: .today))
        XCTAssertTrue(children.filter { $0.section == "Notes" }.isEmpty)
        XCTAssertFalse(children.contains { $0.id == .note(rootNote.id) || $0.id == .note(saved.id) })
        let unreadIDs = Set(children.filter { $0.section == "Unread" }.map(\.id))
        XCTAssertEqual(unreadIDs, [.article("a-recent")])
        XCTAssertFalse(unreadIDs.contains(.article("a-old")))
        XCTAssertFalse(unreadIDs.contains(.article("a-off")))
    }

    func testNotesAndSubfoldersDeriveFromFolderPrefixes() throws {
        let top = try notes.add(body: "Top note", folder: "Notes", now: fixedNow)
        let deep = try notes.add(body: "Project note", folder: "Notes/Projects/Alpha", now: fixedNow)
        try source.registerNoteFolder("Notes/Empty")

        let rootChildren = source.children(of: .notes)
        XCTAssertEqual(rootChildren.filter(\.isFolder).map(\.title), ["Empty", "Projects"])
        XCTAssertEqual(rootChildren.first { $0.title == "Projects" }?.badgeCount, 1)
        XCTAssertEqual(rootChildren.filter { !$0.isFolder }.map(\.id), [.note(top.id)])

        let projectsChildren = source.children(of: .noteFolder("Notes/Projects"))
        XCTAssertEqual(projectsChildren.map(\.title), ["Alpha"])
        XCTAssertEqual(source.children(of: .noteFolder("Notes/Projects/Alpha")).map(\.id), [.note(deep.id)])
        XCTAssertTrue(source.supportsCapture(in: .noteFolder("Notes/Projects")))
        XCTAssertEqual(source.breadcrumbs(of: .noteFolder("Notes/Projects/Alpha")).map(\.title), ["Notes", "Projects", "Alpha"])
    }

    func testFavoritesReturnMatchingArticles() throws {
        let saved = try notes.saveLink(url: try XCTUnwrap(URL(string: "https://example.com/s")),
                                       title: "Saved Page", now: fixedNow).note
        XCTAssertEqual(source.children(of: .notes).map(\.id), [.note(saved.id)])
        XCTAssertEqual(source.children(of: .favorites).map(\.id), [.article("a-fav")])
        XCTAssertEqual(source.children(of: .feedsFavorites).map(\.id), [.article("a-fav")])
        XCTAssertEqual(source.children(of: .favorites).first?.state, .fav)
    }

    func testFeedsRootUnreadAndPerFeedFolders() {
        let rootChildren = source.children(of: .feeds)
        XCTAssertEqual(rootChildren.prefix(2).map(\.id), [.feedsUnread, .feedsFavorites])
        XCTAssertEqual(rootChildren.first { $0.id == .feedsUnread }?.badgeCount, 2)
        XCTAssertEqual(rootChildren.first { $0.id == .feedsFavorites }?.badgeCount, 1)
        let subscriptionRows = rootChildren.filter { $0.section == "Subscriptions" }
        XCTAssertEqual(subscriptionRows.map(\.title), ["Alpha Feed", "Beta Muted"])
        XCTAssertEqual(subscriptionRows.first { $0.title == "Beta Muted" }?.subtitle, "off.example · Hidden in Today")
        XCTAssertEqual(NodeID.feed("https://on.example/feed").feedID, "https://on.example/feed")
        XCTAssertNil(NodeID.feedsUnread.feedID)
        XCTAssertNil(NodeID.feedsFavorites.feedID)

        let unread = source.children(of: .feedsUnread)
        XCTAssertEqual(Set(unread.map(\.id)), [.article("a-recent"), .article("a-old")])

        let feedArticles = source.children(of: .feed("https://on.example/feed"))
        XCTAssertEqual(Set(feedArticles.map(\.id)), [.article("a-recent"), .article("a-old"), .article("a-fav")])
        XCTAssertFalse(source.supportsCapture(in: .feeds))
    }

    func testAgentsReturnsSessionsFromRunner() {
        let session = AgentSession(folder: root.path, agentID: runner.agents[0].id)
        let snapshot = session.snapshot
        let encoded = try? JSONEncoder().encode(snapshot)
        let loadedRunner = SessionRunner(storage: MemorySessionStorage(data: encoded.map { [$0] } ?? []))
        let agentsSource = DatabaseSource(notes: notes, feeds: feeds, sessions: loadedRunner) { [fixedNow] in fixedNow }

        let children = agentsSource.children(of: .agents)
        XCTAssertEqual(children.count, 1)
        XCTAssertEqual(children.first?.title, session.title)
        XCTAssertEqual(children.first?.fileKind, .session(id: session.id.uuidString))
    }

    func testKeptUnreadStaysInTodayAndUnreadUntilClosed() throws {
        var kept: Set<String> = ["a-recent", "a-old"]
        let tracked = DatabaseSource(notes: notes, feeds: feeds, sessions: runner,
                                     now: { [fixedNow] in fixedNow },
                                     keptUnread: { kept })
        feeds.setArticleState(.read, ids: ["a-recent", "a-old"])

        let todayIDs = Set(tracked.children(of: .today).map(\.id))
        XCTAssertTrue(todayIDs.contains(.article("a-recent")))
        XCTAssertFalse(todayIDs.contains(.article("a-old")))

        let unreadIDs = Set(tracked.children(of: .feedsUnread).map(\.id))
        XCTAssertTrue(unreadIDs.contains(.article("a-recent")))
        XCTAssertTrue(unreadIDs.contains(.article("a-old")))

        kept.removeAll()
        XCTAssertFalse(tracked.children(of: .today).contains { $0.id == .article("a-recent") })
        XCTAssertFalse(tracked.children(of: .feedsUnread).contains { $0.id == .article("a-recent") || $0.id == .article("a-old") })
    }

    func testTodayCountMatchesTheRowsOfToday() throws {
        XCTAssertEqual(source.todayCount(), 1)
        XCTAssertEqual(source.todayCount(), source.children(of: .today).count)

        let link = try notes.saveLink(url: XCTUnwrap(URL(string: "https://example.com/count")), title: "Count").note
        let draft = try notes.add(title: "Draft", body: "Text", folder: "Notes")
        feeds.setArticleState(.read, ids: ["a-recent"])
        let open: Set<PaperItem> = [.article("a-recent"), .note(link.id), .note(draft.id)]
        let tracked = DatabaseSource(notes: notes, feeds: feeds, sessions: runner,
                                     now: { [fixedNow] in fixedNow },
                                     keptUnread: { ["a-recent"] },
                                     openPapers: { open })
        XCTAssertEqual(tracked.todayCount(), 3)
        XCTAssertEqual(tracked.todayCount(), tracked.children(of: .today).count)
    }

    func testNoteLookupFollowsEachChange() throws {
        let note = try notes.add(title: "Lookup", body: "First", folder: "Notes")
        XCTAssertEqual(notes.note(id: note.id)?.body, "First")
        try notes.update(id: note.id, body: "Second")
        XCTAssertEqual(notes.note(id: note.id)?.body, "Second")
        try notes.delete(id: note.id)
        XCTAssertNil(notes.note(id: note.id))
    }

    func testTodayGroupsCurrentReadingAndIncompleteWithoutDuplicates() throws {
        let plain = try notes.add(title: "Draft", body: "Text", folder: "Notes")
        let closed = try notes.add(title: "Closed", body: "Hidden", folder: "Notes")
        let link = try notes.saveLink(url: XCTUnwrap(URL(string: "https://example.com/post")), title: "Saved Post").note
        let open: Set<PaperItem> = [.article("a-recent"), .note(link.id), .note(plain.id)]
        let tracked = DatabaseSource(notes: notes, feeds: feeds, sessions: runner,
                                     now: { [fixedNow] in fixedNow },
                                     openPapers: { open })

        let today = tracked.children(of: .today)
        let reading = Set(today.filter { $0.section == "Current Reading" }.map(\.id))
        let incomplete = Set(today.filter { $0.section == "Incomplete" }.map(\.id))
        let rest = Set(today.filter { $0.section == "Notes" || $0.section == "Unread" }.map(\.id))

        XCTAssertEqual(reading, [.article("a-recent"), .note(link.id)])
        XCTAssertEqual(incomplete, [.note(plain.id)])
        XCTAssertFalse(today.contains { $0.id == .note(closed.id) })
        XCTAssertTrue(rest.isDisjoint(with: reading))
        XCTAssertTrue(rest.isDisjoint(with: incomplete))
    }
}

private final class MemorySessionStorage: SessionStorage {
    private let data: [Data]
    init(data: [Data]) { self.data = data }
    func loadSessions() throws -> [Data] { data }
    func saveSession(id: UUID, folder: String, updatedAt: Date, data: Data) throws {}
    func deleteSession(id: UUID) throws {}
    func keepNewestSessions(_ count: Int) throws {}
}
