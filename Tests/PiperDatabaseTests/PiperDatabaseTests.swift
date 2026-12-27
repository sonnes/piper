import CSQLite
import Foundation
import PiperDatabase
import XCTest

final class PiperDatabaseTests: XCTestCase {

    // MARK: - Properties

    private var directory: URL!
    private var dbURL: URL!
    private var db: PiperDatabase!

    // MARK: - Setup

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("piper-db-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        dbURL = directory.appendingPathComponent("piper.sqlite")
        db = try PiperDatabase(url: dbURL)
    }

    override func tearDownWithError() throws {
        db?.close()
        db = nil
        if let directory, FileManager.default.fileExists(atPath: directory.path) {
            try FileManager.default.removeItem(at: directory)
        }
    }

    // MARK: - Schema & Defaults

    func testSchemaCreationWALModeAndSeededDefaults() throws {
        XCTAssertEqual(try db.journalMode().lowercased(), "wal")
        XCTAssertEqual(try db.metaValue(for: "schema_version"), "3")

        XCTAssertNil(try db.feed(id: "saved"))

        let tables = try sqliteObjects(type: "table")
        for expected in ["feeds", "articles", "statuses", "suggestions", "read_pages", "notes", "pages", "sessions", "search", "meta"] {
            XCTAssertTrue(tables.contains(expected), "Missing table \(expected)")
        }

        let indexes = try sqliteObjects(type: "index")
        for expected in ["articles_feed_date", "articles_search_rowid", "statuses_state_arrived", "notes_folder", "notes_url", "sessions_folder"] {
            XCTAssertTrue(indexes.contains(expected), "Missing index \(expected)")
        }

        let triggers = try sqliteObjects(type: "trigger")
        for expected in ["articles_after_delete", "notes_after_delete"] {
            XCTAssertTrue(triggers.contains(expected), "Missing trigger \(expected)")
        }
    }

    func testSchemaV1MigratesSavedArticlesToNotesAndDropsSavedFeed() throws {
        let v1URL = directory.appendingPathComponent("v1.sqlite")
        var raw: OpaquePointer?
        XCTAssertEqual(sqlite3_open(v1URL.path, &raw), SQLITE_OK)
        let setupSQL = """
        PRAGMA foreign_keys = ON;
        CREATE TABLE feeds (
            id TEXT PRIMARY KEY, folder TEXT, title TEXT NOT NULL, home_url TEXT,
            mode TEXT NOT NULL DEFAULT 'on', etag TEXT, last_modified TEXT,
            failures INTEGER NOT NULL DEFAULT 0, next_fetch REAL NOT NULL DEFAULT 0, error TEXT
        );
        CREATE TABLE articles (
            article_id TEXT PRIMARY KEY, feed_id TEXT NOT NULL REFERENCES feeds(id) ON DELETE CASCADE,
            unique_id TEXT NOT NULL, title TEXT, summary TEXT, content_html TEXT, content_text TEXT,
            url TEXT, image_url TEXT, authors TEXT, attachments TEXT,
            date_published REAL, date_modified REAL, search_rowid INTEGER
        );
        CREATE TABLE statuses (
            article_id TEXT PRIMARY KEY, state TEXT NOT NULL DEFAULT 'unread', date_arrived REAL NOT NULL
        );
        CREATE TABLE notes (
            id TEXT PRIMARY KEY, folder TEXT NOT NULL DEFAULT 'Notes', title TEXT,
            body TEXT NOT NULL DEFAULT '', created_at REAL NOT NULL, modified_at REAL NOT NULL,
            search_rowid INTEGER
        );
        CREATE TABLE meta (key TEXT PRIMARY KEY, value TEXT NOT NULL);
        INSERT INTO meta VALUES ('schema_version', '1');
        INSERT INTO feeds (id, title, mode) VALUES ('saved', 'Saved', 'on');
        INSERT INTO feeds (id, title, mode) VALUES ('https://example.com/rss', 'Example', 'on');
        INSERT INTO articles (article_id, feed_id, unique_id, title, summary, content_html, content_text, url, date_published, date_modified)
            VALUES ('saved-1', 'saved', 'https://example.com/p1', 'Saved One', 'Sum', '<p>Hi</p>', 'Body text starlightv1', 'https://example.com/p1', 1700000000, 1700000500);
        INSERT INTO statuses (article_id, state, date_arrived) VALUES ('saved-1', 'fav', 1700000100);
        INSERT INTO articles (article_id, feed_id, unique_id, title, url, date_published)
            VALUES ('feed-1', 'https://example.com/rss', 'f1', 'Feed Post', 'https://example.com/f1', 1700000000);
        INSERT INTO statuses (article_id, state, date_arrived) VALUES ('feed-1', 'unread', 1700000000);
        """
        XCTAssertEqual(sqlite3_exec(raw, setupSQL, nil, nil, nil), SQLITE_OK)
        sqlite3_close(raw)

        let upgraded = try PiperDatabase(url: v1URL)
        defer { upgraded.close() }

        XCTAssertEqual(try upgraded.metaValue(for: "schema_version"), "3")
        XCTAssertNil(try upgraded.feed(id: "saved"))
        XCTAssertNil(try upgraded.article(id: "saved-1"))
        XCTAssertNil(try upgraded.status(articleID: "saved-1"))
        XCTAssertNotNil(try upgraded.article(id: "feed-1"))

        let migrated = try XCTUnwrap(try upgraded.note(id: "saved-1"))
        XCTAssertEqual(migrated.folder, "Notes")
        XCTAssertEqual(migrated.title, "Saved One")
        XCTAssertEqual(migrated.body, "Body text starlightv1")
        XCTAssertEqual(migrated.url, "https://example.com/p1")
        XCTAssertNil(migrated.source)
        XCTAssertEqual(migrated.contentHTML, "<p>Hi</p>")
        XCTAssertEqual(migrated.createdAt.timeIntervalSince1970, 1_700_000_100, accuracy: 0.001)
        XCTAssertEqual(migrated.modifiedAt.timeIntervalSince1970, 1_700_000_500, accuracy: 0.001)
        XCTAssertEqual(try upgraded.note(byURL: "https://example.com/p1")?.id, "saved-1")
        XCTAssertEqual(try upgraded.search("starlightv1", kind: .note).map(\.refID), ["saved-1"])
    }

    func testSchemaV2GainsReadPagesAndSuggestionColumnsAndKeepsItsData() throws {
        let v2URL = directory.appendingPathComponent("v2.sqlite")
        let old = try PiperDatabase(url: v2URL)
        try old.saveFeed(FeedRecord(id: "f", title: "F", mode: .off))
        try old.saveArticle(ArticleRecord(articleID: "a", feedID: "f", uniqueID: "a", title: "Marigold"), initialState: .fav)
        try old.saveNote(NoteRecord(id: "n", body: "note"))
        old.close()
        // The parts of the schema that version 2 did not have.
        var raw: OpaquePointer?
        XCTAssertEqual(sqlite3_open(v2URL.path, &raw), SQLITE_OK)
        XCTAssertEqual(sqlite3_exec(raw, """
        DROP TABLE read_pages;
        DROP TABLE suggestions;
        CREATE TABLE suggestions (
            host TEXT PRIMARY KEY, feed_url TEXT, title TEXT, visits INTEGER NOT NULL,
            score REAL NOT NULL, ignored INTEGER NOT NULL DEFAULT 0
        );
        INSERT INTO suggestions VALUES ('a.example', 'https://a.example/rss', 'A', 4, 2.5, 1);
        UPDATE meta SET value = '2' WHERE key = 'schema_version';
        """, nil, nil, nil), SQLITE_OK)
        sqlite3_close(raw)

        // The second open finds nothing to change.
        for _ in 0..<2 {
            let upgraded = try PiperDatabase(url: v2URL)
            defer { upgraded.close() }
            XCTAssertEqual(try upgraded.metaValue(for: "schema_version"), "3")
            XCTAssertEqual(try upgraded.suggestions(), [
                SuggestionRecord(host: "a.example", feedURL: "https://a.example/rss", title: "A", visits: 4, score: 2.5, ignored: true)
            ])
            XCTAssertEqual(try upgraded.feed(id: "f")?.mode, .off)
            XCTAssertEqual(try upgraded.status(articleID: "a")?.state, .fav)
            XCTAssertEqual(try upgraded.search("Marigold").map(\.refID), ["a"])
            XCTAssertNotNil(try upgraded.note(id: "n"))
            XCTAssertEqual(try upgraded.readPages(since: .distantPast), [])
        }
    }

    // MARK: - Status Preservation & Constraint

    func testArticleUpsertPreservesExistingStatusState() throws {
        let feed = FeedRecord(id: "https://example.com/feed.xml", title: "Example")
        try db.saveFeed(feed)

        let states: [(String, ArticleState)] = [
            ("a-unread", .unread),
            ("a-read", .read),
            ("a-fav", .fav)
        ]

        let arrived = Date(timeIntervalSince1970: 1_700_000_000)
        for (id, state) in states {
            let article = ArticleRecord(articleID: id, feedID: feed.id, uniqueID: id, title: "Initial \(id)")
            try db.saveArticle(article, dateArrived: arrived)
            try db.setStatus(state, for: id, dateArrived: arrived)
        }

        // Simulate a feed refresh updating every article with a newer dateArrived and default unread state.
        let later = Date(timeIntervalSince1970: 1_700_100_000)
        let refreshed = states.map { id, _ in
            ArticleRecord(articleID: id, feedID: feed.id, uniqueID: id, title: "Updated \(id)", summary: "New body")
        }
        try db.saveArticles(refreshed, initialState: .unread, dateArrived: later)

        for (id, expectedState) in states {
            let stored = try db.article(id: id)
            XCTAssertEqual(stored?.title, "Updated \(id)")
            let status = try db.status(articleID: id)
            XCTAssertEqual(status?.state, expectedState, "Status for \(id) should stay \(expectedState.rawValue)")
            XCTAssertEqual(status?.dateArrived.timeIntervalSince1970 ?? 0, arrived.timeIntervalSince1970, accuracy: 0.001)
        }
    }

    func testInvalidStatusIsRejectedByCheckConstraint() throws {
        var raw: OpaquePointer?
        XCTAssertEqual(sqlite3_open(dbURL.path, &raw), SQLITE_OK)
        defer { sqlite3_close(raw) }

        let sql = "INSERT INTO statuses (article_id, state, date_arrived) VALUES ('bad', 'archived', 1000)"
        let code = sqlite3_exec(raw, sql, nil, nil, nil)
        XCTAssertEqual(code, SQLITE_CONSTRAINT)
    }

    // MARK: - Retention

    func testPruneAppliesNetNewsWireRetentionRules() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func daysAgo(_ days: Double) -> Date { now.addingTimeInterval(-days * 86_400) }

        let feed = FeedRecord(id: "https://example.com/feed.xml", title: "Example")
        try db.saveFeed(feed)

        // Articles:
        // 1. Old read (35d) -> pruned
        try insertArticle("old-read", feedID: feed.id, title: "OldReadUniqueToken", url: "https://example.com/old-read", state: .read, arrived: daysAgo(35))
        // 2. Recent read (20d) -> kept
        try insertArticle("recent-read", feedID: feed.id, title: "RecentRead", url: "https://example.com/recent-read", state: .read, arrived: daysAgo(20))
        // 3. Old unread (60d) -> kept
        try insertArticle("old-unread", feedID: feed.id, title: "OldUnread", url: "https://example.com/old-unread", state: .unread, arrived: daysAgo(60))
        // 4. Old fav (120d) -> kept
        try insertArticle("old-fav", feedID: feed.id, title: "OldFav", url: "https://example.com/old-fav", state: .fav, arrived: daysAgo(120))

        // Orphan statuses (no row in articles):
        try db.setStatus(.read, for: "orphan-read-old", dateArrived: daysAgo(95))
        try db.setStatus(.read, for: "orphan-read-recent", dateArrived: daysAgo(45))
        try db.setStatus(.fav, for: "orphan-fav-old", dateArrived: daysAgo(150))
        try db.setStatus(.unread, for: "orphan-unread-old", dateArrived: daysAgo(150))

        // Pages:
        try db.savePage(PageRecord(url: "https://example.com/old-read", text: "Pruned article page", savedAt: daysAgo(35)))
        try db.savePage(PageRecord(url: "https://example.com/recent-read", text: "Kept article page", savedAt: daysAgo(20)))
        try db.savePage(PageRecord(url: "https://example.com/note-link", text: "Kept note page", savedAt: daysAgo(10)))
        try db.savePage(PageRecord(url: "https://example.com/orphan-page", text: "Orphan page", savedAt: now))

        // Sessions: insert 505, expect 500 newest to survive.
        for i in 0..<505 {
            try db.saveSession(SessionRecord(
                id: "session-\(String(format: "%03d", i))",
                folder: "/tmp/work",
                data: "{}",
                updatedAt: now.addingTimeInterval(Double(i))
            ))
        }

        // Old note with URL: must never be pruned, and keeps its cached page alive.
        try db.saveNote(NoteRecord(
            id: "old-note",
            folder: "Notes",
            title: "Forever",
            body: "Keep this note forever",
            url: "https://example.com/note-link",
            createdAt: daysAgo(400),
            modifiedAt: daysAgo(400)
        ))

        let result = try db.prune(now: now)
        XCTAssertEqual(result.articlesDeleted, 1)
        XCTAssertEqual(result.statusesDeleted, 3)
        XCTAssertEqual(result.pagesDeleted, 2)
        XCTAssertEqual(result.sessionsDeleted, 5)

        // Verify surviving articles.
        XCTAssertNil(try db.article(id: "old-read"))
        XCTAssertNotNil(try db.article(id: "recent-read"))
        XCTAssertNotNil(try db.article(id: "old-unread"))
        XCTAssertNotNil(try db.article(id: "old-fav"))

        // Pruned article's FTS5 entry was removed by the delete trigger.
        XCTAssertTrue(try db.search("OldReadUniqueToken").isEmpty)

        // Verify surviving statuses.
        XCTAssertNotNil(try db.status(articleID: "old-read")) // only 35d old, kept until 90d
        XCTAssertNil(try db.status(articleID: "orphan-read-old"))
        XCTAssertNotNil(try db.status(articleID: "orphan-read-recent"))
        // An orphan status of any state goes after 90 days.
        XCTAssertNil(try db.status(articleID: "orphan-fav-old"))
        XCTAssertNil(try db.status(articleID: "orphan-unread-old"))

        // Verify surviving pages.
        XCTAssertEqual(Set(try db.pageURLs()), ["https://example.com/recent-read", "https://example.com/note-link"])

        // Verify surviving sessions (005..504).
        let survivingSessions = try db.sessions()
        XCTAssertEqual(survivingSessions.count, 500)
        XCTAssertNil(try db.session(id: "session-000"))
        XCTAssertNil(try db.session(id: "session-004"))
        XCTAssertNotNil(try db.session(id: "session-005"))
        XCTAssertNotNil(try db.session(id: "session-504"))

        // Verify note survived.
        XCTAssertNotNil(try db.note(id: "old-note"))
    }

    func testPruneKeepsProtectedArticlesPagesAndSessions() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func daysAgo(_ days: Double) -> Date { now.addingTimeInterval(-days * 86_400) }

        let feed = FeedRecord(id: "https://example.com/feed.xml", title: "Example")
        try db.saveFeed(feed)

        let keptArticleID = "old-read-'kept'"
        let prunedArticleID = "old-read-pruned"
        try insertArticle(keptArticleID, feedID: feed.id, title: "KeptOldRead",
                          url: "https://example.com/kept-old", state: .read, arrived: daysAgo(45))
        try insertArticle(prunedArticleID, feedID: feed.id, title: "PrunedOldRead",
                          url: "https://example.com/pruned-old", state: .read, arrived: daysAgo(45))
        try db.savePage(PageRecord(url: "https://example.com/kept-old", text: "Kept page text", savedAt: daysAgo(45)))
        try db.savePage(PageRecord(url: "https://example.com/pruned-old", text: "Pruned page text", savedAt: daysAgo(45)))

        let keptOldSessionID = "session-001-'open'"
        for index in 0..<505 {
            let id = index == 1 ? keptOldSessionID : "session-\(String(format: "%03d", index))"
            try db.saveSession(SessionRecord(
                id: id,
                folder: "/tmp/work",
                data: "{}",
                updatedAt: now.addingTimeInterval(Double(index))
            ))
        }

        let result = try db.prune(
            keepingArticles: [keptArticleID],
            keepingSessions: [keptOldSessionID],
            now: now
        )
        XCTAssertEqual(result.articlesDeleted, 1)
        XCTAssertEqual(result.pagesDeleted, 1)
        XCTAssertEqual(result.sessionsDeleted, 4)

        XCTAssertNotNil(try db.article(id: keptArticleID))
        XCTAssertNil(try db.article(id: prunedArticleID))
        XCTAssertEqual(Set(try db.pageURLs()), ["https://example.com/kept-old"])

        XCTAssertEqual(try db.sessions().count, 501)
        XCTAssertNotNil(try db.session(id: keptOldSessionID))
        XCTAssertNil(try db.session(id: "session-000"))
        XCTAssertNil(try db.session(id: "session-002"))
        XCTAssertNotNil(try db.session(id: "session-504"))
    }

    // MARK: - Article Lists

    func testArticleListLeavesOutTheBodiesAndKeepsTheRowsOfTheFullQuery() throws {
        let feed = FeedRecord(id: "https://example.com/feed.xml", title: "Example")
        try db.saveFeed(feed)
        for index in 0..<3 {
            try db.saveArticle(ArticleRecord(
                articleID: "a\(index)", feedID: feed.id, uniqueID: "a\(index)", title: "Title \(index)",
                summary: "Summary", contentHTML: "<p>Body</p>", contentText: "Body", url: "https://example.com/\(index)",
                authors: "[\"Ann\"]", attachments: "[]", datePublished: Date(timeIntervalSince1970: Double(1_000 + index))
            ))
        }
        try db.setStatus(.fav, for: "a1")

        for state in [ArticleState.unread, .fav] {
            let full = try db.articlesWithStatus(state: state)
            let list = try db.articleListWithStatus(state: state)
            XCTAssertEqual(list.map(\.article.articleID), full.map(\.article.articleID))
            XCTAssertEqual(list.map(\.status), full.map(\.status))
        }
        let list = try db.articleListWithStatus(feedID: feed.id)
        XCTAssertEqual(list.map(\.article.articleID), ["a2", "a1", "a0"])
        for row in list {
            XCTAssertNotNil(row.article.title)
            XCTAssertNotNil(row.article.url)
            XCTAssertNil(row.article.summary)
            XCTAssertNil(row.article.contentHTML)
            XCTAssertNil(row.article.contentText)
            XCTAssertNil(row.article.authors)
            XCTAssertNil(row.article.attachments)
        }
        XCTAssertEqual(try db.articleListWithStatus(state: .unread, keeping: ["a1"]).map(\.article.articleID), ["a2", "a1", "a0"])
    }

    func testStateFilterReadsTheStatusIndex() throws {
        let plan = try queryPlan("""
        SELECT a.article_id FROM statuses s JOIN articles a ON a.article_id = s.article_id
        WHERE s.state = 'unread' ORDER BY COALESCE(a.date_published, s.date_arrived, 0) DESC
        """)
        XCTAssertTrue(plan.contains("statuses_state_arrived"), plan)
        XCTAssertFalse(plan.contains("SCAN a"), plan)
    }

    func testTodayUnreadCountFollowsModeDateKeptAndExcludedArticles() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let since = now.addingTimeInterval(-7 * 86_400)
        try db.saveFeed(FeedRecord(id: "on", title: "On"))
        try db.saveFeed(FeedRecord(id: "off", title: "Off", mode: .off))
        try db.saveFeed(FeedRecord(id: "suggested", title: "Suggested", mode: .suggested))
        func add(_ id: String, feed: String, daysAgo: Double, state: ArticleState) throws {
            let date = now.addingTimeInterval(-daysAgo * 86_400)
            try db.saveArticle(ArticleRecord(articleID: id, feedID: feed, uniqueID: id, title: id, datePublished: date),
                               initialState: state, dateArrived: date)
        }
        try add("new", feed: "on", daysAgo: 1, state: .unread)
        try add("open", feed: "on", daysAgo: 1, state: .unread)
        try add("kept", feed: "on", daysAgo: 2, state: .read)
        try add("old", feed: "on", daysAgo: 30, state: .unread)
        try add("hidden", feed: "off", daysAgo: 1, state: .unread)
        try add("suggestion", feed: "suggested", daysAgo: 1, state: .unread)
        try add("kept-suggestion", feed: "suggested", daysAgo: 1, state: .read)

        XCTAssertEqual(try db.todayUnreadCount(since: since), 2)
        XCTAssertEqual(try db.todayUnreadCount(since: since, keeping: ["kept"]), 3)
        XCTAssertEqual(try db.todayUnreadCount(since: since, keeping: ["kept", "kept-suggestion"]), 3)
        XCTAssertEqual(try db.todayUnreadCount(since: since, keeping: ["kept"], excluding: ["open"]), 2)
    }

    func testRefreshKeepsUnchangedArticlesAndTheirSearchEntries() throws {
        let feed = FeedRecord(id: "https://example.com/feed.xml", title: "Example")
        try db.saveFeed(feed)
        let first = ArticleRecord(articleID: "one", feedID: feed.id, uniqueID: "one", title: "First",
                                  contentText: "Alpha", datePublished: Date(timeIntervalSince1970: 1_700_000_000.123456))
        let second = ArticleRecord(articleID: "two", feedID: feed.id, uniqueID: "two", title: "Second", contentText: "Beta")
        XCTAssertEqual(try db.insertOrUpdateArticles([first, second]), 2)
        let firstRow = try XCTUnwrap(db.article(id: "one")?.searchRowID)
        let secondRow = try XCTUnwrap(db.article(id: "two")?.searchRowID)

        // The same content again: no new row, and the search entry stays.
        XCTAssertEqual(try db.insertOrUpdateArticles([first, second]), 0)
        XCTAssertEqual(try db.article(id: "one")?.searchRowID, firstRow)
        XCTAssertEqual(try db.article(id: "two")?.searchRowID, secondRow)

        // New content: the row and the search entry change.
        var changed = first
        changed.title = "First, edited"
        changed.contentText = "Gamma"
        XCTAssertEqual(try db.insertOrUpdateArticles([changed]), 0)
        XCTAssertEqual(try db.article(id: "one")?.title, "First, edited")
        XCTAssertGreaterThan(try XCTUnwrap(db.article(id: "one")?.searchRowID), secondRow)
        XCTAssertEqual(try db.search("Gamma").map(\.refID), ["one"])
        XCTAssertTrue(try db.search("Alpha").isEmpty)
    }

    // MARK: - FTS5 Search

    func testFTS5SearchFindsUpdatesAndDeletesViaTriggers() throws {
        let feed = FeedRecord(id: "https://example.com/feed.xml", title: "Example")
        try db.saveFeed(feed)

        let article = ArticleRecord(
            articleID: "art-1",
            feedID: feed.id,
            uniqueID: "art-1",
            title: "SQLite WAL internals",
            contentText: "Checkpointing write-ahead logs with starlight clarity"
        )
        try db.saveArticle(article)

        let note = NoteRecord(
            id: "note-1",
            folder: "Notes/DB",
            title: "Starlight thoughts",
            body: "Remember to benchmark FTS5 triggers"
        )
        try db.saveNote(note)

        let both = try db.search("starlight")
        XCTAssertEqual(Set(both.map(\.refID)), ["art-1", "note-1"])

        let articlesOnly = try db.search("starlight", kind: .article)
        XCTAssertEqual(articlesOnly.map(\.refID), ["art-1"])

        let notesOnly = try db.search("starlight", kind: .note)
        XCTAssertEqual(notesOnly.map(\.refID), ["note-1"])

        // Update replaces the old FTS5 entry without leaving stale text behind.
        var updatedNote = note
        updatedNote.title = "Moonbeam thoughts"
        try db.saveNote(updatedNote)
        XCTAssertEqual(try db.search("starlight", kind: .note).count, 0)
        XCTAssertEqual(try db.search("moonbeam", kind: .note).map(\.refID), ["note-1"])

        // Deleting a note removes its search row via notes_after_delete.
        try db.deleteNote(id: "note-1")
        XCTAssertTrue(try db.search("moonbeam").isEmpty)

        // Deleting a feed cascades to articles and removes its search row via articles_after_delete.
        try db.deleteFeed(id: feed.id)
        XCTAssertTrue(try db.search("starlight").isEmpty)
    }

    // MARK: - CRUD Smoke Tests

    func testSuggestionsNotesFoldersAndMetaCRUD() throws {
        let checked = Date(timeIntervalSince1970: 1_800_000_000)
        try db.saveSuggestion(SuggestionRecord(host: "a.com", feedURL: "https://a.com/rss", title: "A", visits: 10, score: 5.0))
        try db.saveSuggestion(SuggestionRecord(host: "b.com", feedURL: "https://b.com/rss", title: "B", visits: 8, score: 4.0))
        try db.saveSuggestion(SuggestionRecord(host: "a.com", feedURL: "https://a.com/rss", title: "A", visits: 10, score: 5.0, ignored: true))
        try db.replaceSuggestions([
            SuggestionRecord(host: "a.com", feedURL: "https://a.com/rss", title: "A2", visits: 99, score: 9.0),
            SuggestionRecord(host: "c.com", feedURL: "https://c.com/rss", title: "C", visits: 3, score: 2.0, checkedAt: checked, feedCount: 2)
        ])
        let suggestions = try db.suggestions()
        XCTAssertEqual(suggestions.map(\.host), ["a.com", "c.com"])
        XCTAssertEqual(suggestions.first(where: { $0.host == "a.com" })?.ignored, true)
        XCTAssertEqual(suggestions.last?.checkedAt, checked)
        XCTAssertEqual(suggestions.last?.feedCount, 2)

        try db.saveNote(NoteRecord(id: "n1", folder: "Notes", body: "one"))
        try db.saveNote(NoteRecord(id: "n2", folder: "Notes/Projects", body: "two"))
        XCTAssertEqual(try db.noteFolders(), ["Notes", "Notes/Projects"])
        XCTAssertEqual(try db.notes(folder: "Notes/Projects").map(\.id), ["n2"])

        try db.setMetaValue("hello", for: "custom")
        XCTAssertEqual(try db.metaValue(for: "custom"), "hello")
        try db.deleteMetaValue(for: "custom")
        XCTAssertNil(try db.metaValue(for: "custom"))
    }

    func testReadPagesUpdateSortPruneAndFollowTheirFeed() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func page(_ url: String, feed: String = "f", article: String? = nil, daysAgo: Double) -> ReadPageRecord {
            ReadPageRecord(url: url, feedID: feed, articleID: article, title: url, readAt: now.addingTimeInterval(-daysAgo * 86_400))
        }
        try db.saveFeed(FeedRecord(id: "f", title: "F"))
        try db.saveFeed(FeedRecord(id: "g", title: "G", mode: .suggested))
        try db.saveReadPages([
            page("f.example/old", daysAgo: 8), page("f.example/a", daysAgo: 3),
            page("f.example/b", daysAgo: 2), page("g.example/c", feed: "g", daysAgo: 1)
        ])
        try db.saveReadPages([page("f.example/a", article: "a", daysAgo: 0)])

        XCTAssertEqual(try db.readPages(since: .distantPast).map(\.url), ["f.example/a", "g.example/c", "f.example/b", "f.example/old"])
        XCTAssertEqual(try db.readPages(since: .distantPast).first, page("f.example/a", article: "a", daysAgo: 0))

        XCTAssertEqual(try db.prune(now: now).readPagesDeleted, 1)
        XCTAssertEqual(try db.readPages(since: .distantPast).count, 3)

        try db.deleteFeed(id: "g")
        XCTAssertEqual(try db.readPages(since: .distantPast).map(\.url), ["f.example/a", "f.example/b"])
    }

    // MARK: - Helpers

    private func insertArticle(
        _ id: String,
        feedID: String,
        title: String,
        url: String,
        state: ArticleState,
        arrived: Date
    ) throws {
        let article = ArticleRecord(articleID: id, feedID: feedID, uniqueID: id, title: title, url: url)
        try db.saveArticle(article, initialState: state, dateArrived: arrived)
    }

    /// The details of `EXPLAIN QUERY PLAN`, one step on each line.
    private func queryPlan(_ sql: String) throws -> String {
        var raw: OpaquePointer?
        XCTAssertEqual(sqlite3_open_v2(dbURL.path, &raw, SQLITE_OPEN_READONLY, nil), SQLITE_OK)
        defer { sqlite3_close(raw) }
        var statement: OpaquePointer?
        XCTAssertEqual(sqlite3_prepare_v2(raw, "EXPLAIN QUERY PLAN " + sql, -1, &statement, nil), SQLITE_OK)
        defer { sqlite3_finalize(statement) }
        var steps: [String] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            if let cString = sqlite3_column_text(statement, 3) { steps.append(String(cString: cString)) }
        }
        return steps.joined(separator: "\n")
    }

    private func sqliteObjects(type: String) throws -> Set<String> {
        var raw: OpaquePointer?
        XCTAssertEqual(sqlite3_open_v2(dbURL.path, &raw, SQLITE_OPEN_READONLY, nil), SQLITE_OK)
        defer { sqlite3_close(raw) }
        var statement: OpaquePointer?
        XCTAssertEqual(sqlite3_prepare_v2(raw, "SELECT name FROM sqlite_master WHERE type = ?", -1, &statement, nil), SQLITE_OK)
        defer { sqlite3_finalize(statement) }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        sqlite3_bind_text(statement, 1, type, -1, transient)
        var names: Set<String> = []
        while sqlite3_step(statement) == SQLITE_ROW {
            if let cString = sqlite3_column_text(statement, 0) {
                names.insert(String(cString: cString))
            }
        }
        return names
    }
}
