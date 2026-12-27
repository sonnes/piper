import CSQLite
import Foundation

/// Single SQLite store for all app-managed Piper data: feeds, articles, statuses,
/// suggestions, read pages, notes, cached pages, agent sessions, full-text search, and metadata.
///
/// Opens in WAL mode with foreign keys enabled and a 3000 ms busy timeout.
/// Each call runs on the caller's thread.
public final class PiperDatabase {

    // MARK: - Constants

    public static let schemaVersion = "3"
    public static let defaultBusyTimeoutMS: Int32 = 3000
    public static let maxRetainedSessions = 500
    public static let readArticleRetentionDays: TimeInterval = 30
    public static let orphanStatusRetentionDays: TimeInterval = 90
    public static let readPageRetentionDays: TimeInterval = 7

    // MARK: - Properties

    public let url: URL
    private(set) var handle: OpaquePointer?

    // MARK: - Initialization

    public init(url: URL) throws {
        self.url = url
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard sqlite3_open(url.path, &handle) == SQLITE_OK else {
            let message = handle.map { String(cString: sqlite3_errmsg($0)) } ?? "Unknown SQLite error."
            if let handle { sqlite3_close(handle) }
            self.handle = nil
            throw PiperDatabaseError("Cannot open piper database: \(message)")
        }
        do {
            sqlite3_busy_timeout(handle, Self.defaultBusyTimeoutMS)
            try execute("PRAGMA journal_mode = WAL")
            try execute("PRAGMA foreign_keys = ON")
            try createSchema()
            try migrateSchema()
            try seedDefaults()
        } catch {
            close()
            throw error
        }
    }

    deinit {
        close()
    }

    /// Closes the underlying SQLite connection. Safe to call more than once.
    public func close() {
        guard let handle else { return }
        sqlite3_close(handle)
        self.handle = nil
    }

    /// Returns the active SQLite journal mode (for example, `"wal"`).
    public func journalMode() throws -> String {
        let statement = try prepare("PRAGMA journal_mode")
        defer { sqlite3_finalize(statement) }
        guard sqlite3_step(statement) == SQLITE_ROW else { throw failure("reading journal_mode") }
        return text(statement, 0)
    }

    // MARK: - Transactions

    /// Runs `body` inside an `IMMEDIATE` transaction, rolling back on error.
    @discardableResult
    public func transaction<T>(_ body: () throws -> T) throws -> T {
        try execute("BEGIN IMMEDIATE")
        do {
            let result = try body()
            try execute("COMMIT")
            return result
        } catch {
            try? execute("ROLLBACK")
            throw error
        }
    }

    // MARK: - Meta

    public func metaValue(for key: String) throws -> String? {
        let statement = try prepare("SELECT value FROM meta WHERE key = ?")
        defer { sqlite3_finalize(statement) }
        bind(key, at: 1, in: statement)
        let result = sqlite3_step(statement)
        if result == SQLITE_DONE { return nil }
        guard result == SQLITE_ROW else { throw failure("reading meta") }
        return text(statement, 0)
    }

    public func setMetaValue(_ value: String, for key: String) throws {
        let statement = try prepare("""
        INSERT INTO meta (key, value) VALUES (?, ?)
        ON CONFLICT(key) DO UPDATE SET value = excluded.value
        """)
        defer { sqlite3_finalize(statement) }
        bind(key, at: 1, in: statement)
        bind(value, at: 2, in: statement)
        try step(statement, context: "saving meta")
    }

    public func deleteMetaValue(for key: String) throws {
        try run("DELETE FROM meta WHERE key = ?", key, context: "deleting meta")
    }

    // MARK: - Full-Text Search

    /// Updates or inserts the FTS5 index row for an article and stores its `search_rowid`.
    public func indexArticle(_ article: ArticleRecord) throws {
        let existingRowID = try currentSearchRowID(table: "articles", idColumn: "article_id", id: article.articleID)
        let body = article.contentText ?? article.summary ?? ""
        let newRowID = try replaceSearchRow(
            existingRowID: existingRowID,
            title: article.title ?? "",
            body: body,
            kind: .article,
            refID: article.articleID
        )
        let statement = try prepare("UPDATE articles SET search_rowid = ? WHERE article_id = ?")
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_int64(statement, 1, newRowID)
        bind(article.articleID, at: 2, in: statement)
        try step(statement, context: "updating article search_rowid")
    }

    /// Adds each article of a feed to the search index.
    public func indexArticles(feedID: String) throws {
        for article in try articles(feedID: feedID) {
            try indexArticle(article)
        }
    }

    /// Removes each article of a feed from the search index. The articles stay.
    public func removeArticlesFromSearch(feedID: String) throws {
        try run("""
        DELETE FROM search
        WHERE rowid IN (SELECT search_rowid FROM articles WHERE feed_id = ? AND search_rowid IS NOT NULL)
        """, feedID, context: "removing articles from search")
        try run("UPDATE articles SET search_rowid = NULL WHERE feed_id = ?", feedID, context: "clearing article search_rowid")
    }

    /// Updates or inserts the FTS5 index row for a note and stores its `search_rowid`.
    public func indexNote(_ note: NoteRecord) throws {
        let existingRowID = try currentSearchRowID(table: "notes", idColumn: "id", id: note.id)
        let newRowID = try replaceSearchRow(
            existingRowID: existingRowID,
            title: note.title ?? "",
            body: note.body,
            kind: .note,
            refID: note.id
        )
        let statement = try prepare("UPDATE notes SET search_rowid = ? WHERE id = ?")
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_int64(statement, 1, newRowID)
        bind(note.id, at: 2, in: statement)
        try step(statement, context: "updating note search_rowid")
    }

    /// Queries the FTS5 `search` table, ordered by BM25 relevance.
    public func search(_ query: String, kind: SearchKind? = nil, limit: Int = 50) throws -> [SearchHit] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, limit > 0 else { return [] }
        let sql: String
        if kind != nil {
            sql = """
            SELECT ref_id, kind, title, body, bm25(search)
            FROM search
            WHERE search MATCH ? AND kind = ?
            ORDER BY bm25(search)
            LIMIT ?
            """
        } else {
            sql = """
            SELECT ref_id, kind, title, body, bm25(search)
            FROM search
            WHERE search MATCH ?
            ORDER BY bm25(search)
            LIMIT ?
            """
        }
        let statement = try prepare(sql)
        defer { sqlite3_finalize(statement) }
        bind(trimmed, at: 1, in: statement)
        if let kind {
            bind(kind.rawValue, at: 2, in: statement)
            sqlite3_bind_int(statement, 3, Int32(limit))
        } else {
            sqlite3_bind_int(statement, 2, Int32(limit))
        }
        var hits: [SearchHit] = []
        while true {
            let result = sqlite3_step(statement)
            if result == SQLITE_DONE { return hits }
            guard result == SQLITE_ROW else { throw failure("searching index") }
            guard let hitKind = SearchKind(rawValue: text(statement, 1)) else { continue }
            hits.append(SearchHit(
                refID: text(statement, 0),
                kind: hitKind,
                title: text(statement, 2),
                body: text(statement, 3),
                rank: sqlite3_column_double(statement, 4)
            ))
        }
    }

    // MARK: - Retention

    /// Applies NetNewsWire-style `feedBased` retention in one transaction.
    ///
    /// - Deletes `articles` where `statuses.state = 'read'` and `statuses.date_arrived`
    ///   is older than 30 days, except articles in `keepingArticles`.
    /// - Deletes orphan `statuses` of any state where `date_arrived` is older
    ///   than 90 days and no matching row exists in `articles`.
    /// - Deletes `read_pages` where `read_at` is older than 7 days.
    /// - Deletes `pages` not referenced by any `articles.url` or `notes.url`.
    /// - Keeps only the 500 most recently updated `sessions`, plus any in `keepingSessions`.
    /// - Never deletes `notes`.
    @discardableResult
    public func prune(
        keepingArticles: Set<String> = [],
        keepingSessions: Set<String> = [],
        now: Date = Date()
    ) throws -> PruneResult {
        let articleCutoff = now.addingTimeInterval(-Self.readArticleRetentionDays * 86_400).timeIntervalSince1970
        let statusCutoff = now.addingTimeInterval(-Self.orphanStatusRetentionDays * 86_400).timeIntervalSince1970
        let keptArticles = keepingArticles.sorted()
        let keepArticlesClause = keptArticles.isEmpty
            ? ""
            : " AND article_id NOT IN (\(Self.placeholders(keptArticles.count)))"

        return try transaction {
            let articlesStatement = try prepare("""
            DELETE FROM articles
            WHERE article_id IN (
                SELECT article_id FROM statuses
                WHERE state = 'read' AND date_arrived < ?
            )\(keepArticlesClause)
            """)
            defer { sqlite3_finalize(articlesStatement) }
            sqlite3_bind_double(articlesStatement, 1, articleCutoff)
            for (index, articleID) in keptArticles.enumerated() {
                bind(articleID, at: Int32(index + 2), in: articlesStatement)
            }
            try step(articlesStatement, context: "pruning articles")
            let articlesDeleted = Int(sqlite3_changes(handle))

            let statusesStatement = try prepare("""
            DELETE FROM statuses
            WHERE date_arrived < ?
              AND article_id NOT IN (SELECT article_id FROM articles)
            """)
            defer { sqlite3_finalize(statusesStatement) }
            sqlite3_bind_double(statusesStatement, 1, statusCutoff)
            try step(statusesStatement, context: "pruning statuses")
            let statusesDeleted = Int(sqlite3_changes(handle))

            let readPagesDeleted = try deleteReadPages(before: now.addingTimeInterval(-Self.readPageRetentionDays * 86_400))

            try execute("""
            DELETE FROM pages
            WHERE url NOT IN (
                SELECT url FROM articles WHERE url IS NOT NULL
                UNION
                SELECT url FROM notes WHERE url IS NOT NULL
            )
            """)
            let pagesDeleted = Int(sqlite3_changes(handle))

            let sessionsDeleted = try deleteSessionsBeyond(Self.maxRetainedSessions, keeping: keepingSessions)

            return PruneResult(
                articlesDeleted: articlesDeleted,
                statusesDeleted: statusesDeleted,
                readPagesDeleted: readPagesDeleted,
                pagesDeleted: pagesDeleted,
                sessionsDeleted: sessionsDeleted
            )
        }
    }

    // MARK: - Internal Helpers

    func checkpointAndTruncateWAL() throws {
        try execute("PRAGMA wal_checkpoint(TRUNCATE)")
    }

    func prepare(_ sql: String) throws -> OpaquePointer? {
        guard let handle else { throw PiperDatabaseError("The database is closed.") }
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK else {
            throw failure("preparing statement")
        }
        return statement
    }

    func step(_ statement: OpaquePointer?, context: String) throws {
        guard sqlite3_step(statement) == SQLITE_DONE else { throw failure(context) }
    }

    func run(_ sql: String, _ argument: String, context: String) throws {
        let statement = try prepare(sql)
        defer { sqlite3_finalize(statement) }
        bind(argument, at: 1, in: statement)
        try step(statement, context: context)
    }

    func execute(_ sql: String) throws {
        guard let handle else { throw PiperDatabaseError("The database is closed.") }
        guard sqlite3_exec(handle, sql, nil, nil, nil) == SQLITE_OK else {
            throw failure("executing statement")
        }
    }

    func failure(_ context: String) -> PiperDatabaseError {
        let message = handle.map { String(cString: sqlite3_errmsg($0)) } ?? "The database is closed."
        return PiperDatabaseError("Cannot complete \(context): \(message)")
    }

    func bind(_ value: String?, at index: Int32, in statement: OpaquePointer?) {
        guard let value else {
            sqlite3_bind_null(statement, index)
            return
        }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        sqlite3_bind_text(statement, index, value, Int32(value.utf8.count), transient)
    }

    func bind(_ date: Date?, at index: Int32, in statement: OpaquePointer?) {
        guard let date else {
            sqlite3_bind_null(statement, index)
            return
        }
        sqlite3_bind_double(statement, index, date.timeIntervalSince1970)
    }

    func text(_ statement: OpaquePointer?, _ column: Int32) -> String {
        optionalText(statement, column) ?? ""
    }

    func optionalText(_ statement: OpaquePointer?, _ column: Int32) -> String? {
        guard sqlite3_column_type(statement, column) != SQLITE_NULL else { return nil }
        guard let bytes = sqlite3_column_blob(statement, column) else { return "" }
        let count = Int(sqlite3_column_bytes(statement, column))
        return String(decoding: Data(bytes: bytes, count: count), as: UTF8.self)
    }

    func optionalDate(_ statement: OpaquePointer?, _ column: Int32) -> Date? {
        guard sqlite3_column_type(statement, column) != SQLITE_NULL else { return nil }
        return Date(timeIntervalSince1970: sqlite3_column_double(statement, column))
    }

    func optionalInt64(_ statement: OpaquePointer?, _ column: Int32) -> Int64? {
        guard sqlite3_column_type(statement, column) != SQLITE_NULL else { return nil }
        return sqlite3_column_int64(statement, column)
    }

    static func placeholders(_ count: Int) -> String {
        Array(repeating: "?", count: count).joined(separator: ", ")
    }

    func deleteSessionsBeyond(_ count: Int, keeping: Set<String> = []) throws -> Int {
        let kept = keeping.sorted()
        let keepClause = kept.isEmpty ? "" : " AND id NOT IN (\(Self.placeholders(kept.count)))"
        let statement = try prepare("""
        DELETE FROM sessions
        WHERE id NOT IN (
            SELECT id FROM sessions ORDER BY updated_at DESC, rowid DESC LIMIT ?
        )\(keepClause)
        """)
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_int(statement, 1, Int32(max(0, count)))
        for (index, sessionID) in kept.enumerated() {
            bind(sessionID, at: Int32(index + 2), in: statement)
        }
        try step(statement, context: "pruning sessions")
        return Int(sqlite3_changes(handle))
    }

    // MARK: - Private

    private func createSchema() throws {
        try execute("""
        CREATE TABLE IF NOT EXISTS feeds (
            id            TEXT PRIMARY KEY,
            folder        TEXT,
            title         TEXT NOT NULL,
            home_url      TEXT,
            mode          TEXT NOT NULL DEFAULT 'on',
            etag          TEXT,
            last_modified TEXT,
            failures      INTEGER NOT NULL DEFAULT 0,
            next_fetch    REAL NOT NULL DEFAULT 0,
            error         TEXT
        );

        CREATE TABLE IF NOT EXISTS articles (
            article_id     TEXT PRIMARY KEY,
            feed_id        TEXT NOT NULL REFERENCES feeds(id) ON DELETE CASCADE,
            unique_id      TEXT NOT NULL,
            title          TEXT,
            summary        TEXT,
            content_html   TEXT,
            content_text   TEXT,
            url            TEXT,
            image_url      TEXT,
            authors        TEXT,
            attachments    TEXT,
            date_published REAL,
            date_modified  REAL,
            search_rowid   INTEGER
        );

        CREATE TABLE IF NOT EXISTS statuses (
            article_id   TEXT PRIMARY KEY,
            state        TEXT NOT NULL DEFAULT 'unread' CHECK (state IN ('unread', 'read', 'fav')),
            date_arrived REAL NOT NULL
        );

        CREATE INDEX IF NOT EXISTS articles_feed_date
            ON articles (feed_id, date_published, article_id);
        CREATE INDEX IF NOT EXISTS articles_search_rowid
            ON articles (search_rowid);
        CREATE INDEX IF NOT EXISTS statuses_state_arrived
            ON statuses (state, date_arrived DESC);

        CREATE TABLE IF NOT EXISTS suggestions (
            host       TEXT PRIMARY KEY,
            feed_url   TEXT,
            title      TEXT,
            visits     INTEGER NOT NULL,
            score      REAL NOT NULL,
            ignored    INTEGER NOT NULL DEFAULT 0,
            checked_at REAL,
            feed_count INTEGER NOT NULL DEFAULT 0
        );

        CREATE TABLE IF NOT EXISTS read_pages (
            url        TEXT PRIMARY KEY,
            feed_id    TEXT NOT NULL REFERENCES feeds(id) ON DELETE CASCADE,
            article_id TEXT,
            title      TEXT NOT NULL,
            read_at    REAL NOT NULL
        );

        CREATE TABLE IF NOT EXISTS notes (
            id           TEXT PRIMARY KEY,
            folder       TEXT NOT NULL DEFAULT 'Notes',
            title        TEXT,
            body         TEXT NOT NULL DEFAULT '',
            url          TEXT,
            source       TEXT,
            content_html TEXT,
            created_at   REAL NOT NULL,
            modified_at  REAL NOT NULL,
            search_rowid INTEGER
        );

        CREATE INDEX IF NOT EXISTS notes_folder
            ON notes (folder, modified_at);

        CREATE TABLE IF NOT EXISTS pages (
            url      TEXT PRIMARY KEY,
            text     TEXT NOT NULL,
            saved_at REAL NOT NULL
        );

        CREATE TABLE IF NOT EXISTS sessions (
            id         TEXT PRIMARY KEY,
            folder     TEXT NOT NULL,
            agent_id   TEXT NOT NULL DEFAULT 'claude-code',
            resume_id  TEXT,
            state      TEXT NOT NULL DEFAULT 'idle',
            unread     INTEGER NOT NULL DEFAULT 0,
            data       TEXT NOT NULL,
            updated_at REAL NOT NULL
        );

        CREATE INDEX IF NOT EXISTS sessions_folder
            ON sessions (folder, updated_at);

        CREATE VIRTUAL TABLE IF NOT EXISTS search
            USING fts5(title, body, kind, ref_id UNINDEXED);

        CREATE TRIGGER IF NOT EXISTS articles_after_delete AFTER DELETE ON articles BEGIN
            DELETE FROM search WHERE rowid = OLD.search_rowid;
        END;

        CREATE TRIGGER IF NOT EXISTS notes_after_delete AFTER DELETE ON notes BEGIN
            DELETE FROM search WHERE rowid = OLD.search_rowid;
        END;

        CREATE TABLE IF NOT EXISTS meta (
            key   TEXT PRIMARY KEY,
            value TEXT NOT NULL
        );
        """)
    }

    private func migrateSchema() throws {
        let columns = try tableColumns("notes")
        var addedColumn = false
        if !columns.contains("url") {
            try execute("ALTER TABLE notes ADD COLUMN url TEXT")
            addedColumn = true
        }
        if !columns.contains("source") {
            try execute("ALTER TABLE notes ADD COLUMN source TEXT")
            addedColumn = true
        }
        if !columns.contains("content_html") {
            try execute("ALTER TABLE notes ADD COLUMN content_html TEXT")
            addedColumn = true
        }
        try execute("CREATE INDEX IF NOT EXISTS notes_url ON notes (url)")
        try execute("DROP INDEX IF EXISTS statuses_state")

        let suggestionColumns = try tableColumns("suggestions")
        if !suggestionColumns.contains("checked_at") {
            try execute("ALTER TABLE suggestions ADD COLUMN checked_at REAL")
        }
        if !suggestionColumns.contains("feed_count") {
            try execute("ALTER TABLE suggestions ADD COLUMN feed_count INTEGER NOT NULL DEFAULT 0")
        }

        let currentVersion = try metaValue(for: "schema_version").flatMap(Int.init)
        if addedColumn || (currentVersion != nil && currentVersion! < 2) {
            try migrateSavedArticles()
        }
        if let currentVersion, let latest = Int(Self.schemaVersion), currentVersion < latest {
            try setMetaValue(Self.schemaVersion, for: "schema_version")
        }
    }

    /// Moves the articles of the old Saved feed to `notes`.
    private func migrateSavedArticles() throws {
        let now = Date().timeIntervalSince1970
        try transaction {
            let statement = try prepare("""
            SELECT a.article_id,
                   a.title,
                   COALESCE(a.content_text, a.summary, ''),
                   COALESCE(a.url, a.unique_id),
                   a.content_html,
                   COALESCE(s.date_arrived, a.date_published, ?),
                   COALESCE(a.date_modified, a.date_published, s.date_arrived, ?)
            FROM articles a
            LEFT JOIN statuses s ON s.article_id = a.article_id
            WHERE a.feed_id = 'saved'
            """)
            var migrated: [NoteRecord] = []
            do {
                defer { sqlite3_finalize(statement) }
                sqlite3_bind_double(statement, 1, now)
                sqlite3_bind_double(statement, 2, now)
                while true {
                    let code = sqlite3_step(statement)
                    if code == SQLITE_DONE { break }
                    guard code == SQLITE_ROW else { throw failure("migrating saved articles") }
                    migrated.append(NoteRecord(
                        id: text(statement, 0),
                        folder: "Notes",
                        title: optionalText(statement, 1),
                        body: text(statement, 2),
                        url: optionalText(statement, 3),
                        source: nil,
                        contentHTML: optionalText(statement, 4),
                        createdAt: Date(timeIntervalSince1970: sqlite3_column_double(statement, 5)),
                        modifiedAt: Date(timeIntervalSince1970: sqlite3_column_double(statement, 6))
                    ))
                }
            }
            for note in migrated {
                try saveNote(note, indexInSearch: true)
            }
            try execute("""
            DELETE FROM statuses
            WHERE article_id IN (SELECT article_id FROM articles WHERE feed_id = 'saved')
            """)
            try execute("DELETE FROM feeds WHERE id = 'saved'")
        }
    }

    private func tableColumns(_ table: String) throws -> Set<String> {
        let statement = try prepare("PRAGMA table_info(\(table))")
        defer { sqlite3_finalize(statement) }
        var names: Set<String> = []
        while true {
            let code = sqlite3_step(statement)
            if code == SQLITE_DONE { return names }
            guard code == SQLITE_ROW else { throw failure("reading columns of \(table)") }
            names.insert(text(statement, 1))
        }
    }

    private func seedDefaults() throws {
        let metaStatement = try prepare("""
        INSERT OR IGNORE INTO meta (key, value) VALUES ('schema_version', ?)
        """)
        defer { sqlite3_finalize(metaStatement) }
        bind(Self.schemaVersion, at: 1, in: metaStatement)
        try step(metaStatement, context: "seeding schema_version")
    }

    private func currentSearchRowID(table: String, idColumn: String, id: String) throws -> Int64? {
        let statement = try prepare("SELECT search_rowid FROM \(table) WHERE \(idColumn) = ?")
        defer { sqlite3_finalize(statement) }
        bind(id, at: 1, in: statement)
        guard sqlite3_step(statement) == SQLITE_ROW else { return nil }
        return optionalInt64(statement, 0)
    }

    private func replaceSearchRow(
        existingRowID: Int64?,
        title: String,
        body: String,
        kind: SearchKind,
        refID: String
    ) throws -> Int64 {
        if let existingRowID {
            let deleteStatement = try prepare("DELETE FROM search WHERE rowid = ?")
            defer { sqlite3_finalize(deleteStatement) }
            sqlite3_bind_int64(deleteStatement, 1, existingRowID)
            try step(deleteStatement, context: "deleting old search entry")
        }
        let insertStatement = try prepare("INSERT INTO search (title, body, kind, ref_id) VALUES (?, ?, ?, ?)")
        defer { sqlite3_finalize(insertStatement) }
        bind(title, at: 1, in: insertStatement)
        bind(body, at: 2, in: insertStatement)
        bind(kind.rawValue, at: 3, in: insertStatement)
        bind(refID, at: 4, in: insertStatement)
        try step(insertStatement, context: "inserting search entry")
        return sqlite3_last_insert_rowid(handle)
    }
}
