import Feeds
import Foundation
import History

/// The pages of the sites with a feed that the user read, and the articles that a scan marks as read.
struct ReadLog: Sendable {

    /// A site with a feed.
    struct Site: Equatable, Sendable {
        let feedID: String
        let host: String
        /// The start of the path of its pages. Empty for a feed of a whole host.
        let path: String
    }

    /// Two dates closer than this are one visit, after a round trip through SQLite.
    private static let dateTolerance: TimeInterval = 0.001

    /// Newest first.
    let pages: [ReadPage]
    let readArticleIDs: [String]

    // MARK: - Initialization

    /// - Parameters:
    ///   - links: The articles of the subscriptions and of the suggested feeds.
    ///   - stored: The pages of the last scan. A page marks its articles as read when it first matches
    ///     an article, and after a later visit. So an article that the user marks as unread stays unread.
    init(visits: [Visit], links: [ArticleLink], sites: [Site], stored: [ReadPage]) {
        let matcher = PageMatcher(links)
        let stored = Dictionary(stored.map { ($0.url, $0) }, uniquingKeysWith: { first, _ in first })
        let hosts = Dictionary(grouping: sites, by: \.host)
        var pages: [ReadPage] = []
        var read: [String] = []
        for (url, visits) in Dictionary(grouping: visits, by: { matcher.page($0.url) }) {
            let newest = visits.sorted { $0.date > $1.date }
            guard let url, let last = newest.first?.date,
                  let title = newest.lazy.compactMap({ $0.title?.trimmingCharacters(in: .whitespacesAndNewlines) })
                      .first(where: { !$0.isEmpty }) else { continue }
            let host = String(url.prefix { $0 != "/" && $0 != "?" })
            let siteFeeds = (hosts[host] ?? []).filter { Self.holds($0, url) }
            let articles = matcher.articles(at: url)
            // The feed of the site itself comes before a feed that only links to the page.
            let article = articles.first { link in siteFeeds.contains { $0.feedID == link.feedID } } ?? articles.first
            guard let feedID = article?.feedID ?? siteFeeds.max(by: { $0.path.count < $1.path.count })?.feedID else { continue }
            pages.append(ReadPage(url: url, feedID: feedID, articleID: article?.articleID, title: title, readAt: last))
            if let earlier = stored[url], earlier.articleID != nil,
               last.timeIntervalSince(earlier.readAt) < Self.dateTolerance { continue }
            read += articles.map(\.articleID)
        }
        self.pages = pages.sorted { $0.readAt > $1.readAt }
        readArticleIDs = read
    }

    private static func holds(_ site: Site, _ url: String) -> Bool {
        site.path.isEmpty || url == site.host + site.path || url.hasPrefix(site.host + site.path + "/")
    }

    // MARK: - Sites

    /// The sites of the subscriptions, and the sites that Piper suggests now. A subscription to one part of
    /// a host, such as one channel of a video site, holds only the pages under its home page.
    @MainActor
    static func sites(of feeds: FeedStore) -> [Site] {
        let subscriptions = feeds.feeds.map { feed in
            Site(feedID: feed.id, host: feed.host, path: feed.home.map(folder) ?? "")
        }
        let active = feeds.activeSuggestions
        let found = feeds.suggestions.compactMap { site -> Site? in
            guard let id = site.feedURL,
                  feeds.subscription(id).map({ $0.host != site.host }) ?? (active[id] != nil) else { return nil }
            return Site(feedID: id, host: site.host, path: "")
        }
        return subscriptions + found
    }

    /// The path of a home page without its last slash and without a file, such as `index.html`.
    private static func folder(_ home: String) -> String {
        guard let url = URL(string: home) else { return "" }
        let page = url.pathExtension.isEmpty ? url : url.deletingLastPathComponent()
        var path = page.path(percentEncoded: true)
        while path.hasSuffix("/") { path.removeLast() }
        return path
    }
}
