import Feeds
import Foundation
import Notes
import PiperCore

/// The filter views inside Today.
enum TodayLens: String, CaseIterable, Codable, Sendable {
    case all
    case notes
    case saved
    case favorites

    var title: String {
        switch self {
        case .all: return "All"
        case .notes: return "Notes"
        case .saved: return "Saved"
        case .favorites: return "Favorites"
        }
    }
}

/// One row of Today: either a note or an article (including manually saved links).
struct TodayItem: Identifiable, Equatable {

    enum Kind: Equatable, Sendable {
        case note
        case article
    }

    enum Ref: Hashable, Sendable {
        case note(String)
        case article(String)
    }

    let id: Ref
    let kind: Kind
    let title: String
    let source: String?
    let url: URL?
    let date: Date
    let note: Note?
    let article: Article?

    var isUnread: Bool { article?.state == .unread }
    var isRead: Bool { article?.read == true }
    var isFavorite: Bool { article?.state == .fav }

    static func note(_ note: Note) -> TodayItem {
        TodayItem(id: .note(note.id), kind: .note, title: note.displayTitle,
                  source: note.folder, url: nil, date: note.modifiedAt, note: note, article: nil)
    }

    static func article(_ article: Article, feed: Feed?) -> TodayItem {
        let url = URL(string: article.url)
        let source = article.isSaved ? (url.flatMap(Site.init)?.key ?? "Saved") : feed?.title
        return TodayItem(id: .article(article.id), kind: .article, title: article.title,
                         source: source, url: url, date: article.date, note: nil, article: article)
    }
}

/// One day-grouped section in Today.
struct TodayGroup: Equatable {
    let title: String
    let items: [TodayItem]
}

/// Row counts for the Today tab, scope menu, and index.
struct TodayCounts: Equatable {
    let lenses: [TodayLens: Int]
    let folders: [String: Int]
    let open: Int
}

/// Builds the combined Today list from notes, subscribed feeds, saved articles, and favorites.
enum TodayListBuilder {

    static let articleDays = 7

    struct Input {
        var notes: [Note]
        var unreadArticles: [Article]
        var savedArticles: [Article]
        var favoriteArticles: [Article]
        var feeds: [Feed]
    }

    static func build(_ input: Input, lens: TodayLens, folder: String? = nil, query: String = "",
                      now: Date = Date(), calendar: Calendar = .current) -> (groups: [TodayGroup], counts: TodayCounts) {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let feedsByID = Dictionary(input.feeds.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

        let allNoteItems = input.notes.map(TodayItem.note)
        let filteredNotes = input.notes.filter { note in
            if let folder, note.folder != folder { return false }
            return matches(note, query: needle)
        }.map(TodayItem.note)

        let recentFeedItems = folder == nil
            ? feedItems(from: input.unreadArticles, feedsByID: feedsByID, query: needle, now: now)
            : []
        let unreadSavedItems = folder == nil
            ? input.savedArticles.filter { $0.state == .unread && matches($0, query: needle) }
                .map { TodayItem.article($0, feed: feedsByID[$0.feedID]) }
            : []
        let allSavedItems = input.savedArticles.filter { matches($0, query: needle) }
            .map { TodayItem.article($0, feed: feedsByID[$0.feedID]) }
        let allFavoriteItems = input.favoriteArticles.filter { matches($0, query: needle) }
            .map { TodayItem.article($0, feed: feedsByID[$0.feedID]) }

        let counts = TodayCounts(
            lenses: [
                .all: allNoteItems.count + unreadSavedItems.count + feedItems(from: input.unreadArticles, feedsByID: feedsByID, query: "", now: now).count,
                .notes: allNoteItems.count,
                .saved: input.savedArticles.count,
                .favorites: input.favoriteArticles.count
            ],
            folders: Dictionary(grouping: input.notes, by: \.folder).mapValues(\.count),
            open: allNoteItems.count + input.savedArticles.filter { $0.state == .unread }.count
        )

        let chosen: [TodayItem]
        if folder != nil {
            chosen = filteredNotes
        } else {
            switch lens {
            case .all: chosen = filteredNotes + unreadSavedItems + recentFeedItems
            case .notes: chosen = filteredNotes
            case .saved: chosen = allSavedItems
            case .favorites: chosen = allFavoriteItems
            }
        }
        return (groupByDay(chosen, now: now, calendar: calendar), counts)
    }

    private static func feedItems(from articles: [Article], feedsByID: [String: Feed], query: String, now: Date) -> [TodayItem] {
        let since = now.addingTimeInterval(-Double(articleDays) * 86_400)
        return articles.compactMap { article in
            guard !article.isSaved, article.date >= since else { return nil }
            let feed = feedsByID[article.feedID]
            if query.isEmpty {
                guard feed?.mode == .on else { return nil }
            } else {
                guard matches(article, query: query) else { return nil }
            }
            return TodayItem.article(article, feed: feed)
        }
    }

    private static func matches(_ note: Note, query: String) -> Bool {
        guard !query.isEmpty else { return true }
        return note.body.localizedCaseInsensitiveContains(query)
            || (note.title?.localizedCaseInsensitiveContains(query) == true)
    }

    private static func matches(_ article: Article, query: String) -> Bool {
        guard !query.isEmpty else { return true }
        return article.title.localizedCaseInsensitiveContains(query)
            || article.summary.localizedCaseInsensitiveContains(query)
    }

    private static func groupByDay(_ items: [TodayItem], now: Date, calendar: Calendar) -> [TodayGroup] {
        let grouped = Dictionary(grouping: items) { DayGroup.title(of: $0.date, now: now, calendar: calendar) }
        return DayGroup.titles.compactMap { title in
            grouped[title].map { TodayGroup(title: title, items: $0.sorted { $0.date > $1.date }) }
        }
    }
}
