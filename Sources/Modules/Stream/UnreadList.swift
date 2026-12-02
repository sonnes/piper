import Feeds
import Foundation

/// Feeds › All Unread: the unread articles of every feed that is not Off,
/// with no date limit, in day groups.
///
/// The groups are Today, Yesterday, This Week, and Earlier, the newest
/// first. Earlier shows the first `earlierPerFeed` articles of each feed. A
/// "more" row right after them holds the rest of the feed until the reader opens it.
public struct UnreadList: Equatable {

    /// One row of the list.
    public enum Row: Equatable, Identifiable {
        case article(Article)
        /// The articles of one feed in Earlier that do not show, by the feed ID.
        case more(feedID: String, count: Int)

        public var id: String {
            switch self {
            case .article(let article): return article.id
            case .more(let feedID, _): return "more:" + feedID
            }
        }
    }

    public struct Group: Equatable {
        public let title: String
        public let rows: [Row]
    }

    // MARK: - Properties

    /// The articles of each feed that Earlier shows before its "more" row.
    public static let earlierPerFeed = 3

    public let groups: [Group]
    /// The articles of the list in the order of the list.
    public var articles: [Article] {
        groups.flatMap(\.rows).compactMap { row in
            if case .article(let article) = row { return article }
            return nil
        }
    }

    // MARK: - Initialization

    /// - Parameters:
    ///   - articles: The unread articles, and the read articles that the list keeps.
    ///   - feeds: The feeds. An article of an Off feed or of an unknown feed has no row.
    ///   - expanded: The feeds whose Earlier articles all show, by their IDs.
    public init(articles: [Article], feeds: [Feed], expanded: Set<String> = [], now: Date = Date(),
                calendar: Calendar = .current) {
        let shown = Set(feeds.filter { $0.mode != .off }.map(\.id))
        let sorted = articles.filter { shown.contains($0.feedID) }.sorted { $0.date > $1.date }
        let grouped = Dictionary(grouping: sorted) { UnifiedStream.dayTitle(of: $0.date, now: now, calendar: calendar) }
        groups = UnifiedStream.dayTitles.compactMap { title in
            guard let articles = grouped[title] else { return nil }
            let rows = title == UnifiedStream.dayTitles.last
                ? Self.fold(articles, expanded: expanded) : articles.map(Row.article)
            return Group(title: title, rows: rows)
        }
    }

    // MARK: - Private

    /// The first articles of each feed. A feed with more articles has one
    /// "more" row right after its last shown article.
    private static func fold(_ articles: [Article], expanded: Set<String>) -> [Row] {
        let totals = Dictionary(grouping: articles, by: \.feedID).mapValues(\.count)
        var shown: [String: Int] = [:]
        var rows: [Row] = []
        for article in articles {
            let feed = article.feedID
            let total = totals[feed] ?? 0
            guard expanded.contains(feed) || shown[feed, default: 0] < earlierPerFeed else { continue }
            shown[feed, default: 0] += 1
            rows.append(.article(article))
            if !expanded.contains(feed), shown[feed] == earlierPerFeed, total > earlierPerFeed {
                rows.append(.more(feedID: feed, count: total - earlierPerFeed))
            }
        }
        return rows
    }
}
