import Foundation

/// Whether a feed is a subscription, and whether its articles appear in Today.
public enum FeedMode: String, Codable, Equatable, Hashable, Sendable {
    case on
    case off
    /// A feed of a site that the user reads and does not subscribe to.
    case suggested
}

/// One row in the `feeds` table.
public struct FeedRecord: Equatable, Hashable, Identifiable, Sendable {
    public let id: String
    public var folder: String?
    public var title: String
    public var homeURL: String?
    public var mode: FeedMode
    public var etag: String?
    public var lastModified: String?
    public var failures: Int
    public var nextFetch: Date
    public var error: String?

    public init(
        id: String,
        folder: String? = nil,
        title: String,
        homeURL: String? = nil,
        mode: FeedMode = .on,
        etag: String? = nil,
        lastModified: String? = nil,
        failures: Int = 0,
        nextFetch: Date = Date(timeIntervalSince1970: 0),
        error: String? = nil
    ) {
        self.id = id
        self.folder = folder
        self.title = title
        self.homeURL = homeURL
        self.mode = mode
        self.etag = etag
        self.lastModified = lastModified
        self.failures = failures
        self.nextFetch = nextFetch
        self.error = error
    }
}

/// The read state of an article in `statuses`.
public enum ArticleState: String, Codable, Equatable, Hashable, Sendable {
    case unread
    case read
    case fav
}

/// One row in the `statuses` table.
public struct ArticleStatus: Equatable, Hashable, Sendable {
    public let articleID: String
    public var state: ArticleState
    public let dateArrived: Date

    public init(articleID: String, state: ArticleState = .unread, dateArrived: Date = Date()) {
        self.articleID = articleID
        self.state = state
        self.dateArrived = dateArrived
    }
}

/// An article row paired with its status row.
public struct ArticleWithStatus: Equatable, Hashable, Sendable {
    public let article: ArticleRecord
    public let status: ArticleStatus

    public init(article: ArticleRecord, status: ArticleStatus) {
        self.article = article
        self.status = status
    }
}

/// One row in the `articles` table.
public struct ArticleRecord: Equatable, Hashable, Identifiable, Sendable {
    public let articleID: String
    public let feedID: String
    public let uniqueID: String
    public var title: String?
    public var summary: String?
    public var contentHTML: String?
    public var contentText: String?
    public var url: String?
    public var imageURL: String?
    /// JSON array of authors, stored inline.
    public var authors: String?
    /// JSON array of attachments, stored inline.
    public var attachments: String?
    public var datePublished: Date?
    public var dateModified: Date?
    public var searchRowID: Int64?

    public var id: String { articleID }

    public init(
        articleID: String,
        feedID: String,
        uniqueID: String,
        title: String? = nil,
        summary: String? = nil,
        contentHTML: String? = nil,
        contentText: String? = nil,
        url: String? = nil,
        imageURL: String? = nil,
        authors: String? = nil,
        attachments: String? = nil,
        datePublished: Date? = nil,
        dateModified: Date? = nil,
        searchRowID: Int64? = nil
    ) {
        self.articleID = articleID
        self.feedID = feedID
        self.uniqueID = uniqueID
        self.title = title
        self.summary = summary
        self.contentHTML = contentHTML
        self.contentText = contentText
        self.url = url
        self.imageURL = imageURL
        self.authors = authors
        self.attachments = attachments
        self.datePublished = datePublished
        self.dateModified = dateModified
        self.searchRowID = searchRowID
    }
}

/// The web address of one article.
public struct ArticleLink: Equatable, Hashable, Sendable {
    public let articleID: String
    public let feedID: String
    public let url: String

    public init(articleID: String, feedID: String, url: String) {
        self.articleID = articleID
        self.feedID = feedID
        self.url = url
    }
}

/// One row in the `suggestions` table.
public struct SuggestionRecord: Equatable, Hashable, Identifiable, Sendable {
    public let host: String
    public var feedURL: String?
    public var title: String?
    public var visits: Int
    public var score: Double
    public var ignored: Bool
    /// The time of the last look for feeds on the site. Nil before the first look.
    public var checkedAt: Date?
    /// The count of feeds that the last look found.
    public var feedCount: Int

    public var id: String { host }

    public init(
        host: String,
        feedURL: String? = nil,
        title: String? = nil,
        visits: Int,
        score: Double,
        ignored: Bool = false,
        checkedAt: Date? = nil,
        feedCount: Int = 0
    ) {
        self.host = host
        self.feedURL = feedURL
        self.title = title
        self.visits = visits
        self.score = score
        self.ignored = ignored
        self.checkedAt = checkedAt
        self.feedCount = feedCount
    }
}

/// One row in the `read_pages` table: a page of a site with a feed that the user read in the browser.
public struct ReadPageRecord: Equatable, Hashable, Identifiable, Sendable {
    /// The host and the path of the page.
    public let url: String
    public var feedID: String
    /// Nil when the page is not in the feed.
    public var articleID: String?
    public var title: String
    public var readAt: Date

    public var id: String { url }

    public init(url: String, feedID: String, articleID: String? = nil, title: String, readAt: Date) {
        self.url = url
        self.feedID = feedID
        self.articleID = articleID
        self.title = title
        self.readAt = readAt
    }
}

/// One row in the `notes` table.
public struct NoteRecord: Equatable, Hashable, Identifiable, Sendable {
    public let id: String
    public var folder: String
    public var title: String?
    public var body: String
    public var url: String?
    public var source: String?
    public var contentHTML: String?
    public let createdAt: Date
    public var modifiedAt: Date
    public var searchRowID: Int64?

    public init(
        id: String = UUID().uuidString,
        folder: String = "Notes",
        title: String? = nil,
        body: String = "",
        url: String? = nil,
        source: String? = nil,
        contentHTML: String? = nil,
        createdAt: Date = Date(),
        modifiedAt: Date = Date(),
        searchRowID: Int64? = nil
    ) {
        self.id = id
        self.folder = folder
        self.title = title
        self.body = body
        self.url = url
        self.source = source
        self.contentHTML = contentHTML
        self.createdAt = createdAt
        self.modifiedAt = modifiedAt
        self.searchRowID = searchRowID
    }
}

/// One row in the `pages` table.
public struct PageRecord: Equatable, Hashable, Sendable {
    public let url: String
    public var text: String
    public var savedAt: Date

    public init(url: String, text: String, savedAt: Date = Date()) {
        self.url = url
        self.text = text
        self.savedAt = savedAt
    }
}

/// One row in the `sessions` table.
public struct SessionRecord: Equatable, Hashable, Identifiable, Sendable {
    public let id: String
    public var folder: String
    public var agentID: String
    public var resumeID: String?
    public var state: String
    public var unread: Bool
    /// JSON payload containing transcript blocks, model, and mode.
    public var data: String
    public var updatedAt: Date

    public init(
        id: String = UUID().uuidString,
        folder: String,
        agentID: String = "claude-code",
        resumeID: String? = nil,
        state: String = "idle",
        unread: Bool = false,
        data: String,
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.folder = folder
        self.agentID = agentID
        self.resumeID = resumeID
        self.state = state
        self.unread = unread
        self.data = data
        self.updatedAt = updatedAt
    }
}

/// The table a full-text search hit refers to.
public enum SearchKind: String, Codable, Equatable, Hashable, Sendable {
    case article
    case note
}

/// One result returned by the `search` FTS5 index.
public struct SearchHit: Equatable, Hashable, Sendable {
    public let refID: String
    public let kind: SearchKind
    public let title: String
    public let body: String
    public let rank: Double

    public init(refID: String, kind: SearchKind, title: String, body: String, rank: Double) {
        self.refID = refID
        self.kind = kind
        self.title = title
        self.body = body
        self.rank = rank
    }
}

/// Counts of rows deleted by `PiperDatabase.prune(now:)`.
public struct PruneResult: Equatable, Sendable {
    public let articlesDeleted: Int
    public let statusesDeleted: Int
    public let readPagesDeleted: Int
    public let pagesDeleted: Int
    public let sessionsDeleted: Int

    public init(articlesDeleted: Int, statusesDeleted: Int, readPagesDeleted: Int, pagesDeleted: Int, sessionsDeleted: Int) {
        self.articlesDeleted = articlesDeleted
        self.statusesDeleted = statusesDeleted
        self.readPagesDeleted = readPagesDeleted
        self.pagesDeleted = pagesDeleted
        self.sessionsDeleted = sessionsDeleted
    }
}
