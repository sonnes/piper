import CSQLite
import Foundation

// MARK: - Feeds

public extension PiperDatabase {

    func feeds() throws -> [FeedRecord] {
        let statement = try prepare("""
        SELECT id, folder, title, home_url, mode, etag, last_modified, failures, next_fetch, error
        FROM feeds
        ORDER BY title COLLATE NOCASE
        """)
        defer { sqlite3_finalize(statement) }
        var result: [FeedRecord] = []
        while true {
            let code = sqlite3_step(statement)
            if code == SQLITE_DONE { return result }
            guard code == SQLITE_ROW else { throw failure("reading feeds") }
            result.append(feedRow(statement))
        }
    }

    func feed(id: String) throws -> FeedRecord? {
        let statement = try prepare("""
        SELECT id, folder, title, home_url, mode, etag, last_modified, failures, next_fetch, error
        FROM feeds
        WHERE id = ?
        """)
        defer { sqlite3_finalize(statement) }
        bind(id, at: 1, in: statement)
        let code = sqlite3_step(statement)
        if code == SQLITE_DONE { return nil }
        guard code == SQLITE_ROW else { throw failure("reading feed") }
        return feedRow(statement)
    }

    func saveFeed(_ feed: FeedRecord) throws {
        let statement = try prepare("""
        INSERT INTO feeds (id, folder, title, home_url, mode, etag, last_modified, failures, next_fetch, error)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        ON CONFLICT(id) DO UPDATE SET
            folder = excluded.folder,
            title = excluded.title,
            home_url = excluded.home_url,
            mode = excluded.mode,
            etag = excluded.etag,
            last_modified = excluded.last_modified,
            failures = excluded.failures,
            next_fetch = excluded.next_fetch,
            error = excluded.error
        """)
        defer { sqlite3_finalize(statement) }
        bind(feed.id, at: 1, in: statement)
        bind(feed.folder, at: 2, in: statement)
        bind(feed.title, at: 3, in: statement)
        bind(feed.homeURL, at: 4, in: statement)
        bind(feed.mode.rawValue, at: 5, in: statement)
        bind(feed.etag, at: 6, in: statement)
        bind(feed.lastModified, at: 7, in: statement)
        sqlite3_bind_int(statement, 8, Int32(feed.failures))
        sqlite3_bind_double(statement, 9, feed.nextFetch.timeIntervalSince1970)
        bind(feed.error, at: 10, in: statement)
        try step(statement, context: "saving feed")
    }

    func deleteFeed(id: String) throws {
        try run("DELETE FROM feeds WHERE id = ?", id, context: "deleting feed")
    }

    /// Saves a feed whose mode changes to or from `suggested`, and adds its articles
    /// to search or removes them. Only the articles of a subscription are in search.
    /// The caller opens the transaction.
    func saveFeedUpdatingSearch(_ feed: FeedRecord) throws {
        try saveFeed(feed)
        if feed.mode == .suggested {
            try removeArticlesFromSearch(feedID: feed.id)
        } else {
            try indexArticles(feedID: feed.id)
        }
    }

    /// Deletes a suggested feed and its articles. A subscription stays, and so does a feed with a favorite article.
    func deleteSuggestedFeed(id: String) throws {
        try run("""
        DELETE FROM feeds
        WHERE id = ? AND mode = 'suggested' AND NOT EXISTS (
            SELECT 1 FROM articles a
            JOIN statuses s ON s.article_id = a.article_id
            WHERE a.feed_id = feeds.id AND s.state = 'fav'
        )
        """, id, context: "deleting suggested feed")
    }
}

// MARK: - Articles

public extension PiperDatabase {

    /// Upserts one article and inserts a default `statuses` row only if none exists.
    /// An existing `statuses.state` (`unread`, `read`, or `fav`) is never overwritten.
    func saveArticle(
        _ article: ArticleRecord,
        initialState: ArticleState = .unread,
        dateArrived: Date = Date(),
        indexInSearch: Bool = true
    ) throws {
        try upsertArticleRow(article)
        try ensureStatus(articleID: article.articleID, initialState: initialState, dateArrived: dateArrived)
        if indexInSearch {
            try indexArticle(article)
        }
    }

    /// Upserts a batch of articles inside one transaction without overwriting existing statuses.
    func saveArticles(
        _ articles: [ArticleRecord],
        initialState: ArticleState = .unread,
        dateArrived: Date = Date(),
        indexInSearch: Bool = true
    ) throws {
        guard !articles.isEmpty else { return }
        try transaction {
            for article in articles {
                try saveArticle(
                    article,
                    initialState: initialState,
                    dateArrived: dateArrived,
                    indexInSearch: indexInSearch
                )
            }
        }
    }

    func article(id: String) throws -> ArticleRecord? {
        let statement = try prepare("""
        SELECT article_id, feed_id, unique_id, title, summary, content_html, content_text,
               url, image_url, authors, attachments, date_published, date_modified, search_rowid
        FROM articles
        WHERE article_id = ?
        """)
        defer { sqlite3_finalize(statement) }
        bind(id, at: 1, in: statement)
        let code = sqlite3_step(statement)
        if code == SQLITE_DONE { return nil }
        guard code == SQLITE_ROW else { throw failure("reading article") }
        return articleRow(statement)
    }

    func articles(feedID: String, limit: Int? = nil) throws -> [ArticleRecord] {
        let limitClause = limit.map { " LIMIT \(max(0, $0))" } ?? ""
        let statement = try prepare("""
        SELECT a.article_id, a.feed_id, a.unique_id, a.title, a.summary, a.content_html, a.content_text,
               a.url, a.image_url, a.authors, a.attachments, a.date_published, a.date_modified, a.search_rowid
        FROM articles a
        LEFT JOIN statuses s ON s.article_id = a.article_id
        WHERE a.feed_id = ?
        ORDER BY COALESCE(a.date_published, s.date_arrived, 0) DESC, a.article_id\(limitClause)
        """)
        defer { sqlite3_finalize(statement) }
        bind(feedID, at: 1, in: statement)
        return try readArticles(statement)
    }

    func articles(state: ArticleState, limit: Int? = nil) throws -> [ArticleRecord] {
        let limitClause = limit.map { " LIMIT \(max(0, $0))" } ?? ""
        let statement = try prepare("""
        SELECT a.article_id, a.feed_id, a.unique_id, a.title, a.summary, a.content_html, a.content_text,
               a.url, a.image_url, a.authors, a.attachments, a.date_published, a.date_modified, a.search_rowid
        FROM articles a
        JOIN statuses s ON s.article_id = a.article_id
        WHERE s.state = ?
        ORDER BY COALESCE(a.date_published, s.date_arrived) DESC, a.article_id\(limitClause)
        """)
        defer { sqlite3_finalize(statement) }
        bind(state.rawValue, at: 1, in: statement)
        return try readArticles(statement)
    }

    func deleteArticle(id: String) throws {
        try run("DELETE FROM articles WHERE article_id = ?", id, context: "deleting article")
    }

    func deleteArticles(ids: [String]) throws {
        guard !ids.isEmpty else { return }
        try transaction {
            for id in ids {
                try deleteArticle(id: id)
            }
        }
    }

    /// Upserts a batch of articles inside one transaction without overwriting existing statuses.
    /// An article that matches its stored row keeps the row and its search entry as they are.
    /// Returns the number of articles that were not already in `articles`.
    @discardableResult
    func insertOrUpdateArticles(
        _ articles: [ArticleRecord],
        initialState: ArticleState = .unread,
        dateArrived: Date = Date(),
        indexInSearch: Bool = true
    ) throws -> Int {
        guard !articles.isEmpty else { return 0 }
        return try transaction {
            let lookup = try prepare("SELECT \(Self.articleColumns) FROM articles a WHERE a.article_id = ?")
            defer { sqlite3_finalize(lookup) }
            let upsert = try prepare(Self.upsertArticleSQL)
            defer { sqlite3_finalize(upsert) }
            let status = try prepare(Self.ensureStatusSQL)
            defer { sqlite3_finalize(status) }
            var added = 0
            for article in articles {
                let stored = try storedArticle(article.articleID, with: lookup)
                if stored == nil { added += 1 }
                let changed = stored.map { !Self.sameContent($0, article) } ?? true
                if changed {
                    sqlite3_reset(upsert)
                    bindArticle(article, to: upsert)
                    try step(upsert, context: "saving article")
                }
                sqlite3_reset(status)
                bindStatus(article.articleID, state: initialState, dateArrived: dateArrived, to: status)
                try step(status, context: "inserting default status")
                if changed && indexInSearch {
                    try indexArticle(article)
                }
            }
            return added
        }
    }

    func articleWithStatus(id: String) throws -> ArticleWithStatus? {
        let statement = try prepare("""
        SELECT a.article_id, a.feed_id, a.unique_id, a.title, a.summary, a.content_html, a.content_text,
               a.url, a.image_url, a.authors, a.attachments, a.date_published, a.date_modified, a.search_rowid,
               COALESCE(s.state, 'unread'), COALESCE(s.date_arrived, a.date_published, 0)
        FROM articles a
        LEFT JOIN statuses s ON s.article_id = a.article_id
        WHERE a.article_id = ?
        """)
        defer { sqlite3_finalize(statement) }
        bind(id, at: 1, in: statement)
        let code = sqlite3_step(statement)
        if code == SQLITE_DONE { return nil }
        guard code == SQLITE_ROW else { throw failure("reading article with status") }
        return try articleWithStatusRow(statement)
    }

    func articleWithStatus(feedID: String, uniqueID: String) throws -> ArticleWithStatus? {
        let statement = try prepare("""
        SELECT a.article_id, a.feed_id, a.unique_id, a.title, a.summary, a.content_html, a.content_text,
               a.url, a.image_url, a.authors, a.attachments, a.date_published, a.date_modified, a.search_rowid,
               COALESCE(s.state, 'unread'), COALESCE(s.date_arrived, a.date_published, 0)
        FROM articles a
        LEFT JOIN statuses s ON s.article_id = a.article_id
        WHERE a.feed_id = ? AND a.unique_id = ?
        LIMIT 1
        """)
        defer { sqlite3_finalize(statement) }
        bind(feedID, at: 1, in: statement)
        bind(uniqueID, at: 2, in: statement)
        let code = sqlite3_step(statement)
        if code == SQLITE_DONE { return nil }
        guard code == SQLITE_ROW else { throw failure("reading article by unique_id") }
        return try articleWithStatusRow(statement)
    }

    /// Reads articles joined with their status rows, newest first, preserving insertion order on ties.
    func articlesWithStatus(
        feedID: String? = nil,
        state: ArticleState? = nil,
        excludingFeedID: String? = nil,
        keeping: Set<String> = [],
        limit: Int? = nil
    ) throws -> [ArticleWithStatus] {
        try articleRows(
            columns: Self.articleColumns, feedID: feedID, state: state,
            excludingFeedID: excludingFeedID, keeping: keeping, limit: limit
        )
    }

    /// Reads the rows of an article list: the same rows as `articlesWithStatus`, without
    /// `summary`, `content_html`, `content_text`, `authors`, and `attachments`.
    func articleListWithStatus(
        feedID: String? = nil,
        state: ArticleState? = nil,
        keeping: Set<String> = [],
        limit: Int? = nil
    ) throws -> [ArticleWithStatus] {
        try articleRows(
            columns: Self.articleListColumns, feedID: feedID, state: state,
            excludingFeedID: nil, keeping: keeping, limit: limit
        )
    }

    /// Reads the list rows of the unread articles, and of the articles of `keeping`, of the
    /// suggested feeds from `date` or later, newest first.
    func suggestedArticleList(since date: Date, keeping: Set<String> = []) throws -> [ArticleWithStatus] {
        let keptClause = keeping.isEmpty ? "" : " OR s.article_id IN (\(Self.placeholders(keeping.count)))"
        let statement = try prepare("""
        SELECT \(Self.articleListColumns), s.state, s.date_arrived
        FROM feeds f
        JOIN articles a ON a.feed_id = f.id
        JOIN statuses s ON s.article_id = a.article_id
        WHERE f.mode = 'suggested'
          AND COALESCE(a.date_published, s.date_arrived) >= ?
          AND (s.state = 'unread'\(keptClause))
        ORDER BY COALESCE(a.date_published, s.date_arrived) DESC, a.rowid
        """)
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_double(statement, 1, date.timeIntervalSince1970)
        for (index, id) in keeping.sorted().enumerated() { bind(id, at: Int32(index + 2), in: statement) }
        var result: [ArticleWithStatus] = []
        while true {
            let code = sqlite3_step(statement)
            if code == SQLITE_DONE { return result }
            guard code == SQLITE_ROW else { throw failure("reading suggested articles") }
            result.append(try articleWithStatusRow(statement))
        }
    }

    /// The state of each read page whose article is still in its feed, by article ID.
    func readPageArticleStates() throws -> [String: ArticleState] {
        let statement = try prepare("""
        SELECT a.article_id, s.state
        FROM read_pages r
        JOIN articles a ON a.article_id = r.article_id
        JOIN statuses s ON s.article_id = a.article_id
        """)
        defer { sqlite3_finalize(statement) }
        var result: [String: ArticleState] = [:]
        while true {
            let code = sqlite3_step(statement)
            if code == SQLITE_DONE { return result }
            guard code == SQLITE_ROW else { throw failure("reading the states of read pages") }
            result[text(statement, 0)] = ArticleState(rawValue: text(statement, 1))
        }
    }

    /// The count of articles that Today lists: unread articles, and the articles of `keeping`,
    /// of feeds in mode `on`, from `date` or later, without the articles of `excluding`.
    func todayUnreadCount(since date: Date, keeping: Set<String> = [], excluding: Set<String> = []) throws -> Int {
        let keptClause = keeping.isEmpty ? "" : " OR s.article_id IN (\(Self.placeholders(keeping.count)))"
        let excludedClause = excluding.isEmpty ? "" : " AND s.article_id NOT IN (\(Self.placeholders(excluding.count)))"
        let statement = try prepare("""
        SELECT COUNT(*)
        FROM statuses s
        JOIN articles a ON a.article_id = s.article_id
        JOIN feeds f ON f.id = a.feed_id
        WHERE (s.state = 'unread'\(keptClause))
          AND f.mode = 'on'
          AND COALESCE(a.date_published, s.date_arrived) >= ?\(excludedClause)
        """)
        defer { sqlite3_finalize(statement) }
        var index: Int32 = 1
        for id in keeping.sorted() {
            bind(id, at: index, in: statement)
            index += 1
        }
        sqlite3_bind_double(statement, index, date.timeIntervalSince1970)
        for id in excluding.sorted() {
            index += 1
            bind(id, at: index, in: statement)
        }
        guard sqlite3_step(statement) == SQLITE_ROW else { throw failure("reading Today unread count") }
        return Int(sqlite3_column_int(statement, 0))
    }

    /// The address of each article that has one.
    func articleLinks() throws -> [ArticleLink] {
        let statement = try prepare("SELECT article_id, feed_id, url FROM articles WHERE url IS NOT NULL ORDER BY rowid")
        defer { sqlite3_finalize(statement) }
        var links: [ArticleLink] = []
        while true {
            let code = sqlite3_step(statement)
            if code == SQLITE_DONE { return links }
            guard code == SQLITE_ROW else { throw failure("reading article links") }
            links.append(ArticleLink(articleID: text(statement, 0), feedID: text(statement, 1), url: text(statement, 2)))
        }
    }

    func articleCounts(since date: Date) throws -> [String: Int] {
        let statement = try prepare("""
        SELECT a.feed_id, COUNT(*)
        FROM articles a
        LEFT JOIN statuses s ON s.article_id = a.article_id
        WHERE COALESCE(a.date_published, s.date_arrived, 0) >= ?
        GROUP BY a.feed_id
        """)
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_double(statement, 1, date.timeIntervalSince1970)
        var counts: [String: Int] = [:]
        while true {
            let code = sqlite3_step(statement)
            if code == SQLITE_DONE { return counts }
            guard code == SQLITE_ROW else { throw failure("reading article counts") }
            counts[text(statement, 0)] = Int(sqlite3_column_int(statement, 1))
        }
    }
}

// MARK: - Statuses

public extension PiperDatabase {

    func status(articleID: String) throws -> ArticleStatus? {
        let statement = try prepare("SELECT article_id, state, date_arrived FROM statuses WHERE article_id = ?")
        defer { sqlite3_finalize(statement) }
        bind(articleID, at: 1, in: statement)
        let code = sqlite3_step(statement)
        if code == SQLITE_DONE { return nil }
        guard code == SQLITE_ROW else { throw failure("reading status") }
        return try statusRow(statement)
    }

    func statuses(state: ArticleState? = nil) throws -> [ArticleStatus] {
        let sql: String
        if state != nil {
            sql = "SELECT article_id, state, date_arrived FROM statuses WHERE state = ? ORDER BY date_arrived DESC"
        } else {
            sql = "SELECT article_id, state, date_arrived FROM statuses ORDER BY date_arrived DESC"
        }
        let statement = try prepare(sql)
        defer { sqlite3_finalize(statement) }
        if let state { bind(state.rawValue, at: 1, in: statement) }
        var result: [ArticleStatus] = []
        while true {
            let code = sqlite3_step(statement)
            if code == SQLITE_DONE { return result }
            guard code == SQLITE_ROW else { throw failure("reading statuses") }
            result.append(try statusRow(statement))
        }
    }

    func setStatus(_ state: ArticleState, for articleID: String, dateArrived: Date = Date()) throws {
        let statement = try prepare("""
        INSERT INTO statuses (article_id, state, date_arrived)
        VALUES (?, ?, ?)
        ON CONFLICT(article_id) DO UPDATE SET state = excluded.state
        """)
        defer { sqlite3_finalize(statement) }
        bind(articleID, at: 1, in: statement)
        bind(state.rawValue, at: 2, in: statement)
        sqlite3_bind_double(statement, 3, dateArrived.timeIntervalSince1970)
        try step(statement, context: "saving status")
    }

    func setStatus(_ state: ArticleState, forArticleIDs articleIDs: [String], dateArrived: Date = Date()) throws {
        guard !articleIDs.isEmpty else { return }
        try transaction {
            for articleID in articleIDs {
                try setStatus(state, for: articleID, dateArrived: dateArrived)
            }
        }
    }

    func unreadCounts() throws -> [String: Int] {
        let statement = try prepare("""
        SELECT a.feed_id, COUNT(*)
        FROM articles a
        JOIN statuses s ON s.article_id = a.article_id
        WHERE s.state = 'unread'
        GROUP BY a.feed_id
        """)
        defer { sqlite3_finalize(statement) }
        var counts: [String: Int] = [:]
        while true {
            let code = sqlite3_step(statement)
            if code == SQLITE_DONE { return counts }
            guard code == SQLITE_ROW else { throw failure("reading unread counts") }
            counts[text(statement, 0)] = Int(sqlite3_column_int(statement, 1))
        }
    }
}

// MARK: - Suggestions

public extension PiperDatabase {

    func suggestions() throws -> [SuggestionRecord] {
        let statement = try prepare("""
        SELECT host, feed_url, title, visits, score, ignored, checked_at, feed_count
        FROM suggestions
        ORDER BY score DESC, host
        """)
        defer { sqlite3_finalize(statement) }
        var result: [SuggestionRecord] = []
        while true {
            let code = sqlite3_step(statement)
            if code == SQLITE_DONE { return result }
            guard code == SQLITE_ROW else { throw failure("reading suggestions") }
            result.append(SuggestionRecord(
                host: text(statement, 0),
                feedURL: optionalText(statement, 1),
                title: optionalText(statement, 2),
                visits: Int(sqlite3_column_int(statement, 3)),
                score: sqlite3_column_double(statement, 4),
                ignored: sqlite3_column_int(statement, 5) == 1,
                checkedAt: optionalDate(statement, 6),
                feedCount: Int(sqlite3_column_int(statement, 7))
            ))
        }
    }

    func saveSuggestion(_ suggestion: SuggestionRecord) throws {
        let statement = try prepare("""
        INSERT INTO suggestions (host, feed_url, title, visits, score, ignored, checked_at, feed_count)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?)
        ON CONFLICT(host) DO UPDATE SET
            feed_url = excluded.feed_url,
            title = excluded.title,
            visits = excluded.visits,
            score = excluded.score,
            ignored = excluded.ignored,
            checked_at = excluded.checked_at,
            feed_count = excluded.feed_count
        """)
        defer { sqlite3_finalize(statement) }
        bind(suggestion.host, at: 1, in: statement)
        bind(suggestion.feedURL, at: 2, in: statement)
        bind(suggestion.title, at: 3, in: statement)
        sqlite3_bind_int(statement, 4, Int32(suggestion.visits))
        sqlite3_bind_double(statement, 5, suggestion.score)
        sqlite3_bind_int(statement, 6, suggestion.ignored ? 1 : 0)
        bind(suggestion.checkedAt, at: 7, in: statement)
        sqlite3_bind_int(statement, 8, Int32(suggestion.feedCount))
        try step(statement, context: "saving suggestion")
    }

    /// Replaces non-ignored suggestions while keeping ignored hosts ignored. The caller opens the transaction.
    func replaceSuggestions(_ suggestions: [SuggestionRecord]) throws {
        try execute("DELETE FROM suggestions WHERE ignored = 0")
        let statement = try prepare("""
        INSERT OR IGNORE INTO suggestions (host, feed_url, title, visits, score, ignored, checked_at, feed_count)
        VALUES (?, ?, ?, ?, ?, 0, ?, ?)
        """)
        defer { sqlite3_finalize(statement) }
        for suggestion in suggestions {
            sqlite3_reset(statement)
            bind(suggestion.host, at: 1, in: statement)
            bind(suggestion.feedURL, at: 2, in: statement)
            bind(suggestion.title, at: 3, in: statement)
            sqlite3_bind_int(statement, 4, Int32(suggestion.visits))
            sqlite3_bind_double(statement, 5, suggestion.score)
            bind(suggestion.checkedAt, at: 6, in: statement)
            sqlite3_bind_int(statement, 7, Int32(suggestion.feedCount))
            try step(statement, context: "replacing suggestion")
        }
    }

    /// Lets the site of a feed be suggested again.
    func clearIgnored(host: String, feedURL: String) throws {
        let statement = try prepare("UPDATE suggestions SET ignored = 0 WHERE host = ? OR feed_url = ?")
        defer { sqlite3_finalize(statement) }
        bind(host, at: 1, in: statement)
        bind(feedURL, at: 2, in: statement)
        try step(statement, context: "clearing an ignored site")
    }

    func deleteSuggestion(host: String) throws {
        try run("DELETE FROM suggestions WHERE host = ?", host, context: "deleting suggestion")
    }
}

// MARK: - Read Pages

public extension PiperDatabase {

    /// The pages that the user read at `date` or later, newest first.
    func readPages(since date: Date) throws -> [ReadPageRecord] {
        let statement = try prepare("""
        SELECT url, feed_id, article_id, title, read_at
        FROM read_pages
        WHERE read_at >= ?
        ORDER BY read_at DESC, url
        """)
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_double(statement, 1, date.timeIntervalSince1970)
        var result: [ReadPageRecord] = []
        while true {
            let code = sqlite3_step(statement)
            if code == SQLITE_DONE { return result }
            guard code == SQLITE_ROW else { throw failure("reading read pages") }
            result.append(ReadPageRecord(
                url: text(statement, 0),
                feedID: text(statement, 1),
                articleID: optionalText(statement, 2),
                title: text(statement, 3),
                readAt: Date(timeIntervalSince1970: sqlite3_column_double(statement, 4))
            ))
        }
    }

    /// Adds the pages. A page that is in the table gets the new values. The caller opens the transaction.
    func saveReadPages(_ pages: [ReadPageRecord]) throws {
        guard !pages.isEmpty else { return }
        let statement = try prepare("""
        INSERT INTO read_pages (url, feed_id, article_id, title, read_at)
        VALUES (?, ?, ?, ?, ?)
        ON CONFLICT(url) DO UPDATE SET
            feed_id = excluded.feed_id,
            article_id = excluded.article_id,
            title = excluded.title,
            read_at = excluded.read_at
        """)
        defer { sqlite3_finalize(statement) }
        for page in pages {
            sqlite3_reset(statement)
            bind(page.url, at: 1, in: statement)
            bind(page.feedID, at: 2, in: statement)
            bind(page.articleID, at: 3, in: statement)
            bind(page.title, at: 4, in: statement)
            sqlite3_bind_double(statement, 5, page.readAt.timeIntervalSince1970)
            try step(statement, context: "saving read page")
        }
    }

    /// Puts `pages` in place of the whole table, and changes the unread articles of `readArticleIDs` to read.
    /// The caller opens the transaction.
    func replaceReadPages(_ pages: [ReadPageRecord], readArticleIDs: [String]) throws {
        try execute("DELETE FROM read_pages")
        try saveReadPages(pages)
        for id in readArticleIDs {
            try run("UPDATE statuses SET state = 'read' WHERE article_id = ? AND state = 'unread'", id,
                    context: "marking a visited article as read")
        }
    }

    func deleteReadPages(feedID: String) throws {
        try run("DELETE FROM read_pages WHERE feed_id = ?", feedID, context: "deleting read pages of a feed")
    }

    /// Deletes the pages that the user read before `date`. Returns the count of deleted rows.
    @discardableResult
    func deleteReadPages(before date: Date) throws -> Int {
        let statement = try prepare("DELETE FROM read_pages WHERE read_at < ?")
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_double(statement, 1, date.timeIntervalSince1970)
        try step(statement, context: "deleting read pages")
        return Int(sqlite3_changes(handle))
    }
}

// MARK: - Notes

public extension PiperDatabase {

    func notes(folder: String? = nil) throws -> [NoteRecord] {
        let sql: String
        if folder != nil {
            sql = """
            SELECT id, folder, title, body, url, source, content_html, created_at, modified_at, search_rowid
            FROM notes
            WHERE folder = ?
            ORDER BY modified_at DESC, id
            """
        } else {
            sql = """
            SELECT id, folder, title, body, url, source, content_html, created_at, modified_at, search_rowid
            FROM notes
            ORDER BY modified_at DESC, id
            """
        }
        let statement = try prepare(sql)
        defer { sqlite3_finalize(statement) }
        if let folder { bind(folder, at: 1, in: statement) }
        var result: [NoteRecord] = []
        while true {
            let code = sqlite3_step(statement)
            if code == SQLITE_DONE { return result }
            guard code == SQLITE_ROW else { throw failure("reading notes") }
            result.append(noteRow(statement))
        }
    }

    func note(id: String) throws -> NoteRecord? {
        let statement = try prepare("""
        SELECT id, folder, title, body, url, source, content_html, created_at, modified_at, search_rowid
        FROM notes
        WHERE id = ?
        """)
        defer { sqlite3_finalize(statement) }
        bind(id, at: 1, in: statement)
        let code = sqlite3_step(statement)
        if code == SQLITE_DONE { return nil }
        guard code == SQLITE_ROW else { throw failure("reading note") }
        return noteRow(statement)
    }

    func note(byURL url: String) throws -> NoteRecord? {
        let statement = try prepare("""
        SELECT id, folder, title, body, url, source, content_html, created_at, modified_at, search_rowid
        FROM notes
        WHERE url = ?
        LIMIT 1
        """)
        defer { sqlite3_finalize(statement) }
        bind(url, at: 1, in: statement)
        let code = sqlite3_step(statement)
        if code == SQLITE_DONE { return nil }
        guard code == SQLITE_ROW else { throw failure("reading note by URL") }
        return noteRow(statement)
    }

    func saveNote(_ note: NoteRecord, indexInSearch: Bool = true) throws {
        let statement = try prepare("""
        INSERT INTO notes (id, folder, title, body, url, source, content_html, created_at, modified_at, search_rowid)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        ON CONFLICT(id) DO UPDATE SET
            folder = excluded.folder,
            title = excluded.title,
            body = excluded.body,
            url = excluded.url,
            source = excluded.source,
            content_html = excluded.content_html,
            created_at = excluded.created_at,
            modified_at = excluded.modified_at
        """)
        defer { sqlite3_finalize(statement) }
        bind(note.id, at: 1, in: statement)
        bind(note.folder, at: 2, in: statement)
        bind(note.title, at: 3, in: statement)
        bind(note.body, at: 4, in: statement)
        bind(note.url, at: 5, in: statement)
        bind(note.source, at: 6, in: statement)
        bind(note.contentHTML, at: 7, in: statement)
        sqlite3_bind_double(statement, 8, note.createdAt.timeIntervalSince1970)
        sqlite3_bind_double(statement, 9, note.modifiedAt.timeIntervalSince1970)
        if let searchRowID = note.searchRowID {
            sqlite3_bind_int64(statement, 10, searchRowID)
        } else {
            sqlite3_bind_null(statement, 10)
        }
        try step(statement, context: "saving note")
        if indexInSearch {
            try indexNote(note)
        }
    }

    func deleteNote(id: String) throws {
        try run("DELETE FROM notes WHERE id = ?", id, context: "deleting note")
    }

    func noteFolders() throws -> [String] {
        let statement = try prepare("SELECT DISTINCT folder FROM notes ORDER BY folder COLLATE NOCASE")
        defer { sqlite3_finalize(statement) }
        var folders: [String] = []
        while true {
            let code = sqlite3_step(statement)
            if code == SQLITE_DONE { return folders }
            guard code == SQLITE_ROW else { throw failure("reading note folders") }
            folders.append(text(statement, 0))
        }
    }

    /// The note folders that the reader created, which hold no note yet. They live in `meta`.
    func emptyNoteFolders() throws -> [String] {
        guard let value = try metaValue(for: Self.emptyNoteFoldersKey) else { return [] }
        return (try? JSONDecoder().decode([String].self, from: Data(value.utf8))) ?? []
    }

    /// Keeps a note folder that holds no note yet, so it stays after Piper quits.
    func saveEmptyNoteFolder(_ folder: String) throws {
        var folders = try emptyNoteFolders()
        guard !folders.contains(folder) else { return }
        folders.append(folder)
        let data = try JSONEncoder().encode(folders.sorted())
        try setMetaValue(String(decoding: data, as: UTF8.self), for: Self.emptyNoteFoldersKey)
    }
}

extension PiperDatabase {
    static let emptyNoteFoldersKey = "empty_note_folders"
}

// MARK: - Pages

public extension PiperDatabase {

    func page(url: String) throws -> PageRecord? {
        let statement = try prepare("SELECT url, text, saved_at FROM pages WHERE url = ?")
        defer { sqlite3_finalize(statement) }
        bind(url, at: 1, in: statement)
        let code = sqlite3_step(statement)
        if code == SQLITE_DONE { return nil }
        guard code == SQLITE_ROW else { throw failure("reading page") }
        return PageRecord(
            url: text(statement, 0),
            text: text(statement, 1),
            savedAt: Date(timeIntervalSince1970: sqlite3_column_double(statement, 2))
        )
    }

    func savePage(_ page: PageRecord) throws {
        let statement = try prepare("""
        INSERT INTO pages (url, text, saved_at) VALUES (?, ?, ?)
        ON CONFLICT(url) DO UPDATE SET text = excluded.text, saved_at = excluded.saved_at
        """)
        defer { sqlite3_finalize(statement) }
        bind(page.url, at: 1, in: statement)
        bind(page.text, at: 2, in: statement)
        sqlite3_bind_double(statement, 3, page.savedAt.timeIntervalSince1970)
        try step(statement, context: "saving page")
    }

    func deletePage(url: String) throws {
        try run("DELETE FROM pages WHERE url = ?", url, context: "deleting page")
    }

    func pageURLs() throws -> [String] {
        let statement = try prepare("SELECT url FROM pages ORDER BY saved_at DESC")
        defer { sqlite3_finalize(statement) }
        var urls: [String] = []
        while true {
            let code = sqlite3_step(statement)
            if code == SQLITE_DONE { return urls }
            guard code == SQLITE_ROW else { throw failure("reading page URLs") }
            urls.append(text(statement, 0))
        }
    }
}

// MARK: - Sessions

public extension PiperDatabase {

    func sessions(folder: String? = nil) throws -> [SessionRecord] {
        let sql: String
        if folder != nil {
            sql = """
            SELECT id, folder, agent_id, resume_id, state, unread, data, updated_at
            FROM sessions
            WHERE folder = ?
            ORDER BY updated_at DESC, id
            """
        } else {
            sql = """
            SELECT id, folder, agent_id, resume_id, state, unread, data, updated_at
            FROM sessions
            ORDER BY updated_at DESC, id
            """
        }
        let statement = try prepare(sql)
        defer { sqlite3_finalize(statement) }
        if let folder { bind(folder, at: 1, in: statement) }
        var result: [SessionRecord] = []
        while true {
            let code = sqlite3_step(statement)
            if code == SQLITE_DONE { return result }
            guard code == SQLITE_ROW else { throw failure("reading sessions") }
            result.append(sessionRow(statement))
        }
    }

    func session(id: String) throws -> SessionRecord? {
        let statement = try prepare("""
        SELECT id, folder, agent_id, resume_id, state, unread, data, updated_at
        FROM sessions
        WHERE id = ?
        """)
        defer { sqlite3_finalize(statement) }
        bind(id, at: 1, in: statement)
        let code = sqlite3_step(statement)
        if code == SQLITE_DONE { return nil }
        guard code == SQLITE_ROW else { throw failure("reading session") }
        return sessionRow(statement)
    }

    func saveSession(_ session: SessionRecord) throws {
        let statement = try prepare("""
        INSERT INTO sessions (id, folder, agent_id, resume_id, state, unread, data, updated_at)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?)
        ON CONFLICT(id) DO UPDATE SET
            folder = excluded.folder,
            agent_id = excluded.agent_id,
            resume_id = excluded.resume_id,
            state = excluded.state,
            unread = excluded.unread,
            data = excluded.data,
            updated_at = excluded.updated_at
        """)
        defer { sqlite3_finalize(statement) }
        bind(session.id, at: 1, in: statement)
        bind(session.folder, at: 2, in: statement)
        bind(session.agentID, at: 3, in: statement)
        bind(session.resumeID, at: 4, in: statement)
        bind(session.state, at: 5, in: statement)
        sqlite3_bind_int(statement, 6, session.unread ? 1 : 0)
        bind(session.data, at: 7, in: statement)
        sqlite3_bind_double(statement, 8, session.updatedAt.timeIntervalSince1970)
        try step(statement, context: "saving session")
    }

    func deleteSession(id: String) throws {
        try run("DELETE FROM sessions WHERE id = ?", id, context: "deleting session")
    }

    @discardableResult
    func keepNewestSessions(_ count: Int) throws -> Int {
        try deleteSessionsBeyond(count)
    }
}

// MARK: - Private Row Decoding

private extension PiperDatabase {

    static let upsertArticleSQL = """
    INSERT INTO articles (
        article_id, feed_id, unique_id, title, summary, content_html, content_text,
        url, image_url, authors, attachments, date_published, date_modified, search_rowid
    )
    VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
    ON CONFLICT(article_id) DO UPDATE SET
        feed_id = excluded.feed_id,
        unique_id = excluded.unique_id,
        title = excluded.title,
        summary = excluded.summary,
        content_html = excluded.content_html,
        content_text = excluded.content_text,
        url = excluded.url,
        image_url = excluded.image_url,
        authors = excluded.authors,
        attachments = excluded.attachments,
        date_published = excluded.date_published,
        date_modified = excluded.date_modified
    """

    static let ensureStatusSQL = """
    INSERT OR IGNORE INTO statuses (article_id, state, date_arrived)
    VALUES (?, ?, ?)
    """

    func upsertArticleRow(_ article: ArticleRecord) throws {
        let statement = try prepare(Self.upsertArticleSQL)
        defer { sqlite3_finalize(statement) }
        bindArticle(article, to: statement)
        try step(statement, context: "saving article")
    }

    func bindArticle(_ article: ArticleRecord, to statement: OpaquePointer?) {
        bind(article.articleID, at: 1, in: statement)
        bind(article.feedID, at: 2, in: statement)
        bind(article.uniqueID, at: 3, in: statement)
        bind(article.title, at: 4, in: statement)
        bind(article.summary, at: 5, in: statement)
        bind(article.contentHTML, at: 6, in: statement)
        bind(article.contentText, at: 7, in: statement)
        bind(article.url, at: 8, in: statement)
        bind(article.imageURL, at: 9, in: statement)
        bind(article.authors, at: 10, in: statement)
        bind(article.attachments, at: 11, in: statement)
        bind(article.datePublished, at: 12, in: statement)
        bind(article.dateModified, at: 13, in: statement)
        if let searchRowID = article.searchRowID {
            sqlite3_bind_int64(statement, 14, searchRowID)
        } else {
            sqlite3_bind_null(statement, 14)
        }
    }

    func ensureStatus(articleID: String, initialState: ArticleState, dateArrived: Date) throws {
        let statement = try prepare(Self.ensureStatusSQL)
        defer { sqlite3_finalize(statement) }
        bindStatus(articleID, state: initialState, dateArrived: dateArrived, to: statement)
        try step(statement, context: "inserting default status")
    }

    func bindStatus(_ articleID: String, state: ArticleState, dateArrived: Date, to statement: OpaquePointer?) {
        bind(articleID, at: 1, in: statement)
        bind(state.rawValue, at: 2, in: statement)
        sqlite3_bind_double(statement, 3, dateArrived.timeIntervalSince1970)
    }

    /// Reads the stored row of an article with a prepared `SELECT` of `articleColumns`.
    func storedArticle(_ id: String, with statement: OpaquePointer?) throws -> ArticleRecord? {
        sqlite3_reset(statement)
        bind(id, at: 1, in: statement)
        let code = sqlite3_step(statement)
        if code == SQLITE_DONE { return nil }
        guard code == SQLITE_ROW else { throw failure("reading article") }
        return articleRow(statement)
    }

    /// True when a fetched article holds what its stored row holds. The search row ID does not count.
    static func sameContent(_ stored: ArticleRecord, _ fetched: ArticleRecord) -> Bool {
        func sameDate(_ lhs: Date?, _ rhs: Date?) -> Bool {
            switch (lhs, rhs) {
            case (nil, nil): return true
            case let (lhs?, rhs?): return abs(lhs.timeIntervalSince(rhs)) < dateTolerance
            default: return false
            }
        }
        return stored.feedID == fetched.feedID && stored.uniqueID == fetched.uniqueID
            && stored.title == fetched.title && stored.summary == fetched.summary
            && stored.contentHTML == fetched.contentHTML && stored.contentText == fetched.contentText
            && stored.url == fetched.url && stored.imageURL == fetched.imageURL
            && stored.authors == fetched.authors && stored.attachments == fetched.attachments
            && sameDate(stored.datePublished, fetched.datePublished)
            && sameDate(stored.dateModified, fetched.dateModified)
    }

    /// Two dates closer than this are one date, after a round trip through a SQLite `REAL`.
    static let dateTolerance: TimeInterval = 0.001

    func feedRow(_ statement: OpaquePointer?) -> FeedRecord {
        FeedRecord(
            id: text(statement, 0),
            folder: optionalText(statement, 1),
            title: text(statement, 2),
            homeURL: optionalText(statement, 3),
            mode: FeedMode(rawValue: text(statement, 4)) ?? .on,
            etag: optionalText(statement, 5),
            lastModified: optionalText(statement, 6),
            failures: Int(sqlite3_column_int(statement, 7)),
            nextFetch: Date(timeIntervalSince1970: sqlite3_column_double(statement, 8)),
            error: optionalText(statement, 9)
        )
    }

    func readArticles(_ statement: OpaquePointer?) throws -> [ArticleRecord] {
        var result: [ArticleRecord] = []
        while true {
            let code = sqlite3_step(statement)
            if code == SQLITE_DONE { return result }
            guard code == SQLITE_ROW else { throw failure("reading articles") }
            result.append(articleRow(statement))
        }
    }

    func articleRow(_ statement: OpaquePointer?) -> ArticleRecord {
        ArticleRecord(
            articleID: text(statement, 0),
            feedID: text(statement, 1),
            uniqueID: text(statement, 2),
            title: optionalText(statement, 3),
            summary: optionalText(statement, 4),
            contentHTML: optionalText(statement, 5),
            contentText: optionalText(statement, 6),
            url: optionalText(statement, 7),
            imageURL: optionalText(statement, 8),
            authors: optionalText(statement, 9),
            attachments: optionalText(statement, 10),
            datePublished: optionalDate(statement, 11),
            dateModified: optionalDate(statement, 12),
            searchRowID: optionalInt64(statement, 13)
        )
    }

    static let articleColumns = """
    a.article_id, a.feed_id, a.unique_id, a.title, a.summary, a.content_html, a.content_text,
    a.url, a.image_url, a.authors, a.attachments, a.date_published, a.date_modified, a.search_rowid
    """

    /// The columns of `articleColumns` at the same positions, with NULL for the bodies.
    static let articleListColumns = """
    a.article_id, a.feed_id, a.unique_id, a.title, NULL, NULL, NULL,
    a.url, a.image_url, NULL, NULL, a.date_published, a.date_modified, a.search_rowid
    """

    static func placeholders(_ count: Int) -> String {
        Array(repeating: "?", count: count).joined(separator: ", ")
    }

    /// A state filter starts from `statuses` with an inner join, so SQLite reads the
    /// `statuses_state_arrived` index instead of the whole `articles` table.
    func articleRows(
        columns: String,
        feedID: String?,
        state: ArticleState?,
        excludingFeedID: String?,
        keeping: Set<String>,
        limit: Int?
    ) throws -> [ArticleWithStatus] {
        var clauses: [String] = []
        var arguments: [String] = []
        if let feedID {
            clauses.append("a.feed_id = ?")
            arguments.append(feedID)
        }
        if let state {
            clauses.append("s.state = ?")
            arguments.append(state.rawValue)
        }
        if let excludingFeedID {
            clauses.append("a.feed_id != ?")
            arguments.append(excludingFeedID)
        }
        var condition = clauses.isEmpty ? "1 = 1" : clauses.joined(separator: " AND ")
        if !keeping.isEmpty {
            condition = "(\(condition)) OR a.article_id IN (\(Self.placeholders(keeping.count)))"
            arguments += keeping.sorted()
        }
        let source = state == nil
            ? "articles a LEFT JOIN statuses s ON s.article_id = a.article_id"
            : "statuses s JOIN articles a ON a.article_id = s.article_id"
        let limitClause = limit.map { " LIMIT \(max(0, $0))" } ?? ""
        let statement = try prepare("""
        SELECT \(columns),
               COALESCE(s.state, 'unread'), COALESCE(s.date_arrived, a.date_published, 0)
        FROM \(source)
        WHERE \(condition)
        ORDER BY COALESCE(a.date_published, s.date_arrived, 0) DESC, a.rowid\(limitClause)
        """)
        defer { sqlite3_finalize(statement) }
        for (index, argument) in arguments.enumerated() {
            bind(argument, at: Int32(index + 1), in: statement)
        }
        var result: [ArticleWithStatus] = []
        while true {
            let code = sqlite3_step(statement)
            if code == SQLITE_DONE { return result }
            guard code == SQLITE_ROW else { throw failure("reading articles with status") }
            result.append(try articleWithStatusRow(statement))
        }
    }

    func articleWithStatusRow(_ statement: OpaquePointer?) throws -> ArticleWithStatus {
        let article = articleRow(statement)
        let rawState = text(statement, 14)
        guard let state = ArticleState(rawValue: rawState) else {
            throw PiperDatabaseError("Unexpected article state: \(rawState)")
        }
        let status = ArticleStatus(
            articleID: article.articleID,
            state: state,
            dateArrived: Date(timeIntervalSince1970: sqlite3_column_double(statement, 15))
        )
        return ArticleWithStatus(article: article, status: status)
    }

    func statusRow(_ statement: OpaquePointer?) throws -> ArticleStatus {
        let rawState = text(statement, 1)
        guard let state = ArticleState(rawValue: rawState) else {
            throw PiperDatabaseError("Unexpected article state: \(rawState)")
        }
        return ArticleStatus(
            articleID: text(statement, 0),
            state: state,
            dateArrived: Date(timeIntervalSince1970: sqlite3_column_double(statement, 2))
        )
    }

    func noteRow(_ statement: OpaquePointer?) -> NoteRecord {
        NoteRecord(
            id: text(statement, 0),
            folder: text(statement, 1),
            title: optionalText(statement, 2),
            body: text(statement, 3),
            url: optionalText(statement, 4),
            source: optionalText(statement, 5),
            contentHTML: optionalText(statement, 6),
            createdAt: Date(timeIntervalSince1970: sqlite3_column_double(statement, 7)),
            modifiedAt: Date(timeIntervalSince1970: sqlite3_column_double(statement, 8)),
            searchRowID: optionalInt64(statement, 9)
        )
    }

    func sessionRow(_ statement: OpaquePointer?) -> SessionRecord {
        SessionRecord(
            id: text(statement, 0),
            folder: text(statement, 1),
            agentID: text(statement, 2),
            resumeID: optionalText(statement, 3),
            state: text(statement, 4),
            unread: sqlite3_column_int(statement, 5) == 1,
            data: text(statement, 6),
            updatedAt: Date(timeIntervalSince1970: sqlite3_column_double(statement, 7))
        )
    }
}
