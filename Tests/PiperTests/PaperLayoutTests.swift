import XCTest
@testable import Piper

/// The widths that pick the header of a paper and the place of its tabs.
@MainActor
final class PaperLayoutTests: XCTestCase {

    /// A reader paper keeps its buttons until it is very narrow. A paper that has not laid out shows the full header.
    func testTheReaderHeaderTierFollowsTheWidth() {
        XCTAssertEqual(HeaderTier(width: 0), .full)
        XCTAssertEqual(HeaderTier(width: 800), .full)
        XCTAssertEqual(HeaderTier(width: 400), .compact)
        XCTAssertEqual(HeaderTier(width: 200), .bare)
    }

    func testTheFolderHeaderTierFollowsTheWidth() {
        XCTAssertEqual(FolderHeaderTier(width: 0), .full)
        XCTAssertEqual(FolderHeaderTier(width: 600), .full)
        XCTAssertEqual(FolderHeaderTier(width: 400), .compactActions)
        XCTAssertEqual(FolderHeaderTier(width: 320), .iconAncestors)
        XCTAssertEqual(FolderHeaderTier(width: 200), .titleOnly)
        XCTAssertEqual(FolderHeaderTier(width: 100), .bare)
    }

    /// The tabs move left of the session pill, or above it on a narrow paper. A wide paper has room for both.
    func testTheTabsMakeRoomForTheSessionPill() {
        let layout = PaperLayout()
        let pill = SessionCard.Metrics.pillMaximumWidth + SessionCard.Metrics.margin
        layout.width = 700
        XCTAssertEqual(layout.pillTrailingInset, 0, "No pill shows.")
        layout.pillPresented = true
        XCTAssertEqual(layout.pillTrailingInset, pill)
        XCTAssertEqual(layout.pillBottomInset, 0)
        layout.width = 480
        XCTAssertEqual(layout.pillTrailingInset, 0)
        XCTAssertEqual(layout.pillBottomInset, SessionCard.Metrics.pillHeight + SessionCard.Metrics.margin)
        layout.width = 1200
        XCTAssertEqual(layout.pillTrailingInset, 0)
        XCTAssertEqual(layout.pillBottomInset, 0)
    }
}
