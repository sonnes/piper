import Agents
import Notes
import XCTest
@testable import Piper

@MainActor
final class SessionCardTests: XCTestCase {

    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("session-card-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: folder) }

    func testCardFitsNarrowPanesAndLeavesTabsBelow() {
        let layout = PaperLayout()
        for width: CGFloat in [384, 500, 640] {
            layout.width = width
            XCTAssertLessThanOrEqual(layout.cardWidth + 2 * SessionCard.Metrics.margin, width)
            XCTAssertGreaterThanOrEqual(layout.cardBottomInset, TabIslandMetrics.clearance)
            XCTAssertEqual(layout.tabsTrailingInset, 0)
        }
        layout.width = 900
        XCTAssertEqual(layout.cardWidth, SessionCard.Metrics.width)
        XCTAssertEqual(layout.cardBottomInset, 0)
        XCTAssertGreaterThanOrEqual(layout.width - layout.tabsTrailingInset, SessionCard.Metrics.tabsMinimumWidth)
    }

    func testTheAtListShowsTheScreenTheFilesAndTheNotes() {
        let notes = [
            Note(folder: "Projects", body: "Deploy notes for Q4\nMore"),
            Note(folder: "Notes", body: "Other topic")
        ]
        let screen = ScreenItem(item: .file("/w/runbooks/deploy.md"), title: "deploy.md")
        let options = MentionOption.options(matching: "dep", screen: screen, folder: "/w",
                                            files: ["runbooks/deploy.md", "notes/deploys.md", "notes/other.md"], notes: notes)
        XCTAssertEqual(options.map(\.title), ["deploy.md", "deploys.md", "Deploy notes for Q4"])
        XCTAssertEqual(options.map(\.group), [.screen, .files("w"), .captures])
        XCTAssertEqual(options[1].item, .file("/w/notes/deploys.md"))
        XCTAssertEqual(options[1].token, "notes/deploys.md")
        XCTAssertEqual(options[2].item, .note("Deploy notes for Q4\nMore"))
        XCTAssertEqual(options[2].detail, "Projects")
        XCTAssertEqual(ContextItem.link(URL(string: "https://www.exe.dev/blog")!).label, "exe.dev/blog")
    }
}
