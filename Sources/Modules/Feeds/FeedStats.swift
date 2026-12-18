import Foundation

/// How often a feed posts, for the row of the feed on Sources.
public struct FeedStats: Equatable, Sendable {

    /// The days that the counts cover.
    public static let days = 28

    public let postsPerWeek: Double

    public init(postsPerWeek: Double) {
        self.postsPerWeek = postsPerWeek
    }

    /// The stats of each feed, by feed ID.
    ///
    /// - Parameter counts: The articles of each feed in the last `days` days.
    public static func compute(feeds: [Feed], counts: [String: Int]) -> [String: FeedStats] {
        Dictionary(uniqueKeysWithValues: feeds.map { feed in
            (feed.id, FeedStats(postsPerWeek: Double(counts[feed.id] ?? 0) * 7 / Double(days)))
        })
    }

    /// The stats of each feed of the store, by feed ID, from its counts of the last `days` days.
    @MainActor
    public static func compute(_ feeds: FeedStore) -> [String: FeedStats] {
        compute(feeds: feeds.feeds, counts: feeds.articleCounts(days: days))
    }

    /// Formats a posting rate such as `"2 posts a week"` or `"1 post a month"`.
    public static func rate(_ stats: FeedStats?) -> String {
        guard let stats, stats.postsPerWeek > 0 else { return "No posts in \(days / 7) weeks" }
        if stats.postsPerWeek >= 1 {
            let count = Int(stats.postsPerWeek.rounded())
            return "\(count) \(count == 1 ? "post" : "posts") a week"
        }
        let count = max(1, Int((stats.postsPerWeek * 30 / 7).rounded()))
        return "\(count) \(count == 1 ? "post" : "posts") a month"
    }
}
