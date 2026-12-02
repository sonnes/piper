import XCTest
import Captures
import Feeds
@testable import Stream

final class UnifiedStreamTests: XCTestCase {

    private let now = ISO8601DateFormatter().date(from: "2026-11-23T12:00:00Z")!
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    private func note(_ text: String, hoursAgo: Double, section: String = "Inbox", reading: Reading? = nil,
                      parent: UUID? = nil, tags: [String] = [], done: Bool = false) -> Note {
        Note(text: text, section: section, isDone: done, createdAt: now.addingTimeInterval(-hoursAgo * 3_600),
             modifiedAt: now, parent: parent, tags: tags, reading: reading)
    }

    private func article(_ id: String, feed: String = "f", url: String? = nil, title: String? = nil,
                         hoursAgo: Double = 1, read: Bool = false) -> Article {
        let date = now.addingTimeInterval(-hoursAgo * 3_600)
        return Article(id: id, feedID: feed, url: url ?? "https://\(feed).example/\(id)", title: title ?? id,
                       summary: "", published: date, arrived: date, read: read)
    }

    private func feed(_ id: String = "f", mode: FeedMode = .on) -> Feed {
        Feed(id: id, title: id.uppercased() + " Weekly", home: "https://\(id).example", mode: mode)
    }

    // MARK: - Merge

    func testAllJoinsCapturesAndArticlesByDay() {
        let started = note("https://a.example/started", hoursAgo: 30, reading: Reading(title: "Started", openedAt: now))
        let input = UnifiedStream.Input(
            notes: [started, note("A note", hoursAgo: 2), note("Yesterday's note", hoursAgo: 20)],
            clips: [ClipboardEntry(text: "ssh harbor", copiedAt: now)],
            articles: [article("one", hoursAgo: 1)], feeds: [feed()])
        let stream = UnifiedStream(input, lens: .all, now: now, calendar: calendar)
        XCTAssertEqual(stream.groups.map(\.title), ["Continue Reading", "Today", "Yesterday"])
        XCTAssertEqual(stream.groups[1].items.map(\.title), ["one", "A note"])
        XCTAssertEqual(stream.groups[1].items.map(\.kind), [.article, .note])
        XCTAssertEqual(stream.tray.map(\.title), ["ssh harbor"])
        XCTAssertEqual(stream.counts.lenses[.all], 4)
    }

    func testAKeptArticleAndItsLinkCaptureShowAsOneRow() {
        let capture = note("https://www.f.example/one?utm_source=rss", hoursAgo: 3, tags: [NoteTag.kept.rawValue])
        let input = UnifiedStream.Input(notes: [capture], articles: [article("one"), article("two")], feeds: [feed()])
        let stream = UnifiedStream(input, lens: .all, now: now, calendar: calendar)
        XCTAssertEqual(stream.items.map(\.id), [.article("two"), .note(capture.id)])
        XCTAssertEqual(stream.items.last?.kind, .link)
    }

    func testASectionShowsNoArticles() {
        let input = UnifiedStream.Input(notes: [note("Research", hoursAgo: 1, section: "Research"), note("Other", hoursAgo: 1)],
                                        articles: [article("one")], feeds: [feed()])
        let stream = UnifiedStream(input, lens: .all, section: "Research", now: now, calendar: calendar)
        XCTAssertEqual(stream.items.map(\.title), ["Research"])
    }

    func testLenses() {
        let link = note("https://a.example/up-next", hoursAgo: 4)
        let kept = note("Kept note", hoursAgo: 3, tags: [NoteTag.kept.rawValue])
        let highlighted = note("https://a.example/marked", hoursAgo: 5)
        let input = UnifiedStream.Input(notes: [
            link, kept, highlighted, note("Plain note", hoursAgo: 2),
            note("A quote", hoursAgo: 1, parent: highlighted.id, tags: [NoteTag.highlight.rawValue]),
            note("Done note", hoursAgo: 1, done: true)
        ], articles: [article("one")], feeds: [feed()])
        let notes = UnifiedStream(input, lens: .notes, now: now, calendar: calendar)
        XCTAssertEqual(notes.items.map(\.title), ["Plain note", "Kept note"])
        let reading = UnifiedStream(input, lens: .reading, now: now, calendar: calendar)
        XCTAssertEqual(reading.groups.map(\.title), ["Continue", "Up Next"])
        let keptLens = UnifiedStream(input, lens: .kept, now: now, calendar: calendar)
        XCTAssertEqual(keptLens.items.map(\.title), ["Kept note", "https://a.example/marked"])
        XCTAssertEqual(keptLens.items.last?.children.map(\.text), ["A quote"])
        XCTAssertEqual(notes.counts.lenses, [.all: 5, .notes: 2, .reading: 2, .kept: 2])
    }

    func testCountsGiveTheOpenCapturesOfEachSectionAndTheDoneCaptures() {
        let input = UnifiedStream.Input(notes: [
            note("One", hoursAgo: 1), note("Two", hoursAgo: 2, section: "Research"),
            note("Three", hoursAgo: 3, section: "Research"), note("Done", hoursAgo: 1, done: true),
            note("Done too", hoursAgo: 1, section: "Research", done: true)
        ], articles: [article("one")], feeds: [feed()])
        let counts = UnifiedStream(input, lens: .all, section: "Research", now: now, calendar: calendar).counts
        XCTAssertEqual(counts.sections, ["Inbox": 1, "Research": 2])
        XCTAssertEqual(counts.open, 3)
        XCTAssertEqual(counts.done, 2)
        XCTAssertEqual(counts.lenses[.all], 2)
    }

    func testDoneTodayFollowsTheLensAndTheSearch() {
        let doneNote = note("Done note", hoursAgo: 1, done: true)
        let doneLink = note("https://a.example/read", hoursAgo: 1, reading: Reading(finishedAt: now), done: true)
        var lastWeek = note("Done last week", hoursAgo: 200, done: true)
        lastWeek.modifiedAt = now.addingTimeInterval(-200 * 3_600)
        let input = UnifiedStream.Input(notes: [doneNote, doneLink, lastWeek])
        func done(_ lens: UnifiedStream.Lens, query: String = "") -> [String] {
            UnifiedStream(input, lens: lens, query: query, now: now, calendar: calendar).doneToday.map(\.title)
        }
        XCTAssertEqual(Set(done(.all)), ["Done note", "https://a.example/read"])
        XCTAssertEqual(done(.notes), ["Done note"])
        XCTAssertEqual(done(.kept), ["Done note"])
        XCTAssertEqual(done(.reading), [])
        XCTAssertEqual(done(.all, query: "note"), [])
    }

    func testDoneGroupsByMonth() {
        let input = [note("Done", hoursAgo: 1, done: true), note("Open", hoursAgo: 1)]
        let groups = UnifiedStream.done(notes: input, calendar: calendar)
        XCTAssertEqual(groups.map(\.title), ["November 2026"])
        XCTAssertEqual(groups[0].items.map(\.title), ["Done"])
    }

    // MARK: - Lifecycle

    func testCaptureStates() {
        XCTAssertEqual(StreamItem.state(of: note("New", hoursAgo: 1), children: []), .new)
        let opened = note("https://a.example/x", hoursAgo: 1, reading: Reading(openedAt: now))
        XCTAssertEqual(StreamItem.state(of: opened, children: []), .reading)
        XCTAssertEqual(StreamItem.state(of: opened, children: [note("quote", hoursAgo: 0)]), .kept)
        XCTAssertEqual(StreamItem.state(of: note("Kept", hoursAgo: 1, tags: [NoteTag.kept.rawValue]), children: []), .kept)
        XCTAssertEqual(StreamItem.state(of: note("Done", hoursAgo: 1, tags: [NoteTag.kept.rawValue], done: true), children: []), .done)
        let finished = note("https://a.example/y", hoursAgo: 1, reading: Reading(finishedAt: now))
        XCTAssertEqual(StreamItem.state(of: finished, children: []), .done)
    }

    func testArticleStates() {
        XCTAssertEqual(StreamItem.state(of: article("a")), .new)
        XCTAssertEqual(StreamItem.state(of: article("a", read: true)), .reading)
    }

    func testOldArticlesHaveNoRow() {
        let input = UnifiedStream.Input(notes: [], articles: [
            article("fresh", hoursAgo: 2),
            article("old", hoursAgo: 24 * 8)
        ], feeds: [feed()])
        XCTAssertEqual(UnifiedStream(input, lens: .all, now: now, calendar: calendar).items.map(\.title), ["fresh"])
    }

    // MARK: - Feeds

    func testEachArticleOfAFeedThatIsOnHasItsOwnRow() {
        let articles = (1...9).map { article("post-\($0)", hoursAgo: Double($0) / 10) }
        let input = UnifiedStream.Input(notes: [], articles: articles + [article("quiet", feed: "q", hoursAgo: 2)],
                                        feeds: [feed(), feed("q", mode: .off)])
        let stream = UnifiedStream(input, lens: .all, now: now, calendar: calendar)
        XCTAssertEqual(stream.items.map(\.kind), Array(repeating: .article, count: 9))
        XCTAssertEqual(stream.items.first?.title, "post-1")
        XCTAssertEqual(stream.items.first?.source, "F Weekly")
    }

    func testAnArticleOfAnUnknownFeedHasNoRow() {
        let input = UnifiedStream.Input(notes: [], articles: [article("lost", feed: "x")], feeds: [feed()])
        XCTAssertEqual(UnifiedStream(input, lens: .all, now: now, calendar: calendar).items, [])
    }

    func testSearchGivesEachMatchingArticleARow() {
        let articles = (1...6).map { article("p\($0)", title: $0 == 3 ? "Tide tables" : "Post \($0)") }
            + [article("o", feed: "o", title: "Tide charts")]
        let input = UnifiedStream.Input(notes: [], articles: articles, feeds: [feed(), feed("o", mode: .off)])
        let stream = UnifiedStream(input, lens: .all, query: "tide", now: now, calendar: calendar)
        XCTAssertEqual(stream.items.map(\.title), ["Tide tables", "Tide charts"])
    }

    func testFeedStatsGivePostsPerWeek() {
        let stats = FeedStats.compute(feeds: [feed(), feed("q")], counts: ["f": 8, "q": 1])
        XCTAssertEqual(stats["f"], FeedStats(postsPerWeek: 2))
        XCTAssertEqual(stats["q"]?.postsPerWeek ?? 0, 0.25, accuracy: 0.0001)
    }
}
