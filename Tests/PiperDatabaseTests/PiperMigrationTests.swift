import CSQLite
import Foundation
import PiperDatabase
import XCTest

final class PiperMigrationTests: XCTestCase {

    // MARK: - Properties

    private var directory: URL!
    private var destinationURL: URL!
    private var notesURL: URL!
    private var feedsURL: URL!

    // MARK: - Setup

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("piper-migration-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        destinationURL = directory.appendingPathComponent("piper.sqlite")
        notesURL = directory.appendingPathComponent("notes.sqlite")
        feedsURL = directory.appendingPathComponent("Feeds.sqlite")
    }

    override func tearDownWithError() throws {
        if let directory, FileManager.default.fileExists(atPath: directory.path) {
            try FileManager.default.removeItem(at: directory)
        }
    }

    // MARK: - Tests

    func testMigrateIfNeededIsNoOpWhenNoLegacyDatabasesExist() throws {
        let report = try PiperMigration.migrateIfNeeded(to: destinationURL, notesURL: notesURL, feedsURL: feedsURL)
        XCTAssertFalse(report.didMigrate)
        XCTAssertFalse(FileManager.default.fileExists(atPath: destinationURL.path))
    }

    func testMigrateIfNeededImportsLegacyDatabasesAndIsIdempotent() throws {
        try createLegacyFeedsDatabase(at: feedsURL, includeModeColumn: true)
        let ids = try createLegacyNotesDatabase(at: notesURL)

        let originalNotesBytes = try Data(contentsOf: notesURL)
        let originalFeedsBytes = try Data(contentsOf: feedsURL)

        let report = try PiperMigration.migrateIfNeeded(to: destinationURL, notesURL: notesURL, feedsURL: feedsURL)
        XCTAssertTrue(report.didMigrate)
        XCTAssertEqual(report.feeds, 1)
        XCTAssertEqual(report.articles, 2)
        XCTAssertEqual(report.suggestions, 1)
        XCTAssertEqual(report.notes, 3) // plain note + empty-section note + note with URL & body text
        XCTAssertEqual(report.savedLinks, 4) // unread, done, kept+unread, kept+done
        XCTAssertEqual(report.pages, 1)
        XCTAssertEqual(report.sessions, 1) // margin session dropped

        // Legacy files are untouched.
        XCTAssertEqual(try Data(contentsOf: notesURL), originalNotesBytes)
        XCTAssertEqual(try Data(contentsOf: feedsURL), originalFeedsBytes)

        let db = try PiperDatabase(url: destinationURL)
        XCTAssertNotNil(try db.metaValue(for: PiperMigration.migratedAtKey))
        XCTAssertNil(try db.feed(id: "saved"))

        // Feeds.sqlite data.
        let feed = try db.feed(id: "https://daringfireball.net/feeds/main")
        XCTAssertEqual(feed?.title, "Daring Fireball")
        XCTAssertEqual(feed?.mode, .off)
        XCTAssertEqual(try db.status(articleID: "df-1")?.state, .read)
        XCTAssertEqual(try db.status(articleID: "df-2")?.state, .unread)
        XCTAssertEqual(try db.status(articleID: "df-1")?.dateArrived.timeIntervalSince1970 ?? 0, 1_700_000_100, accuracy: 0.001)
        XCTAssertEqual(try db.suggestions().map(\.host), ["swift.org"])

        // Plain notes (child highlight skipped).
        XCTAssertEqual(try db.note(id: ids.plain.uuidString)?.folder, "Inbox")
        XCTAssertEqual(try db.note(id: ids.plain.uuidString)?.body, "Buy coffee beans")
        XCTAssertEqual(try db.note(id: ids.emptySection.uuidString)?.folder, "Notes")
        XCTAssertEqual(try db.note(id: ids.noteWithURLAndBody.uuidString)?.folder, "Research")
        XCTAssertNil(try db.note(id: ids.childHighlight.uuidString))
        XCTAssertNil(try db.article(id: ids.childHighlight.uuidString))

        // Saved links are migrated directly into notes.
        let linkUnread = try XCTUnwrap(try db.note(id: ids.linkUnread.uuidString))
        XCTAssertEqual(linkUnread.folder, "Inbox")
        XCTAssertEqual(linkUnread.title, "Unread Link Title")
        XCTAssertEqual(linkUnread.url, "https://example.com/unread")
        XCTAssertEqual(linkUnread.source, "Example")

        let linkDone = try XCTUnwrap(try db.note(id: ids.linkDone.uuidString))
        XCTAssertEqual(linkDone.title, "Done Site")
        XCTAssertEqual(linkDone.url, "https://example.com/done")
        XCTAssertEqual(linkDone.source, "Done Site")

        XCTAssertEqual(try db.note(id: ids.linkKeptUnread.uuidString)?.url, "https://example.com/kept")
        XCTAssertEqual(try db.note(id: ids.linkKeptDone.uuidString)?.url, "https://example.com/kept-done")

        // Pages.
        XCTAssertEqual(try db.page(url: "https://example.com/unread")?.text, "Cached article text")

        // Sessions (margin dropped).
        let sessions = try db.sessions()
        XCTAssertEqual(sessions.count, 1)
        XCTAssertEqual(sessions.first?.id, "sess-main")
        XCTAssertEqual(sessions.first?.agentID, "claude-code")
        XCTAssertEqual(sessions.first?.resumeID, "resume-xyz")
        XCTAssertEqual(sessions.first?.unread, true)

        // FTS5 search indexes migrated articles, saved links, and notes.
        XCTAssertEqual(try db.search("coffee").map(\.refID), [ids.plain.uuidString])
        XCTAssertEqual(try db.search("FireballUnique").map(\.refID), ["df-1"])
        XCTAssertEqual(try db.search("Unread Link Title").map(\.refID), [ids.linkUnread.uuidString])

        // Clipboard rows were not imported.
        XCTAssertTrue(try db.search("ClipboardSecret").isEmpty)
        db.close()

        // Second run is a no-op.
        let second = try PiperMigration.migrateIfNeeded(to: destinationURL, notesURL: notesURL, feedsURL: feedsURL)
        XCTAssertFalse(second.didMigrate)
    }

    func testMigrateLegacyFeedsWithoutModeColumnAndExistingDestination() throws {
        try createLegacyFeedsDatabase(at: feedsURL, includeModeColumn: false)

        // Pre-create destination without migrated_at.
        let existing = try PiperDatabase(url: destinationURL)
        XCTAssertNil(try existing.metaValue(for: PiperMigration.migratedAtKey))
        existing.close()

        let report = try PiperMigration.migrateIfNeeded(to: destinationURL, notesURL: notesURL, feedsURL: feedsURL)
        XCTAssertTrue(report.didMigrate)
        XCTAssertEqual(report.feeds, 1)

        let db = try PiperDatabase(url: destinationURL)
        XCTAssertEqual(try db.feed(id: "https://daringfireball.net/feeds/main")?.mode, .on)
        XCTAssertNotNil(try db.metaValue(for: PiperMigration.migratedAtKey))
    }

    // MARK: - Fixture Builders

    private func createLegacyFeedsDatabase(at url: URL, includeModeColumn: Bool) throws {
        var handle: OpaquePointer?
        XCTAssertEqual(sqlite3_open(url.path, &handle), SQLITE_OK)
        defer { sqlite3_close(handle) }

        let modeColumn = includeModeColumn ? ", mode TEXT NOT NULL DEFAULT 'on'" : ""
        let modeInsertCol = includeModeColumn ? ", mode" : ""
        let modeInsertVal = includeModeColumn ? ", 'off'" : ""

        let sql = """
        CREATE TABLE feeds (
            id TEXT PRIMARY KEY, title TEXT NOT NULL, home TEXT, etag TEXT, last_modified TEXT,
            failures INTEGER NOT NULL DEFAULT 0, next_fetch REAL NOT NULL, error TEXT\(modeColumn)
        );
        CREATE TABLE articles (
            id TEXT PRIMARY KEY, feed_id TEXT NOT NULL, url TEXT NOT NULL, title TEXT NOT NULL,
            summary TEXT NOT NULL, published REAL, arrived REAL NOT NULL, read INTEGER NOT NULL DEFAULT 0
        );
        CREATE TABLE suggestions (
            host TEXT PRIMARY KEY, feed_url TEXT, title TEXT, visits INTEGER NOT NULL,
            score REAL NOT NULL, ignored INTEGER NOT NULL DEFAULT 0
        );
        INSERT INTO feeds (id, title, home, failures, next_fetch\(modeInsertCol))
            VALUES ('https://daringfireball.net/feeds/main', 'Daring Fireball', 'https://daringfireball.net', 0, 0\(modeInsertVal));
        INSERT INTO articles (id, feed_id, url, title, summary, published, arrived, read)
            VALUES ('df-1', 'https://daringfireball.net/feeds/main', 'https://daringfireball.net/1', 'FireballUnique', 'Summary 1', 1700000000, 1700000100, 1);
        INSERT INTO articles (id, feed_id, url, title, summary, published, arrived, read)
            VALUES ('df-2', 'https://daringfireball.net/feeds/main', 'https://daringfireball.net/2', 'Second post', 'Summary 2', NULL, 1700000200, 0);
        INSERT INTO suggestions (host, feed_url, title, visits, score, ignored)
            VALUES ('swift.org', 'https://swift.org/atom.xml', 'Swift', 12, 7.5, 0);
        """
        XCTAssertEqual(sqlite3_exec(handle, sql, nil, nil, nil), SQLITE_OK)
    }

    private struct NoteIDs {
        let plain = UUID()
        let emptySection = UUID()
        let noteWithURLAndBody = UUID()
        let childHighlight = UUID()
        let linkUnread = UUID()
        let linkDone = UUID()
        let linkKeptUnread = UUID()
        let linkKeptDone = UUID()
    }

    private func createLegacyNotesDatabase(at url: URL) throws -> NoteIDs {
        let ids = NoteIDs()
        let created = Date(timeIntervalSince1970: 1_700_000_000)
        let refTime = created.timeIntervalSinceReferenceDate

        let snapshot: [String: Any] = [
            "sections": ["Inbox", "Research"],
            "activeSection": "Inbox",
            "notes": [
                [
                    "id": ids.plain.uuidString,
                    "text": "Buy coffee beans",
                    "section": "Inbox",
                    "sources": [] as [String],
                    "sourceURLs": [] as [String],
                    "isDone": false,
                    "createdAt": refTime,
                    "modifiedAt": refTime
                ],
                [
                    "id": ids.emptySection.uuidString,
                    "text": "Loose thought",
                    "section": "",
                    "sources": [] as [String],
                    "sourceURLs": [] as [String],
                    "isDone": false,
                    "createdAt": refTime,
                    "modifiedAt": refTime
                ],
                [
                    "id": ids.noteWithURLAndBody.uuidString,
                    "text": "Interesting quote about databases from an article",
                    "section": "Research",
                    "sources": ["Example"],
                    "sourceURLs": ["https://example.com/quote"],
                    "isDone": false,
                    "createdAt": refTime,
                    "modifiedAt": refTime
                ],
                [
                    "id": ids.childHighlight.uuidString,
                    "text": "Highlighted sentence",
                    "section": "Inbox",
                    "sources": [] as [String],
                    "sourceURLs": ["https://example.com/unread"],
                    "isDone": false,
                    "createdAt": refTime,
                    "modifiedAt": refTime,
                    "parent": ids.linkUnread.uuidString,
                    "tags": ["highlight"]
                ],
                [
                    "id": ids.linkUnread.uuidString,
                    "text": "https://example.com/unread",
                    "section": "Inbox",
                    "sources": ["Example"],
                    "sourceURLs": ["https://example.com/unread"],
                    "isDone": false,
                    "createdAt": refTime,
                    "modifiedAt": refTime,
                    "reading": ["title": "Unread Link Title", "progress": 0.0]
                ],
                [
                    "id": ids.linkDone.uuidString,
                    "text": "",
                    "section": "Inbox",
                    "sources": ["Done Site"],
                    "sourceURLs": ["https://example.com/done"],
                    "isDone": true,
                    "createdAt": refTime,
                    "modifiedAt": refTime
                ],
                [
                    "id": ids.linkKeptUnread.uuidString,
                    "text": "https://example.com/kept",
                    "section": "Inbox",
                    "sources": [] as [String],
                    "sourceURLs": ["https://example.com/kept"],
                    "isDone": false,
                    "createdAt": refTime,
                    "modifiedAt": refTime,
                    "tags": ["kept"]
                ],
                [
                    "id": ids.linkKeptDone.uuidString,
                    "text": "https://example.com/kept-done",
                    "section": "Inbox",
                    "sources": [] as [String],
                    "sourceURLs": ["https://example.com/kept-done"],
                    "isDone": true,
                    "createdAt": refTime,
                    "modifiedAt": refTime,
                    "tags": ["kept"]
                ]
            ]
        ]
        let stateData = try JSONSerialization.data(withJSONObject: snapshot)

        let mainSessionData = try JSONSerialization.data(withJSONObject: [
            "id": UUID().uuidString,
            "folder": "/tmp/project",
            "purpose": "session",
            "claudeSessionID": "resume-xyz",
            "state": "idle",
            "unread": true,
            "blocks": [] as [Any]
        ])
        let marginSessionData = try JSONSerialization.data(withJSONObject: [
            "id": UUID().uuidString,
            "folder": "/tmp/project",
            "purpose": "margin",
            "state": "idle",
            "unread": false,
            "blocks": [] as [Any]
        ])

        var handle: OpaquePointer?
        XCTAssertEqual(sqlite3_open(url.path, &handle), SQLITE_OK)
        defer { sqlite3_close(handle) }

        let schema = """
        CREATE TABLE state (id INTEGER PRIMARY KEY CHECK(id=1), version INTEGER NOT NULL, data BLOB NOT NULL);
        CREATE TABLE clipboard (id TEXT PRIMARY KEY, text TEXT NOT NULL, copied_at REAL NOT NULL, source TEXT);
        CREATE TABLE sessions (id TEXT PRIMARY KEY, folder TEXT NOT NULL, updated_at REAL NOT NULL, data BLOB NOT NULL);
        CREATE TABLE pages (url TEXT PRIMARY KEY, text TEXT NOT NULL, saved_at REAL NOT NULL);
        INSERT INTO clipboard VALUES ('clip-1', 'ClipboardSecret', 1700000000, 'Safari');
        INSERT INTO pages VALUES ('https://example.com/unread', 'Cached article text', 1700000000);
        """
        XCTAssertEqual(sqlite3_exec(handle, schema, nil, nil, nil), SQLITE_OK)

        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        var stmt: OpaquePointer?
        XCTAssertEqual(sqlite3_prepare_v2(handle, "INSERT INTO state VALUES (1, 2, ?)", -1, &stmt, nil), SQLITE_OK)
        stateData.withUnsafeBytes { bytes in
            _ = sqlite3_bind_blob(stmt, 1, bytes.baseAddress, Int32(bytes.count), transient)
        }
        XCTAssertEqual(sqlite3_step(stmt), SQLITE_DONE)
        sqlite3_finalize(stmt)

        for (id, data) in [("sess-main", mainSessionData), ("sess-margin", marginSessionData)] {
            XCTAssertEqual(sqlite3_prepare_v2(handle, "INSERT INTO sessions VALUES (?, '/tmp/project', 1700000500, ?)", -1, &stmt, nil), SQLITE_OK)
            sqlite3_bind_text(stmt, 1, id, -1, transient)
            data.withUnsafeBytes { bytes in
                _ = sqlite3_bind_blob(stmt, 2, bytes.baseAddress, Int32(bytes.count), transient)
            }
            XCTAssertEqual(sqlite3_step(stmt), SQLITE_DONE)
            sqlite3_finalize(stmt)
        }

        return ids
    }
}
