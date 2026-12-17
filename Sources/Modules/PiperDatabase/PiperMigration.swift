import CSQLite
import Foundation

/// One-shot, non-destructive migrator from legacy `notes.sqlite` and `Feeds.sqlite`
/// into a single `piper.sqlite` database.
public enum PiperMigration {

    public static let migratedAtKey = "migrated_at"

    /// Summary of rows imported by `migrateIfNeeded(to:notesURL:feedsURL:)`.
    public struct Report: Equatable, Sendable {
        public var didMigrate: Bool
        public var feeds: Int
        public var articles: Int
        public var suggestions: Int
        public var notes: Int
        public var savedLinks: Int
        public var pages: Int
        public var sessions: Int

        public init(
            didMigrate: Bool = false,
            feeds: Int = 0,
            articles: Int = 0,
            suggestions: Int = 0,
            notes: Int = 0,
            savedLinks: Int = 0,
            pages: Int = 0,
            sessions: Int = 0
        ) {
            self.didMigrate = didMigrate
            self.feeds = feeds
            self.articles = articles
            self.suggestions = suggestions
            self.notes = notes
            self.savedLinks = savedLinks
            self.pages = pages
            self.sessions = sessions
        }
    }

    /// Migrates legacy `notes.sqlite` and `Feeds.sqlite` into `destinationURL` when
    /// `destinationURL` does not yet exist (or lacks `meta['migrated_at']`) and at
    /// least one legacy database exists.
    ///
    /// Legacy files are opened read-only and never modified. When `destinationURL`
    /// does not exist, migration writes to a temporary sibling file and moves it into
    /// place atomically after committing. When `destinationURL` already exists,
    /// migration runs inside a single transaction.
    @discardableResult
    public static func migrateIfNeeded(
        to destinationURL: URL,
        notesURL: URL,
        feedsURL: URL
    ) throws -> Report {
        let fileManager = FileManager.default
        let hasNotes = fileManager.fileExists(atPath: notesURL.path)
        let hasFeeds = fileManager.fileExists(atPath: feedsURL.path)
        guard hasNotes || hasFeeds else { return Report() }

        let destinationExists = fileManager.fileExists(atPath: destinationURL.path)
        if destinationExists {
            let database = try PiperDatabase(url: destinationURL)
            if try database.metaValue(for: migratedAtKey) != nil {
                return Report()
            }
            return try runMigration(
                into: database,
                notesURL: hasNotes ? notesURL : nil,
                feedsURL: hasFeeds ? feedsURL : nil
            )
        }

        let directory = destinationURL.deletingLastPathComponent()
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        let tempURL = directory.appendingPathComponent(".piper-migrate-\(UUID().uuidString).sqlite")
        defer { removeSQLiteFiles(at: tempURL) }

        let tempDatabase = try PiperDatabase(url: tempURL)
        let report = try runMigration(
            into: tempDatabase,
            notesURL: hasNotes ? notesURL : nil,
            feedsURL: hasFeeds ? feedsURL : nil
        )
        try tempDatabase.checkpointAndTruncateWAL()
        tempDatabase.close()
        removeSidecarFiles(at: tempURL)
        try fileManager.moveItem(at: tempURL, to: destinationURL)
        return report
    }
}

// MARK: - Private

private extension PiperMigration {

    static func runMigration(
        into database: PiperDatabase,
        notesURL: URL?,
        feedsURL: URL?
    ) throws -> Report {
        var report = Report(didMigrate: true)
        try database.transaction {
            if let feedsURL {
                try migrateFeeds(from: feedsURL, into: database, report: &report)
            }
            if let notesURL {
                try migrateNotesDatabase(from: notesURL, into: database, report: &report)
            }
            try database.setMetaValue(String(Date().timeIntervalSince1970), for: migratedAtKey)
        }
        return report
    }

    static func migrateFeeds(from url: URL, into database: PiperDatabase, report: inout Report) throws {
        let reader = try LegacySQLiteReader(url: url)

        if try reader.hasTable("feeds") {
            let columns = try reader.columns(of: "feeds")
            let modeExpression = columns.contains("mode") ? "mode" : "'on'"
            let sql = """
            SELECT id, title, home, etag, last_modified, failures, next_fetch, error, \(modeExpression)
            FROM feeds
            """
            try reader.query(sql) { statement in
                let feedID = reader.text(statement, 0)
                if feedID == PiperDatabase.savedFeedID { return }
                let feed = FeedRecord(
                    id: feedID,
                    folder: nil,
                    title: reader.text(statement, 1),
                    homeURL: reader.optionalText(statement, 2),
                    mode: FeedMode(rawValue: reader.text(statement, 8)) ?? .on,
                    etag: reader.optionalText(statement, 3),
                    lastModified: reader.optionalText(statement, 4),
                    failures: Int(sqlite3_column_int(statement, 5)),
                    nextFetch: Date(timeIntervalSince1970: sqlite3_column_double(statement, 6)),
                    error: reader.optionalText(statement, 7)
                )
                try database.saveFeed(feed)
                report.feeds += 1
            }
        }

        if try reader.hasTable("articles") {
            let sql = """
            SELECT id, feed_id, url, title, summary, published, arrived, read
            FROM articles
            """
            try reader.query(sql) { statement in
                let articleID = reader.text(statement, 0)
                let arrived = Date(timeIntervalSince1970: sqlite3_column_double(statement, 6))
                let isRead = sqlite3_column_int(statement, 7) == 1
                let article = ArticleRecord(
                    articleID: articleID,
                    feedID: reader.text(statement, 1),
                    uniqueID: articleID,
                    title: reader.optionalText(statement, 3),
                    summary: reader.optionalText(statement, 4),
                    url: reader.optionalText(statement, 2),
                    datePublished: reader.optionalDate(statement, 5)
                )
                try database.saveArticle(
                    article,
                    initialState: isRead ? .read : .unread,
                    dateArrived: arrived,
                    indexInSearch: true
                )
                report.articles += 1
            }
        }

        if try reader.hasTable("suggestions") {
            let sql = "SELECT host, feed_url, title, visits, score, ignored FROM suggestions"
            try reader.query(sql) { statement in
                let suggestion = SuggestionRecord(
                    host: reader.text(statement, 0),
                    feedURL: reader.optionalText(statement, 1),
                    title: reader.optionalText(statement, 2),
                    visits: Int(sqlite3_column_int(statement, 3)),
                    score: sqlite3_column_double(statement, 4),
                    ignored: sqlite3_column_int(statement, 5) == 1
                )
                try database.saveSuggestion(suggestion)
                report.suggestions += 1
            }
        }
    }

    static func migrateNotesDatabase(from url: URL, into database: PiperDatabase, report: inout Report) throws {
        let reader = try LegacySQLiteReader(url: url)

        if try reader.hasTable("state") {
            var stateData: Data?
            try reader.query("SELECT data FROM state WHERE id = 1") { statement in
                stateData = reader.optionalBlob(statement, 0)
            }
            if let stateData {
                let savedState = try JSONDecoder().decode(LegacySavedState.self, from: stateData)
                for note in savedState.notes {
                    if note.parent != nil { continue }
                    if let linkURL = linkCaptureURL(for: note) {
                        let title = note.reading?.title ?? note.sources.first.flatMap { source in
                            let trimmed = source.trimmingCharacters(in: .whitespacesAndNewlines)
                            return trimmed.isEmpty || isSingleWebURL(trimmed) ? nil : trimmed
                        }
                        let state: ArticleState
                        if note.tags.contains("kept") && !note.isDone {
                            state = .fav
                        } else {
                            state = note.isDone ? .read : .unread
                        }
                        let article = ArticleRecord(
                            articleID: note.id.uuidString,
                            feedID: PiperDatabase.savedFeedID,
                            uniqueID: linkURL,
                            title: title,
                            url: linkURL,
                            datePublished: note.createdAt,
                            dateModified: note.modifiedAt
                        )
                        try database.saveArticle(
                            article,
                            initialState: state,
                            dateArrived: note.createdAt,
                            indexInSearch: true
                        )
                        report.savedLinks += 1
                    } else {
                        let folder = note.section.isEmpty ? "Notes" : note.section
                        let record = NoteRecord(
                            id: note.id.uuidString,
                            folder: folder,
                            title: nil,
                            body: note.text,
                            createdAt: note.createdAt,
                            modifiedAt: note.modifiedAt
                        )
                        try database.saveNote(record, indexInSearch: true)
                        report.notes += 1
                    }
                }
            }
        }

        if try reader.hasTable("pages") {
            try reader.query("SELECT url, text, saved_at FROM pages") { statement in
                let page = PageRecord(
                    url: reader.text(statement, 0),
                    text: reader.text(statement, 1),
                    savedAt: Date(timeIntervalSince1970: sqlite3_column_double(statement, 2))
                )
                try database.savePage(page)
                report.pages += 1
            }
        }

        if try reader.hasTable("sessions") {
            let decoder = JSONDecoder()
            try reader.query("SELECT id, folder, updated_at, data FROM sessions") { statement in
                guard let blob = reader.optionalBlob(statement, 3) else { return }
                let header = try? decoder.decode(LegacySessionHeader.self, from: blob)
                if header?.purpose == "margin" { return }
                let json = String(decoding: blob, as: UTF8.self)
                let session = SessionRecord(
                    id: reader.text(statement, 0),
                    folder: reader.text(statement, 1),
                    agentID: header?.agentID ?? "claude-code",
                    resumeID: header?.resumeToken,
                    state: header?.state ?? "idle",
                    unread: header?.unread ?? false,
                    data: json,
                    updatedAt: Date(timeIntervalSince1970: sqlite3_column_double(statement, 2))
                )
                try database.saveSession(session)
                report.sessions += 1
            }
        }
    }

    static func linkCaptureURL(for note: LegacyNote) -> String? {
        guard !note.sourceURLs.isEmpty else { return nil }
        let trimmed = note.text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return note.sourceURLs.first
        }
        if isSingleWebURL(trimmed) || note.sourceURLs.contains(trimmed) {
            return trimmed
        }
        return nil
    }

    static func isSingleWebURL(_ value: String) -> Bool {
        guard !value.isEmpty, !value.contains(where: \.isWhitespace) else { return false }
        guard let url = URL(string: value), let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = url.host, !host.isEmpty else { return false }
        return true
    }

    static func removeSidecarFiles(at url: URL) {
        let fileManager = FileManager.default
        for suffix in ["-wal", "-shm"] {
            let path = url.path + suffix
            if fileManager.fileExists(atPath: path) {
                try? fileManager.removeItem(atPath: path)
            }
        }
    }

    static func removeSQLiteFiles(at url: URL) {
        let fileManager = FileManager.default
        if fileManager.fileExists(atPath: url.path) {
            try? fileManager.removeItem(at: url)
        }
        removeSidecarFiles(at: url)
    }
}

// MARK: - Legacy Decodables

private struct LegacySavedState: Decodable {
    let notes: [LegacyNote]
}

private struct LegacyReading: Decodable {
    let title: String?
}

private struct LegacyNote: Decodable {
    let id: UUID
    let text: String
    let section: String
    let sources: [String]
    let sourceURLs: [String]
    let isDone: Bool
    let createdAt: Date
    let modifiedAt: Date
    let parent: UUID?
    let tags: [String]
    let reading: LegacyReading?

    private enum CodingKeys: String, CodingKey {
        case id, text, section, sources, sourceURLs, isDone, createdAt, modifiedAt, parent, tags, reading
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        text = try container.decode(String.self, forKey: .text)
        section = try container.decode(String.self, forKey: .section)
        sources = try container.decodeIfPresent([String].self, forKey: .sources) ?? []
        sourceURLs = try container.decodeIfPresent([String].self, forKey: .sourceURLs) ?? []
        isDone = try container.decodeIfPresent(Bool.self, forKey: .isDone) ?? false
        createdAt = try container.decode(Date.self, forKey: .createdAt)
        modifiedAt = try container.decode(Date.self, forKey: .modifiedAt)
        parent = try container.decodeIfPresent(UUID.self, forKey: .parent)
        tags = try container.decodeIfPresent([String].self, forKey: .tags) ?? []
        reading = try container.decodeIfPresent(LegacyReading.self, forKey: .reading)
    }
}

private struct LegacySessionHeader: Decodable {
    let agentID: String?
    let purpose: String?
    let resumeToken: String?
    let state: String?
    let unread: Bool?

    private enum CodingKeys: String, CodingKey {
        case agentID, purpose, state, unread
        case resumeToken = "claudeSessionID"
    }
}

// MARK: - Read-Only SQLite Helper

private final class LegacySQLiteReader {
    private var handle: OpaquePointer?

    init(url: URL) throws {
        guard sqlite3_open_v2(url.path, &handle, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else {
            let message = handle.map { String(cString: sqlite3_errmsg($0)) } ?? "Unknown SQLite error."
            if let handle { sqlite3_close(handle) }
            self.handle = nil
            throw PiperDatabaseError("Cannot open legacy database \(url.lastPathComponent): \(message)")
        }
        sqlite3_busy_timeout(handle, PiperDatabase.defaultBusyTimeoutMS)
    }

    deinit {
        if let handle { sqlite3_close(handle) }
    }

    func hasTable(_ name: String) throws -> Bool {
        var found = false
        try query("SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = '\(name)' LIMIT 1") { _ in
            found = true
        }
        return found
    }

    func columns(of table: String) throws -> Set<String> {
        var names: Set<String> = []
        try query("PRAGMA table_info(\(table))") { statement in
            names.insert(text(statement, 1))
        }
        return names
    }

    func query(_ sql: String, row: (OpaquePointer?) throws -> Void) throws {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK else {
            throw PiperDatabaseError("Cannot read legacy database: \(String(cString: sqlite3_errmsg(handle)))")
        }
        defer { sqlite3_finalize(statement) }
        while true {
            let code = sqlite3_step(statement)
            if code == SQLITE_DONE { return }
            guard code == SQLITE_ROW else {
                throw PiperDatabaseError("Cannot read legacy database: \(String(cString: sqlite3_errmsg(handle)))")
            }
            try row(statement)
        }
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

    func optionalBlob(_ statement: OpaquePointer?, _ column: Int32) -> Data? {
        guard sqlite3_column_type(statement, column) != SQLITE_NULL else { return nil }
        guard let bytes = sqlite3_column_blob(statement, column) else { return Data() }
        return Data(bytes: bytes, count: Int(sqlite3_column_bytes(statement, column)))
    }

    func optionalDate(_ statement: OpaquePointer?, _ column: Int32) -> Date? {
        guard sqlite3_column_type(statement, column) != SQLITE_NULL else { return nil }
        return Date(timeIntervalSince1970: sqlite3_column_double(statement, column))
    }
}
