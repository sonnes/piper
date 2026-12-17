import Feeds
import Foundation

/// Groups dates into Today, Yesterday, This Week, and Earlier.
enum DayGroup {
    static let titles = ["Today", "Yesterday", "This Week", "Earlier"]

    static func title(of date: Date, now: Date, calendar: Calendar) -> String {
        let today = calendar.startOfDay(for: now)
        let yesterday = calendar.date(byAdding: .day, value: -1, to: today) ?? today
        let week = calendar.date(byAdding: .day, value: -6, to: today) ?? today
        if date >= today { return titles[0] }
        if date >= yesterday { return titles[1] }
        if date >= week { return titles[2] }
        return titles[3]
    }
}

/// Feeds › All Unread: the unread articles of every subscribed feed that is not Off,
/// with no date limit, in day groups.
struct UnreadList: Equatable {

    enum Row: Equatable, Identifiable {
        case article(Article)
        case more(feedID: String, count: Int)

        var id: String {
            switch self {
            case .article(let article): return article.id
            case .more(let feedID, _): return "more:" + feedID
            }
        }
    }

    struct Group: Equatable {
        let title: String
        let rows: [Row]
    }

    static let earlierPerFeed = 3

    let groups: [Group]

    var articles: [Article] {
        groups.flatMap(\.rows).compactMap { row in
            if case .article(let article) = row { return article }
            return nil
        }
    }

    init(articles: [Article], feeds: [Feed], expanded: Set<String> = [], now: Date = Date(),
         calendar: Calendar = .current) {
        let shown = Set(feeds.filter { !$0.isSaved && $0.mode != .off }.map(\.id))
        let sorted = articles.filter { shown.contains($0.feedID) }.sorted { $0.date > $1.date }
        let grouped = Dictionary(grouping: sorted) { DayGroup.title(of: $0.date, now: now, calendar: calendar) }
        groups = DayGroup.titles.compactMap { title in
            guard let articles = grouped[title] else { return nil }
            let rows = title == DayGroup.titles.last
                ? Self.fold(articles, expanded: expanded) : articles.map(Row.article)
            return Group(title: title, rows: rows)
        }
    }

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
