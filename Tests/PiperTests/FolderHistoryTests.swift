import XCTest
@testable import Piper

final class FolderHistoryTests: XCTestCase {

    func testPushBackForwardAndTruncation() {
        var history = FolderHistory(root: .today)
        XCTAssertEqual(history.current, .today)
        XCTAssertFalse(history.canGoBack)
        XCTAssertFalse(history.canGoForward)

        history.push(.feeds)
        history.push(.feedsUnread)
        XCTAssertEqual(history.current, .feedsUnread)
        XCTAssertTrue(history.canGoBack)
        XCTAssertFalse(history.canGoForward)

        // Pushing the same folder is a no-op.
        history.push(.feedsUnread)
        XCTAssertEqual(history.entries.count, 3)

        XCTAssertEqual(history.back(), .feeds)
        XCTAssertTrue(history.canGoBack)
        XCTAssertTrue(history.canGoForward)

        XCTAssertEqual(history.forward(), .feedsUnread)
        XCTAssertFalse(history.canGoForward)

        XCTAssertEqual(history.back(), .feeds)
        history.push(.notes)
        XCTAssertEqual(history.current, .notes)
        XCTAssertFalse(history.canGoForward)
        XCTAssertEqual(history.entries, [.today, .feeds, .notes])

        XCTAssertEqual(history.back(), .feeds)
        XCTAssertEqual(history.back(), .today)
        XCTAssertNil(history.back())
    }
}
