import XCTest
import Feeds
@testable import Stream

final class UnreadListTests: XCTestCase {

    private let now = ISO8601DateFormatter().date(from: "2026-12-02T12:00:00Z")!
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    private func article(_ id: String, feed: String = "f", daysAgo: Double, read: Bool = false) -> Article {
        let date = now.addingTimeInterval(-daysAgo * 86_400)
        return Article(id: id, feedID: feed, url: "https://\(feed).example/\(id)", title: id,
                       summary: "", published: date, arrived: date, read: read)
    }

    private func feed(_ id: String, mode: FeedMode = .on) -> Feed {
        Feed(id: id, title: id.uppercased(), mode: mode)
    }

    private func list(_ articles: [Article], feeds: [Feed], expanded: Set<String> = []) -> UnreadList {
        UnreadList(articles: articles, feeds: feeds, expanded: expanded, now: now, calendar: calendar)
    }

    private func ids(_ group: UnreadList.Group) -> [String] { group.rows.map(\.id) }

    // MARK: - Groups

    func testTheArticlesGoInDayGroupsTheNewestFirstWithNoDateLimit() {
        let list = list([
            article("old", daysAgo: 400), article("week", daysAgo: 3), article("today", daysAgo: 0.1),
            article("yesterday", daysAgo: 1), article("older", feed: "g", daysAgo: 30)
        ], feeds: [feed("f"), feed("g")])
        XCTAssertEqual(list.groups.map(\.title), ["Today", "Yesterday", "This Week", "Earlier"])
        XCTAssertEqual(list.groups.map(ids), [["today"], ["yesterday"], ["week"], ["older", "old"]])
        XCTAssertEqual(list.articles.map(\.id), ["today", "yesterday", "week", "older", "old"])
    }

    func testAnOffFeedAndAnUnknownFeedHaveNoRows() {
        let list = list([article("on", daysAgo: 1), article("off", feed: "o", daysAgo: 1), article("lost", feed: "x", daysAgo: 1)],
                        feeds: [feed("f"), feed("o", mode: .off)])
        XCTAssertEqual(list.articles.map(\.id), ["on"])
    }

    func testNoArticlesGiveNoGroups() {
        XCTAssertEqual(list([], feeds: [feed("f")]).groups, [])
    }

    // MARK: - Earlier

    /// The "more" row of a feed comes right after its third article, before the next feed.
    func testEarlierShowsThreeArticlesOfEachFeedAndOneMoreRowForTheRest() {
        let felix = (1...13).map { article("f\($0)", daysAgo: Double(10 + $0)) }
        let other = (1...2).map { article("g\($0)", feed: "g", daysAgo: Double(20 + $0)) }
        let list = list(felix + other + [article("new", daysAgo: 0.1)], feeds: [feed("f"), feed("g")])
        let earlier = list.groups.last
        XCTAssertEqual(earlier?.title, "Earlier")
        XCTAssertEqual(earlier.map(ids), ["f1", "f2", "f3", "more:f", "g1", "g2"])
        XCTAssertEqual(earlier?.rows[3], .more(feedID: "f", count: 10))
        XCTAssertEqual(list.groups.first.map(ids), ["new"], "Today shows every article of a feed.")
    }

    func testAnOpenFeedShowsEachArticleInEarlier() {
        let felix = (1...5).map { article("f\($0)", daysAgo: Double(10 + $0)) }
        let list = list(felix, feeds: [feed("f")], expanded: ["f"])
        XCTAssertEqual(list.groups.last.map(ids), ["f1", "f2", "f3", "f4", "f5"])
    }

    func testAFeedWithThreeArticlesInEarlierHasNoMoreRow() {
        let list = list((1...3).map { article("f\($0)", daysAgo: Double(10 + $0)) }, feeds: [feed("f")])
        XCTAssertEqual(list.groups.last.map(ids), ["f1", "f2", "f3"])
    }
}
