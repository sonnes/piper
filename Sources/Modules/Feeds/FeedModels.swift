import Foundation
import PiperCore
import PiperDatabase
@_exported import enum PiperDatabase.FeedMode
@_exported import enum PiperDatabase.ArticleState

/// One subscription.
public struct Feed: Equatable, Hashable, Identifiable, Sendable {

    /// The feed URL.
    public let id: String
    public var folder: String?
    public var title: String
    /// The URL of the site, if the feed names one.
    public var home: String?
    public var etag: String?
    public var lastModified: String?
    /// The count of failed fetches in a row.
    public var failures: Int
    public var nextFetch: Date
    /// The reason of the last failure, for the row of the feed.
    public var error: String?
    /// Whether the posts of the feed reach Today.
    public var mode: FeedMode

    public init(id: String, folder: String? = nil, title: String, home: String? = nil, etag: String? = nil,
                lastModified: String? = nil, failures: Int = 0, nextFetch: Date = .distantPast,
                error: String? = nil, mode: FeedMode = .on) {
        self.id = id
        self.folder = folder
        self.title = title
        self.home = home
        self.etag = etag
        self.lastModified = lastModified
        self.failures = failures
        self.nextFetch = nextFetch
        self.error = error
        self.mode = mode
    }

    public init(_ record: FeedRecord) {
        self.init(id: record.id, folder: record.folder, title: record.title, home: record.homeURL,
                  etag: record.etag, lastModified: record.lastModified, failures: record.failures,
                  nextFetch: record.nextFetch, error: record.error, mode: record.mode)
    }

    public var record: FeedRecord {
        FeedRecord(id: id, folder: folder, title: title, homeURL: home, mode: mode, etag: etag,
                   lastModified: lastModified, failures: failures, nextFetch: nextFetch, error: error)
    }

    /// The host of the site, or of the feed if the feed names no site.
    public var host: String {
        URL(string: home ?? id).flatMap(Site.init)?.key ?? id
    }

    /// True while the title is the one that Piper gave before the first fetch:
    /// the host of the feed URL, or the URL.
    public var hasPlaceholderTitle: Bool { title == URL(string: id)?.host || title == id }

    /// The title of a new feed that has no title of its own.
    public static func placeholderTitle(for url: String) -> String { URL(string: url)?.host ?? url }
}

/// One article of a feed.
public struct Article: Equatable, Hashable, Identifiable, Sendable {
    public static let summaryLimit = 500
    /// The most articles that the list of one feed reads.
    public static let feedLimit = 500

    /// The feed ID and the guid of the article, or a hash of its link.
    public let id: String
    public let feedID: String
    public let uniqueID: String
    public let url: String
    public let title: String
    /// Plain text, at most `summaryLimit` characters.
    public let summary: String
    public let contentHTML: String?
    public let contentText: String?
    public let authors: String?
    public let published: Date?
    public let arrived: Date
    public var state: ArticleState

    public init(id: String, feedID: String, uniqueID: String? = nil, url: String, title: String,
                summary: String, contentHTML: String? = nil, contentText: String? = nil,
                authors: String? = nil, published: Date?, arrived: Date,
                state: ArticleState = .unread) {
        self.id = id
        self.feedID = feedID
        self.uniqueID = uniqueID ?? id
        self.url = url
        self.title = title
        self.summary = summary
        self.contentHTML = contentHTML
        self.contentText = contentText
        self.authors = authors
        self.published = published
        self.arrived = arrived
        self.state = state
    }

    public init(_ entry: ArticleWithStatus) {
        let article = entry.article
        self.init(id: article.articleID, feedID: article.feedID, uniqueID: article.uniqueID,
                  url: article.url ?? "", title: article.title ?? article.url ?? "",
                  summary: article.summary ?? "", contentHTML: article.contentHTML,
                  contentText: article.contentText, authors: article.authors,
                  published: article.datePublished, arrived: entry.status.dateArrived,
                  state: entry.status.state)
    }

    public var record: ArticleRecord {
        ArticleRecord(articleID: id, feedID: feedID, uniqueID: uniqueID, title: title,
                      summary: String(summary.prefix(Self.summaryLimit)), contentHTML: contentHTML,
                      contentText: contentText, url: url, authors: authors, datePublished: published)
    }

    /// True once the article is read or favorited.
    public var read: Bool {
        get { state != .unread }
        set { state = newValue ? .read : .unread }
    }

    public var isFavorite: Bool { state == .fav }

    /// The date that the list shows and sorts by.
    public var date: Date { published ?? arrived }
}

/// The articles that a list reads.
public enum FeedFilter: Equatable, Hashable, Sendable {
    case allUnread
    case feed(String)
    case favorites
}

/// A site from browser history, with the feed that Piper found on it.
public struct Suggestion: Equatable, Hashable, Identifiable, Sendable {
    public let host: String
    /// Nil if Piper found no feed on the site.
    public let feedURL: String?
    public let title: String?
    public let visits: Int
    public let score: Double
    public var ignored: Bool

    public var id: String { host }

    public init(host: String, feedURL: String?, title: String?, visits: Int, score: Double, ignored: Bool = false) {
        self.host = host
        self.feedURL = feedURL
        self.title = title
        self.visits = visits
        self.score = score
        self.ignored = ignored
    }

    public init(_ record: SuggestionRecord) {
        self.init(host: record.host, feedURL: record.feedURL, title: record.title,
                  visits: record.visits, score: record.score, ignored: record.ignored)
    }

    public var record: SuggestionRecord {
        SuggestionRecord(host: host, feedURL: feedURL, title: title, visits: visits, score: score, ignored: ignored)
    }

    /// Default maximum number of history suggestions shown at once.
    public static let defaultLimit = 8

    /// Unsubscribed, non-ignored sites from browser history that offer a feed, highest score first.
    public static func sites(_ suggestions: [Suggestion], feeds: [Feed], limit: Int = defaultLimit) -> [Suggestion] {
        let subscribed = Set(feeds.map(\.id))
        let hosts = Set(feeds.map(\.host))
        return suggestions
            .filter { !$0.ignored && $0.feedURL.map { !subscribed.contains($0) } == true && !hosts.contains(Site(host: $0.host).key) }
            .sorted { $0.score > $1.score }
            .prefix(limit)
            .map { $0 }
    }
}

/// An error with a message that Piper can show.
public struct FeedError: LocalizedError, Equatable {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}
