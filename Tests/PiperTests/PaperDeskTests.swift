import Agents
import AppKit
@testable import Feeds
import Notes
import PiperDatabase
import Vault
import XCTest
@testable import Piper

final class PaperDeskStateTests: XCTestCase {
    private var defaults: UserDefaults!
    private let suite = "piper-paper-desk-tests-" + UUID().uuidString

    override func setUp() {
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() { defaults.removePersistentDomain(forName: suite) }

    // MARK: - Save And Restore

    func testStateRestoresAfterASave() {
        var state = PaperDeskState()
        state.tab = .folder("/tmp/notes")
        state.currentFolder = .disk(root: "/tmp/notes", relative: "Field Notes")
        state.folderColors = ["/tmp/notes": .rose]
        state.folderCounts = ["/tmp/notes": 12]
        state.selectedFile = "Field Notes/reading-journal.md"
        state.save(to: defaults)

        XCTAssertEqual(PaperDeskState.restore(from: defaults), state)
    }

    func testNoSavedStateOrABadStateOpensOnToday() {
        XCTAssertEqual(PaperDeskState.restore(from: defaults), PaperDeskState())
        defaults.set(Data("not json".utf8), forKey: AppDefaults.Key.paperDeskState)
        let state = PaperDeskState.restore(from: defaults)
        XCTAssertEqual(state.tab, .today)
        XCTAssertEqual(state.currentFolder, .today)
    }

    /// A key that this version cannot read takes its default, and the other keys stay.
    func testAStateWithATabThatNoLongerExistsOpensOnToday() throws {
        let old = [#"{"tab":{"inbox":{}},"selectedFile":"a.md"}"#]
        for json in old {
            defaults.set(Data(json.utf8), forKey: AppDefaults.Key.paperDeskState)
            let state = PaperDeskState.restore(from: defaults)
            XCTAssertEqual(state.tab, .today)
            XCTAssertEqual(state.currentFolder, .today)
            XCTAssertEqual(state.selectedFile, "a.md")
            XCTAssertEqual(state.folderColors, [:])
        }
    }

    func testRestoringRemovedSavedFolderFallsBackToNotes() throws {
        let json = #"{"tab":{"saved":{}},"currentFolder":{"virtual":{"_0":"saved"}}}"#
        defaults.set(Data(json.utf8), forKey: AppDefaults.Key.paperDeskState)
        let state = PaperDeskState.restore(from: defaults)
        XCTAssertEqual(state.tab, .notes)
        XCTAssertEqual(state.currentFolder, .notes)
    }

    // MARK: - Folder Tabs

    func testTheColumnHasTheFixedTabsThenOneTabForEachFolder() {
        let folders = ["/n/a", "/n/b", "/n/c"]
        XCTAssertEqual(PaperTab.column(folders: folders, showsAgents: true),
                       [.today, .notes, .feeds, .agents, .folder("/n/a"), .folder("/n/b"), .folder("/n/c")])
        XCTAssertEqual(PaperTab.column(folders: folders, showsAgents: false),
                       [.today, .notes, .feeds, .folder("/n/a"), .folder("/n/b"), .folder("/n/c")])
        let many = (1...12).map { "/n/\($0)" }
        XCTAssertEqual(PaperTab.column(folders: many, showsAgents: false).count, 15, "The column has no limit.")
        XCTAssertEqual(PaperTab.folder("/n/Field Notes").title, "Field Notes")
    }

    func testNewFoldersTakeTheFolderColorsInOrderAndNoFixedTabColor() {
        var state = PaperDeskState()
        state.assignColors(to: ["/n/a", "/n/b", "/n/c", "/n/d"])
        XCTAssertEqual(state.folderColors, ["/n/a": .teal, "/n/b": .rose, "/n/c": .clay, "/n/d": .zinc])
        state.assignColors(to: ["/n/a", "/n/b", "/n/c", "/n/d", "/n/e"])
        XCTAssertEqual(state.folderColors["/n/e"], .teal, "When each color is in use, the colors go round.")
        XCTAssertTrue(Set(TabColor.folderOrder).isDisjoint(with: PaperTab.fixed.map { $0.color(folders: [:]) }))
    }

    /// A removed folder gives back its color, and the next new folder takes it.
    func testARemovedFolderForgetsItsColorAndItsCount() {
        var state = PaperDeskState()
        state.assignColors(to: ["/n/a", "/n/b"])
        state.folderCounts = ["/n/a": 3, "/n/b": 4]
        state.assignColors(to: ["/n/b"])
        XCTAssertEqual(state.folderColors, ["/n/b": .rose])
        XCTAssertEqual(state.folderCounts, ["/n/b": 4])
        state.assignColors(to: ["/n/b", "/n/c"])
        XCTAssertEqual(state.folderColors["/n/c"], .teal)
    }

    func testAChosenTabColorRestoresAfterASave() {
        var state = PaperDeskState()
        state.assignColors(to: ["/n/a"])
        state.folderColors["/n/a"] = .clay
        state.assignColors(to: ["/n/a", "/n/b"])
        XCTAssertEqual(state.folderColors["/n/a"], .clay, "A new folder does not change a chosen color.")
        state.save(to: defaults)
        let restored = PaperDeskState.restore(from: defaults)
        XCTAssertEqual(PaperTab.folder("/n/a").color(folders: restored.folderColors), .clay)
    }

    // MARK: - Placement

    func testReaderPapersOpenRightOfTheFeedAndCascade() {
        let screen = NSRect(x: 0, y: 0, width: 2000, height: 1200)
        let feed = NSRect(x: 100, y: 200, width: 520, height: 760)
        let size = NSSize(width: 600, height: 560)
        XCTAssertEqual(PaperDesk.frame(index: 0, size: size, feed: feed, screen: screen),
                       NSRect(x: 644, y: 400, width: 600, height: 560))
        XCTAssertEqual(PaperDesk.frame(index: 1, size: size, feed: feed, screen: screen),
                       NSRect(x: 668, y: 376, width: 600, height: 560))
        XCTAssertEqual(PaperDesk.frame(index: 6, size: size, feed: feed, screen: screen),
                       PaperDesk.frame(index: 0, size: size, feed: feed, screen: screen))
    }

    func testThePaperWindowHoldsTheMarginOfTheShadow() {
        let paper = NSRect(x: 100, y: 200, width: 520, height: 760)
        let margin = PaperWindow.Metrics.shadowMargin
        let window = PaperWindow.windowFrame(of: paper)
        XCTAssertEqual(window.width, paper.width + margin.left + margin.right)
        XCTAssertEqual(window.height, paper.height + margin.top + margin.bottom)
        XCTAssertEqual(PaperWindow.paperFrame(of: window), paper)
    }

    /// A paper that opens after another paper closed takes the free place, and
    /// does not cover a paper that is still open.
    func testANewPaperTakesTheFirstFreePlace() {
        let screen = NSRect(x: 0, y: 0, width: 2000, height: 1200)
        let feed = NSRect(x: 100, y: 200, width: 520, height: 760)
        let note = NSSize(width: 600, height: 560)
        let file = NSSize(width: 712, height: 860)
        let first = PaperDesk.frame(index: 0, size: note, feed: feed, screen: screen)
        let third = PaperDesk.frame(index: 2, size: file, feed: feed, screen: screen)
        // The first paper closed. The papers in the second and the third place stay.
        let second = PaperDesk.frame(index: 1, size: file, feed: feed, screen: screen)
        XCTAssertEqual(PaperDesk.frame(size: note, feed: feed, screen: screen, open: [second, third]), first)

        let fourth = PaperDesk.frame(size: note, feed: feed, screen: screen, open: [first, second, third])
        XCTAssertEqual(fourth, PaperDesk.frame(index: 3, size: note, feed: feed, screen: screen))
        XCTAssertNotEqual(fourth.origin, third.origin)
    }

    func testReaderPapersStayOnTheScreen() {
        let screen = NSRect(x: 0, y: 0, width: 2000, height: 1200)
        let size = NSSize(width: 600, height: 560)
        let right = PaperDesk.frame(index: 0, size: size, feed: NSRect(x: 1300, y: 200, width: 520, height: 760), screen: screen)
        XCTAssertEqual(right.maxX, 2000 - PaperDesk.Metrics.screenInset)

        let centered = PaperDesk.frame(index: 0, size: size, feed: nil, screen: screen)
        XCTAssertEqual(centered, NSRect(x: 700, y: 616, width: 600, height: 560))

        let small = PaperDesk.frame(index: 0, size: NSSize(width: 712, height: 860), feed: nil,
                                    screen: NSRect(x: 0, y: 0, width: 800, height: 600))
        XCTAssertEqual(small, NSRect(x: 44, y: 24, width: 712, height: 552))
    }

    // MARK: - Saved Frames

    func testAReaderPaperFrameRestoresForItsItem() {
        let note = UUID().uuidString
        var frames = PaperFrames()
        frames.set(NSRect(x: 10, y: 20, width: 500, height: 400), of: .note(note), kind: .note)
        frames.set(NSRect(x: 30, y: 40, width: 640, height: 700), of: .article("harbor-1"), kind: .reader)
        frames.set(NSRect(x: 50, y: 60, width: 520, height: 410), of: .note(note), kind: .note)
        frames.save(to: defaults)

        let restored = PaperFrames.restore(from: defaults)
        XCTAssertEqual(restored.frame(of: .note(note)), NSRect(x: 50, y: 60, width: 520, height: 410))
        XCTAssertEqual(restored.frame(of: .article("harbor-1")), NSRect(x: 30, y: 40, width: 640, height: 700))
        XCTAssertNil(restored.frame(of: .file))
        XCTAssertEqual(restored.entries.count, 2)
    }

    func testANewPaperTakesTheLastSizeOfItsKind() {
        var frames = PaperFrames()
        XCTAssertNil(frames.lastSize(of: .reader))
        frames.set(NSRect(x: 10, y: 20, width: 640, height: 720), of: .article("harbor-1"), kind: .reader)
        frames.set(NSRect(x: 30, y: 40, width: 820, height: 900), of: .file, kind: .reader)
        frames.set(NSRect(x: 50, y: 60, width: 480, height: 360), of: .note(UUID().uuidString), kind: .note)
        frames.save(to: defaults)

        let restored = PaperFrames.restore(from: defaults)
        XCTAssertEqual(restored.lastSize(of: .reader), NSSize(width: 820, height: 900))
        XCTAssertEqual(restored.lastSize(of: .note), NSSize(width: 480, height: 360))
        XCTAssertNil(restored.lastSize(of: .session))
    }

    func testTheFeedPaperFrameRestoresApartFromTheReaderFrames() {
        var frames = PaperFrames()
        XCTAssertNil(frames.feedFrame)
        frames.setFeedFrame(NSRect(x: 40, y: 80, width: 560, height: 760))
        for index in 0...PaperFrames.savedFrameLimit {
            frames.set(NSRect(x: 1, y: 2, width: 600, height: 700), of: .article("article-\(index)"), kind: .reader)
        }
        frames.save(to: defaults)
        XCTAssertEqual(PaperFrames.restore(from: defaults).feedFrame, NSRect(x: 40, y: 80, width: 560, height: 760))
    }

    /// A new feed paper lies at the left of the main screen. A saved frame
    /// comes back, moved onto a screen.
    func testTheFeedPaperOpensAtItsSavedFrameOrAtTheLeftOfTheScreen() {
        let screen = NSRect(x: 0, y: 0, width: 1440, height: 900)
        let size = FeedPaperController.paperSize
        XCTAssertEqual(PaperDesk.feedFrame(saved: nil, screens: [screen], main: screen),
                       NSRect(x: PaperDesk.Metrics.screenInset * 2, y: 450 - size.height / 2, width: size.width, height: size.height))
        XCTAssertEqual(PaperDesk.feedFrame(saved: NSRect(x: 40, y: 80, width: 560, height: 760), screens: [screen], main: screen),
                       NSRect(x: 40, y: 80, width: 560, height: 760))
        XCTAssertEqual(PaperDesk.feedFrame(saved: NSRect(x: 3000, y: 80, width: 560, height: 760), screens: [screen], main: screen),
                       NSRect(x: 880, y: 80, width: 560, height: 760))
    }

    func testFramesSavedWithoutLastSizesStillRestore() throws {
        let old = #"{"entries":[{"key":"file","frame":"{{1, 2}, {600, 700}}"}]}"#
        defaults.set(Data(old.utf8), forKey: AppDefaults.Key.readerFrames)
        let restored = PaperFrames.restore(from: defaults)
        XCTAssertEqual(restored.frame(of: .file), NSRect(x: 1, y: 2, width: 600, height: 700))
        XCTAssertNil(restored.lastSize(of: .reader))
    }

    func testTheStoreOfFramesForgetsTheOldestFrameWhenItIsFull() {
        var frames = PaperFrames()
        let limit = PaperFrames.savedFrameLimit
        for index in 0...limit {
            frames.set(NSRect(x: index, y: 0, width: 500, height: 400), of: .article("article-\(index)"), kind: .reader)
        }
        XCTAssertEqual(frames.entries.count, limit)
        XCTAssertNil(frames.frame(of: .article("article-0")))
        XCTAssertNotNil(frames.frame(of: .article("article-\(limit)")))
    }

    func testAPaperWithoutASavedFrameCascadesAndAPaperWithOneOpensThere() {
        let screens = [NSRect(x: 0, y: 0, width: 2000, height: 1200)]
        var frames = PaperFrames()
        XCTAssertNil(PaperDesk.frame(of: .file, saved: frames, screens: screens))
        frames.set(NSRect(x: 300, y: 200, width: 700, height: 800), of: .file, kind: .reader)
        XCTAssertEqual(PaperDesk.frame(of: .file, saved: frames, screens: screens),
                       NSRect(x: 300, y: 200, width: 700, height: 800))
        // A frame from a display that is gone comes back onto the screen.
        frames.set(NSRect(x: 3000, y: 200, width: 700, height: 800), of: .file, kind: .reader)
        XCTAssertEqual(PaperDesk.frame(of: .file, saved: frames, screens: screens),
                       NSRect(x: 1300, y: 200, width: 700, height: 800))
    }

    // MARK: - On The Screen

    func testAPaperOffTheScreenMovesOntoTheFirstScreen() {
        let screens = [NSRect(x: 0, y: 0, width: 1440, height: 900), NSRect(x: 1440, y: 0, width: 1920, height: 1080)]
        let minimum = ReaderPaperController.Metrics.minimumSize
        XCTAssertEqual(PaperPlacement.clamp(NSRect(x: -2000, y: 1500, width: 600, height: 500), to: screens, minimum: minimum),
                       NSRect(x: 0, y: 400, width: 600, height: 500))
        XCTAssertEqual(PaperPlacement.clamp(NSRect(x: 100, y: -300, width: 600, height: 500), to: screens, minimum: minimum),
                       NSRect(x: 100, y: 0, width: 600, height: 500))
    }

    func testAPaperStaysOnTheScreenThatHoldsMostOfIt() {
        let screens = [NSRect(x: 0, y: 0, width: 1440, height: 900), NSRect(x: 1440, y: 0, width: 1920, height: 1080)]
        let frame = NSRect(x: 1300, y: 100, width: 600, height: 500)
        XCTAssertEqual(PaperPlacement.clamp(frame, to: screens, minimum: ReaderPaperController.Metrics.minimumSize),
                       NSRect(x: 1440, y: 100, width: 600, height: 500))
    }

    func testAPaperLargerThanItsScreenShrinksButNotBelowItsMinimum() {
        let screens = [NSRect(x: 0, y: 0, width: 1000, height: 700)]
        let minimum = ReaderPaperController.Metrics.minimumSize
        XCTAssertEqual(PaperPlacement.clamp(NSRect(x: 100, y: 100, width: 1400, height: 900), to: screens, minimum: minimum),
                       NSRect(x: 0, y: 0, width: 1000, height: 700))
        let tiny = [NSRect(x: 0, y: 0, width: 300, height: 200)]
        XCTAssertEqual(PaperPlacement.clamp(NSRect(x: 0, y: 0, width: 800, height: 600), to: tiny, minimum: minimum).size, minimum)
    }

    // MARK: - Resize

    func testTheEdgeUnderThePointerPicksTheResize() {
        let paper = NSRect(x: 100, y: 100, width: 600, height: 500)
        XCTAssertEqual(PaperResize.edges(at: NSPoint(x: 97, y: 300), paper: paper), .left)
        XCTAssertEqual(PaperResize.edges(at: NSPoint(x: 701, y: 300), paper: paper), .right)
        XCTAssertEqual(PaperResize.edges(at: NSPoint(x: 400, y: 599), paper: paper), .top)
        XCTAssertEqual(PaperResize.edges(at: NSPoint(x: 400, y: 98), paper: paper), .bottom)
        XCTAssertEqual(PaperResize.edges(at: NSPoint(x: 108, y: 98), paper: paper), [.left, .bottom])
        XCTAssertEqual(PaperResize.edges(at: NSPoint(x: 698, y: 590), paper: paper), [.right, .top])
        // The text inside the paper and the margin far outside it take no resize.
        XCTAssertEqual(PaperResize.edges(at: NSPoint(x: 400, y: 300), paper: paper), [])
        XCTAssertEqual(PaperResize.edges(at: NSPoint(x: 80, y: 300), paper: paper), [])
    }

    func testAResizeKeepsTheMinimumAndTheScreen() {
        let screen = NSRect(x: 0, y: 0, width: 1440, height: 900)
        let start = NSRect(x: 100, y: 100, width: 600, height: 500)
        let minimum = NSSize(width: 420, height: 320)
        XCTAssertEqual(PaperResize.frame(from: start, edges: [.right, .bottom], delta: CGSize(width: 50, height: -40),
                                         minimum: minimum, screen: screen),
                       NSRect(x: 100, y: 60, width: 650, height: 540))
        XCTAssertEqual(PaperResize.frame(from: start, edges: .left, delta: CGSize(width: 400, height: 0),
                                         minimum: minimum, screen: screen),
                       NSRect(x: 280, y: 100, width: 420, height: 500))
        XCTAssertEqual(PaperResize.frame(from: start, edges: [.left, .top], delta: CGSize(width: -500, height: 900),
                                         minimum: minimum, screen: screen),
                       NSRect(x: 0, y: 100, width: 700, height: 800))
    }

    /// The band takes a click on each edge of the paper, the top edge under
    /// the hidden title bar too. A click inside the paper reaches the content.
    func testTheResizeBandTakesTheEdgesOfThePaperOnly() throws {
        let window = PaperWindow(paperSize: NSSize(width: 600, height: 560), minimumPaperSize: ReaderPaperController.Metrics.minimumSize)
        window.contentView = NSView()
        window.setPaperFrame(NSRect(x: 100, y: 100, width: 600, height: 560), display: true)
        let frameView = try XCTUnwrap(window.contentView?.superview)
        frameView.layoutSubtreeIfNeeded()
        let paper = PaperWindow.paperFrame(of: NSRect(origin: .zero, size: window.frame.size))
        for point in [NSPoint(x: paper.midX, y: paper.maxY - 1), NSPoint(x: paper.midX, y: paper.minY + 1),
                      NSPoint(x: paper.minX - 2, y: paper.midY), NSPoint(x: paper.maxX + 2, y: paper.midY)] {
            XCTAssertTrue(frameView.hitTest(point) is PaperResizeView, "\(point)")
        }
        XCTAssertFalse(frameView.hitTest(NSPoint(x: paper.midX, y: paper.midY)) is PaperResizeView)
    }

    func testADoubleClickOnTheHeaderFollowsTheSettingOfMacOS() {
        XCTAssertEqual(TitleBarDoubleClick.action(for: nil), .zoom)
        XCTAssertEqual(TitleBarDoubleClick.action(for: "Maximize"), .zoom)
        XCTAssertEqual(TitleBarDoubleClick.action(for: "Fill"), .zoom)
        XCTAssertEqual(TitleBarDoubleClick.action(for: "Minimize"), .minimize)
        XCTAssertEqual(TitleBarDoubleClick.action(for: "None"), .none)
    }

    func testAZoomFillsTheScreenAndASecondZoomPutsThePaperBack() throws {
        let window = PaperWindow(paperSize: NSSize(width: 600, height: 560), minimumPaperSize: ReaderPaperController.Metrics.minimumSize)
        let screen = try XCTUnwrap(window.screen ?? NSScreen.main, "The test needs a display.")
        let start = NSRect(x: screen.visibleFrame.minX + 100, y: screen.visibleFrame.minY + 100, width: 600, height: 560)
        window.setPaperFrame(start, display: false)
        window.zoom(nil)
        XCTAssertEqual(window.paperFrame, PaperPlacement.zoomed(in: (window.screen ?? screen).visibleFrame))
        window.zoom(nil)
        XCTAssertEqual(window.paperFrame, start)
    }

    // MARK: - Tab Stubs

    func testTheColumnHeightCountsTheOverlapAndTheAddTab() {
        let metrics = PaperTabs.Metrics.self
        let one = 60 + 2 * metrics.tabLabelPadding
        let add = metrics.addTabGap + 50 + 2 * metrics.tabLabelPadding
        XCTAssertEqual(TabColumn.height(of: [60], addLength: 50), one + add)
        XCTAssertEqual(TabColumn.height(of: [60, 60], addLength: 50), 2 * one - metrics.tabShoulder + add)
        XCTAssertEqual(TabColumn.height(of: [], addLength: 50), 50 + 2 * metrics.tabLabelPadding)
    }

    /// The folder tabs show their first letter when the column with full
    /// labels is taller than the paper less its top and its foot room.
    func testFolderTabsBecomeStubsOnAShortPaper() {
        let metrics = PaperTabs.Metrics.self
        let lengths: [CGFloat] = [60, 90, 60, 70, 70, 90, 80, 80, 90, 70]
        let column = TabColumn.height(of: lengths, addLength: 50)
        let fits = column + metrics.tabsTop + metrics.tabRoom
        XCTAssertFalse(TabColumn.usesStubs(lengths: lengths, addLength: 50, paperHeight: fits))
        XCTAssertTrue(TabColumn.usesStubs(lengths: lengths, addLength: 50, paperHeight: fits - 1))
        XCTAssertTrue(TabColumn.usesStubs(lengths: lengths + [60], addLength: 50, paperHeight: fits),
                      "One more folder past the height of the paper makes stubs.")
    }

    /// A selected row is indigo while its paper has the focus and gray when
    /// it does not, as in Finder. A row under the pointer has a faint fill.
    func testARowFillFollowsTheSelectionTheFocusAndThePointer() {
        XCTAssertEqual(PiperTheme.rowFill(selected: true, focused: true, hovered: false), PiperTheme.rowSelection)
        XCTAssertEqual(PiperTheme.rowFill(selected: true, focused: false, hovered: true), PiperTheme.paperTint)
        XCTAssertEqual(PiperTheme.rowFill(selected: false, focused: true, hovered: true), PiperTheme.rowHover)
        XCTAssertEqual(PiperTheme.rowFill(selected: false, focused: true, hovered: false), .clear)
    }

    func testATabCountStopsAtItsLimit() {
        XCTAssertEqual(TabColumn.countText(4), "4")
        XCTAssertEqual(TabColumn.countText(PaperTabs.Metrics.countLimit + 1), "\(PaperTabs.Metrics.countLimit)+")
    }

    // MARK: - Open Papers Persistence

    func testOpenPapersRoundTripsAllSixItemKinds() {
        let sessionID = UUID()
        let browserID = UUID()
        let open = OpenPapers(
            entries: [
                OpenPapers.Entry(item: .note("note-1"), frame: "{{10, 20}, {440, 420}}", viewer: .editor),
                OpenPapers.Entry(item: .article("article-1"), frame: "{{40, 50}, {712, 860}}", viewer: .web, keptUnread: true),
                OpenPapers.Entry(item: .file(path: "notes/journal.md"), frame: "{{80, 90}, {712, 860}}", viewer: .source),
                OpenPapers.Entry(item: .session(sessionID), frame: "{{100, 110}, {480, 680}}"),
                OpenPapers.Entry(item: .newSession("/tmp/wiki"), frame: "{{120, 130}, {480, 680}}"),
                OpenPapers.Entry(item: .browser(id: browserID, url: URL(string: "https://example.com/path")),
                                 frame: "{{140, 150}, {960, 760}}")
            ],
            focusedIndex: 3
        )
        open.save(to: defaults)

        let restored = OpenPapers.restore(from: defaults)
        XCTAssertEqual(restored, open)
        XCTAssertEqual(restored.articleIDs, ["article-1"])
        XCTAssertEqual(restored.sessionIDs, [sessionID.uuidString])
    }

    func testOpenPapersFallsBackToEmptyWhenMissingOrCorrupt() {
        XCTAssertEqual(OpenPapers.restore(from: defaults), OpenPapers())
        defaults.set(Data("not json".utf8), forKey: AppDefaults.Key.openPapers)
        XCTAssertEqual(OpenPapers.restore(from: defaults), OpenPapers())
    }

    func testOpenPapersSkipsUnknownEntryKindAndRemapsFocusedIndex() {
        let validAfterUnknown = """
        {
          "entries": [
            {"item": {"note": {"_0": "n1"}}, "frame": "{{1, 2}, {440, 420}}"},
            {"item": {"futureKind": {"_0": "x"}}},
            {"item": {"article": {"_0": "a1"}}, "viewer": "web", "keptUnread": true}
          ],
          "focusedIndex": 2
        }
        """
        defaults.set(Data(validAfterUnknown.utf8), forKey: AppDefaults.Key.openPapers)
        let remapped = OpenPapers.restore(from: defaults)
        XCTAssertEqual(remapped.entries.map(\.item), [.note("n1"), .article("a1")])
        XCTAssertEqual(remapped.entries[1].viewer, .web)
        XCTAssertTrue(remapped.entries[1].keptUnread)
        XCTAssertEqual(remapped.focusedIndex, 1)

        let droppedFocused = """
        {
          "entries": [
            {"item": {"note": {"_0": "n1"}}},
            {"item": {"futureKind": {"_0": "x"}}}
          ],
          "focusedIndex": 1
        }
        """
        defaults.set(Data(droppedFocused.utf8), forKey: AppDefaults.Key.openPapers)
        let clearedFocus = OpenPapers.restore(from: defaults)
        XCTAssertEqual(clearedFocus.entries.map(\.item), [.note("n1")])
        XCTAssertNil(clearedFocus.focusedIndex)
    }

}

@MainActor
final class PaperDeskTests: XCTestCase {
    private var root: URL!

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("piper-desk-tests-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("notes"), withIntermediateDirectories: true)
        try Data("# Journal\n".utf8).write(to: root.appendingPathComponent("notes/journal.md"))
    }

    override func tearDown() async throws { try FileManager.default.removeItem(at: root) }

    /// Back, Forward, and a link in the editor change the file of the file
    /// paper. The "on the desk" mark and the file that the feed paper
    /// restores follow each change.
    func testTheDeskFollowsBackForwardAndLinks() async throws {
        try Data("# Harbor\n".utf8).write(to: root.appendingPathComponent("notes/harbor.md"))
        let model = AppModel(databaseURL: root.appendingPathComponent(".captures.sqlite"), wikiPath: root.path, preferences: temporaryDefaults())
        model.library.reload()
        try await waitFor("The scan finds both files.") { !model.library.loading && model.library.files.count == 2 }
        let suite = "piper-paper-desk-window-tests-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let desk = PaperDesk(model: model, defaults: defaults)
        defer { desk.hide() }

        model.files.openFile("notes/journal.md")
        model.files.openFile("notes/harbor.md")
        XCTAssertTrue(desk.paper.marks.isOpenFile("notes/harbor.md"))

        model.files.navigate(-1)
        XCTAssertEqual(desk.paper.state.selectedFile, "notes/journal.md")
        XCTAssertEqual(PaperDeskState.restore(from: defaults).selectedFile, "notes/journal.md")
        XCTAssertTrue(desk.paper.marks.isOpenFile("notes/journal.md"))
        XCTAssertFalse(desk.paper.marks.isOpenFile("notes/harbor.md"))

        model.files.navigate(1)
        XCTAssertEqual(desk.paper.state.selectedFile, "notes/harbor.md")
        XCTAssertTrue(desk.paper.marks.isOpenFile("notes/harbor.md"))

        model.files.openEditorLink(kind: .url, target: "journal.md")
        XCTAssertEqual(model.files.selectedDocument, "notes/journal.md")
        XCTAssertEqual(PaperDeskState.restore(from: defaults).selectedFile, "notes/journal.md")
        XCTAssertTrue(desk.paper.marks.isOpenFile("notes/journal.md"))
    }

    /// A note and an article each have their own paper identity, and only articles report `isArticle`.
    func testNoteAndArticleHaveDistinctPaperIdentities() throws {
        let model = AppModel(databaseURL: root.appendingPathComponent(".piper.sqlite"), wikiPath: root.path, preferences: temporaryDefaults())
        let note = try model.notes.add(body: "Field note")
        let article = PaperItem.article("a1")
        let noteItem = PaperItem.note(note.id)
        XCTAssertEqual(article.identity(in: model), article)
        XCTAssertEqual(noteItem.identity(in: model), noteItem)
        XCTAssertTrue(article.isArticle)
        XCTAssertFalse(noteItem.isArticle)
    }

    func testFeedNavigationAndUnsubscribeReturnToFeedsRoot() async throws {
        let dbURL = root.appendingPathComponent(".captures.sqlite")
        let database = try PiperDatabase(url: dbURL)
        let feedURL = "https://tides.example/feed.xml"
        try database.saveFeed(Feed(id: feedURL, title: "Tides", nextFetch: .distantFuture).record)

        let model = AppModel(database: database, wikiPath: root.path, preferences: temporaryDefaults())
        let suite = "piper-paper-desk-feeds-tests-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let desk = PaperDesk(model: model, defaults: defaults)
        defer { desk.hide() }

        desk.paper.openFolder(.today)
        XCTAssertEqual(desk.paper.state.tab, .today)
        desk.paper.openFolder(.feed(feedURL))
        XCTAssertEqual(desk.paper.state.tab, .feeds)
        XCTAssertEqual(desk.paper.currentFolder, .feed(feedURL))

        var promptedAddress: String?
        desk.paper.promptAddFeed = { promptedAddress = $0 }
        desk.paper.promptAddFeed(feedURL)
        XCTAssertEqual(promptedAddress, feedURL)

        desk.paper.unsubscribe(feed: feedURL)
        XCTAssertEqual(desk.paper.currentFolder, .feeds)
        XCTAssertNil(model.feeds.feed(feedURL))
    }

    func testNewCaptureShowsTodayWithTheCaptureField() async throws {
        let model = AppModel(databaseURL: root.appendingPathComponent(".captures.sqlite"), wikiPath: root.path, preferences: temporaryDefaults())
        let suite = "piper-paper-desk-capture-tests-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let desk = PaperDesk(model: model, defaults: defaults)
        defer { desk.hide() }
        desk.paper.choose(.feeds)
        XCTAssertNil(desk.paper.composerRequest)

        desk.newCapture()
        XCTAssertTrue(desk.isVisible)
        XCTAssertEqual(desk.paper.state.tab, .today)
        XCTAssertEqual(desk.paper.currentFolder, .today)
        let first = try XCTUnwrap(desk.paper.composerRequest)

        desk.newCapture()
        XCTAssertNotEqual(desk.paper.composerRequest, first)
    }

    func testChoosingTabsUpdatesCurrentFolderAndHistory() throws {
        let model = AppModel(databaseURL: root.appendingPathComponent(".captures.sqlite"), wikiPath: root.path, preferences: temporaryDefaults())
        let suite = "piper-paper-nav-tests-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let desk = PaperDesk(model: model, defaults: defaults)
        defer { desk.hide() }
        let paper = desk.paper

        paper.choose(.feeds)
        XCTAssertEqual(paper.currentFolder, .feeds)
        paper.openFolder(.feedsUnread)
        XCTAssertEqual(paper.currentFolder, .feedsUnread)
        XCTAssertTrue(paper.goBack())
        XCTAssertEqual(paper.currentFolder, .feeds)
        XCTAssertTrue(paper.goForward())
        XCTAssertEqual(paper.currentFolder, .feedsUnread)
        paper.choose(.feeds)
        XCTAssertEqual(paper.currentFolder, .feeds)
    }

    func testAFolderTabMakesItsFolderTheActiveFolder() async throws {
        let roots = ["Field Notes", "Talks", "Work Log"].map { root.appendingPathComponent($0) }
        for (index, folder) in roots.enumerated() {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            for file in 0...index { try Data("x\n".utf8).write(to: folder.appendingPathComponent("\(file).md")) }
        }
        let suite = "piper-paper-folder-tabs-" + UUID().uuidString
        let preferences = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { preferences.removePersistentDomain(forName: suite) }
        preferences.set(roots[0].path, forKey: AppDefaults.Key.vaultPath)
        let model = AppModel(databaseURL: root.appendingPathComponent(".captures.sqlite"), preferences: preferences)
        model.library.addWikiFolders(roots.dropFirst().map(\.path))
        let paper = FeedPaperModel(model: model, defaults: preferences)
        XCTAssertEqual(paper.tabs.filter(\.isFolder), roots.map { .folder($0.path) })
        XCTAssertEqual(roots.map { paper.color(of: .folder($0.path)) }, [.teal, .rose, .clay])

        for (index, folder) in roots.enumerated() {
            paper.choose(.folder(folder.path))
            try await waitFor("The scan of \(folder.lastPathComponent) finishes.") {
                !model.library.loading && model.library.files.count == index + 1
            }
            XCTAssertEqual(model.library.wikiPath, folder.path)
            XCTAssertEqual(paper.state.tab, .folder(folder.path))
            XCTAssertEqual(paper.router.children(of: paper.currentFolder).map(\.title), (0...index).map { "\($0).md" })
            paper.recordFileCount()
            XCTAssertEqual(paper.fileCount(of: folder.path), index + 1)
        }
        XCTAssertEqual(paper.fileCount(of: roots[0].path), 1, "Another folder shows the count of its last scan.")

        paper.setTabColor(.plum)
        XCTAssertEqual(paper.color(of: .folder(roots[2].path)), .plum)
        XCTAssertEqual(paper.color(of: .folder(roots[0].path)), .teal)
        model.library.removeWikiFolder(roots[2].path)
        paper.assignColors()
        XCTAssertEqual(paper.state.tab, .folder(model.library.wikiPath), "The tab moves to the next active folder.")
        XCTAssertNil(paper.state.folderColors[roots[2].path])
    }

    /// The paper fills its frame in the window. The hidden title bar takes no
    /// room, so the column of tabs has the whole height of the paper.
    func testTheFeedPaperFillsItsFrame() async throws {
        let model = AppModel(databaseURL: root.appendingPathComponent(".captures.sqlite"), wikiPath: root.path, preferences: temporaryDefaults())
        let suite = "piper-paper-frame-tests-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let paper = FeedPaperModel(model: model, defaults: defaults)
        let desk = PaperDesk(model: model, defaults: defaults)
        let controller = FeedPaperController(model: model, paper: paper, desk: desk,
                                             frame: NSRect(origin: .zero, size: FeedPaperController.paperSize))
        let window = try XCTUnwrap(controller.window as? PaperWindow)
        window.setPaperFrame(NSRect(x: 100, y: 100, width: 560, height: 700), display: true)
        window.contentView?.layoutSubtreeIfNeeded()
        try await waitFor("The paper takes the height of its frame.") {
            window.contentView?.layoutSubtreeIfNeeded()
            return paper.paperHeight == 700
        }
    }

    // MARK: - Open Paper Restoration

    func testReopenRestoresAllSixPaperKindsWithViewersURLsAndPruneProtection() throws {
        let suite = "piper-restore-all-kinds-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let dbURL = root.appendingPathComponent(".piper.sqlite")
        let feedURL = "https://harbor.example/feed.xml"
        let oldDate = Date().addingTimeInterval(-45 * 86_400)
        let articleURL1 = try XCTUnwrap(URL(string: "https://harbor.example/one"))
        let articleURL2 = try XCTUnwrap(URL(string: "https://harbor.example/two"))
        let draftFolder = root.appendingPathComponent("draft-work")
        try FileManager.default.createDirectory(at: draftFolder, withIntermediateDirectories: true)

        let session: AgentSession
        do {
            let seedDB = try PiperDatabase(url: dbURL)
            try seedDB.saveFeed(Feed(id: feedURL, title: "Harbor", nextFetch: .distantFuture).record)
            try seedDB.saveArticle(
                Article(id: "a-unread", feedID: feedURL, url: articleURL1.absoluteString,
                        title: "First Harbor Post", summary: "", published: oldDate, arrived: oldDate, state: .unread).record,
                initialState: .unread, dateArrived: oldDate
            )
            try seedDB.saveArticle(
                Article(id: "a-old-read", feedID: feedURL, url: articleURL2.absoluteString,
                        title: "Old Read Harbor Post", summary: "", published: oldDate, arrived: oldDate, state: .unread).record,
                initialState: .unread, dateArrived: oldDate
            )

            session = AgentSession(folder: root.path, agentID: "claude-code")
            let storage = DatabaseSessionStorage(database: seedDB)
            try storage.saveSession(id: session.id, folder: session.folder,
                                    updatedAt: oldDate, data: try JSONEncoder().encode(session.snapshot))
            seedDB.close()
        }

        let plainNoteID: String
        let linkNoteID: String
        let browserID = UUID()
        let navigatedURL = try XCTUnwrap(URL(string: "https://tides.example/log"))

        do {
            let model1 = AppModel(databaseURL: dbURL, wikiPath: root.path, preferences: defaults)
            let desk1 = PaperDesk(model: model1, defaults: defaults)
            desk1.show()

            let plain = try model1.notes.add(body: "Dock checklist")
            plainNoteID = plain.id
            let link = try model1.notes.saveLink(url: try XCTUnwrap(URL(string: "https://links.example/guide")),
                                                 title: "Guide").note
            linkNoteID = link.id

            desk1.open(.note(plainNoteID))
            desk1.open(.note(linkNoteID))
            desk1.viewers.select(.editor, for: .note(linkNoteID))

            // Open unread article via ArticleActions (marks read in DB while keeping keptUnread).
            let unreadArticle = try XCTUnwrap(model1.feeds.article("a-unread"))
            model1.articleActions.openAsPaper(unreadArticle)
            // Mark 45-day-old article read first so keptUnread stays false, then open it on Web.
            model1.feeds.setArticleState(.read, ids: ["a-old-read"])
            desk1.open(.article("a-old-read"))
            model1.articleTabs.choose(.web, for: "a-old-read", url: articleURL2)

            XCTAssertTrue(model1.files.restoreFile("notes/journal.md"))
            desk1.open(.file)
            model1.files.showsFileSource = true

            desk1.open(.session(session.id))
            // Push the open session beyond the 500-session retention cap while it is open.
            if let db = model1.database {
                let storage = DatabaseSessionStorage(database: db)
                for index in 0..<502 {
                    let extra = AgentSession(folder: root.path, agentID: "claude-code")
                    try storage.saveSession(id: extra.id, folder: extra.folder,
                                            updatedAt: Date().addingTimeInterval(Double(index)),
                                            data: try JSONEncoder().encode(extra.snapshot))
                }
            }
            desk1.open(.newSession(draftFolder.path))

            desk1.open(.browser(id: browserID, initialURL: URL(string: "https://start.example")))
            let page = desk1.browsers.page(for: .paper(browserID), initialURL: URL(string: "https://start.example"))
            page.load(navigatedURL)

            // Focus the session paper, then simulate app deactivation (resignKey) before quit.
            desk1.open(.session(session.id))
            let sessionController = try XCTUnwrap(desk1.readers.first { $0.item == .session(session.id) })
            (sessionController.window as? PaperWindow)?.becomeKey()
            (sessionController.window as? PaperWindow)?.resignKey()

            desk1.willTerminate()
            // Closing windows after willTerminate() must not wipe saved open papers.
            for reader in desk1.readers { reader.window?.close() }
            desk1.hide()
        }

        // Reopen with a brand-new AppModel (which runs database.prune + SessionRunner prune) and PaperDesk.
        let model2 = AppModel(databaseURL: dbURL, wikiPath: root.path, preferences: defaults)
        let desk2 = PaperDesk(model: model2, defaults: defaults)
        defer { desk2.hide() }
        desk2.show()

        XCTAssertEqual(desk2.readers.map(\.item), [
            .note(plainNoteID),
            .note(linkNoteID),
            .article("a-unread"),
            .article("a-old-read"),
            .file,
            .session(session.id),
            .newSession(draftFolder.path),
            .browser(id: browserID, initialURL: navigatedURL)
        ])

        // Link note viewer restored.
        XCTAssertEqual(desk2.viewers.viewer(for: .note(linkNoteID), kind: .note(id: linkNoteID, hasURL: true)), .editor)

        // Two articles from the same site kept distinct tabs, read state, and keptUnread.
        XCTAssertEqual(model2.articleTabs.tab(for: "a-unread", url: articleURL1), .reader)
        XCTAssertEqual(model2.articleTabs.tab(for: "a-old-read", url: articleURL2), .web)
        XCTAssertEqual(model2.articleTabs.openingTab(for: try XCTUnwrap(URL(string: "https://harbor.example/third"))), .web)
        XCTAssertTrue(desk2.paper.marks.keptUnread.contains("a-unread"))
        XCTAssertFalse(desk2.paper.marks.keptUnread.contains("a-old-read"))
        XCTAssertEqual(model2.feeds.article("a-unread")?.state, .read)
        XCTAssertEqual(model2.feeds.article("a-old-read")?.state, .read)

        // File restored immediately before background scan finishes, with Source mode intact.
        XCTAssertEqual(model2.files.currentDocument?.id, "notes/journal.md")
        XCTAssertTrue(desk2.paper.marks.isOpenFile("notes/journal.md"))
        XCTAssertTrue(model2.files.showsFileSource)

        // Navigated browser URL shows in Today Incomplete.
        let todayRows = desk2.paper.router.children(of: .today)
        let browserRow = try XCTUnwrap(todayRows.first { $0.id == .browser(browserID) })
        XCTAssertEqual(browserRow.title, "tides.example")
        XCTAssertEqual(browserRow.section, "Incomplete")

        // Focused session paper survived resignKey before quit.
        XCTAssertEqual(desk2.paper.marks.focusedPaper, .session(session.id))
        XCTAssertEqual(model2.selectedSession, session.id)
    }

    func testReopenPreservesCascadeSlotCustomClampedFrameClosedRemovalAndFeedFocus() throws {
        let suite = "piper-restore-frames-focus-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let screen = try XCTUnwrap(NSScreen.main?.visibleFrame)
        let dbURL = root.appendingPathComponent(".piper-frames.sqlite")
        let n1ID: String
        let n2ID: String
        let n3ID: String
        let n4ID: String
        let slot1Frame: NSRect
        let customFrame = NSRect(x: screen.minX + 120, y: screen.minY + 120, width: 500, height: 460)
        let disconnectedScreenFrame = NSRect(x: screen.maxX + 1200, y: screen.minY + 140, width: 500, height: 460)
        let expectedClamped = PaperPlacement.clamp(disconnectedScreenFrame, to: NSScreen.screens.map(\.visibleFrame),
                                                   minimum: ReaderPaperController.Metrics.minimumSize)

        do {
            let model1 = AppModel(databaseURL: dbURL, wikiPath: root.path, preferences: defaults)
            let desk1 = PaperDesk(model: model1, defaults: defaults)
            desk1.show()

            n1ID = try model1.notes.add(body: "First").id
            n2ID = try model1.notes.add(body: "Second").id
            n3ID = try model1.notes.add(body: "Third").id
            n4ID = try model1.notes.add(body: "Fourth").id

            desk1.open(.note(n1ID))
            desk1.open(.note(n2ID))
            desk1.open(.note(n3ID))
            desk1.open(.note(n4ID))

            slot1Frame = desk1.readers[1].targetPaperFrame

            // Close the first paper so n2 stays untouched at cascade slot 1.
            desk1.readers[0].window?.close()
            XCTAssertEqual(desk1.readers.map(\.item), [.note(n2ID), .note(n3ID), .note(n4ID)])

            // Move and resize n3 to a custom frame on screen.
            let thirdWindow = try XCTUnwrap(desk1.readers[1].window as? PaperWindow)
            thirdWindow.setPaperFrame(customFrame, display: true)

            // Focus the feed paper before quitting.
            (desk1.feedWindow as? PaperWindow)?.becomeKey()
            desk1.willTerminate()
            desk1.hide()
        }

        // Simulate n4 having been saved on an external display that was disconnected while Piper was closed.
        var saved = OpenPapers.restore(from: defaults)
        saved.entries[2].frame = NSStringFromRect(disconnectedScreenFrame)
        saved.save(to: defaults)

        let model2 = AppModel(databaseURL: dbURL, wikiPath: root.path, preferences: defaults)
        let desk2 = PaperDesk(model: model2, defaults: defaults)
        defer { desk2.hide() }
        desk2.show()

        // Closed n1 did not come back; n2 kept untouched cascade slot 1; n3 kept custom frame; n4 clamped onto screen.
        XCTAssertEqual(desk2.readers.map(\.item), [.note(n2ID), .note(n3ID), .note(n4ID)])
        XCTAssertEqual(desk2.readers[0].paperFrame, slot1Frame)
        XCTAssertEqual(desk2.readers[1].paperFrame, customFrame)
        let restoredFourth = try XCTUnwrap(desk2.readers[2].paperFrame)
        XCTAssertEqual(restoredFourth.size, disconnectedScreenFrame.size)
        XCTAssertEqual(restoredFourth.minY, expectedClamped.minY)
        XCTAssertTrue(NSScreen.screens.contains { $0.visibleFrame.contains(restoredFourth) })

        // Feed paper had focus when Piper closed, so no reader paper stole focus.
        XCTAssertNil(desk2.paper.marks.focusedPaper)
        XCTAssertTrue(desk2.paper.marks.feedFocused)
        XCTAssertNil(OpenPapers.restore(from: defaults).focusedIndex)
    }

    func testReopenSkipsDeletedItemsAndPrunesStaleEntriesWithoutFallbackFiles() throws {
        let suite = "piper-restore-deleted-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let dbURL = root.appendingPathComponent(".piper-deleted.sqlite")
        let doomedFile = root.appendingPathComponent("notes/doomed.md")
        try Data("# Doomed\n".utf8).write(to: doomedFile)
        let doomedFolder = root.appendingPathComponent("gone-folder")
        try FileManager.default.createDirectory(at: doomedFolder, withIntermediateDirectories: true)

        let survivingNoteID: String
        let deletedSession = AgentSession(folder: root.path, agentID: "claude-code")
        let browserID = UUID()

        do {
            let seedDB = try PiperDatabase(url: dbURL)
            try seedDB.saveFeed(Feed(id: "https://gone.example/feed", title: "Gone", nextFetch: .distantFuture).record)
            try seedDB.saveArticle(
                Article(id: "a-gone", feedID: "https://gone.example/feed", url: "https://gone.example/1",
                        title: "Gone Article", summary: "", published: nil, arrived: Date()).record
            )
            let storage = DatabaseSessionStorage(database: seedDB)
            try storage.saveSession(id: deletedSession.id, folder: deletedSession.folder,
                                    updatedAt: Date(), data: try JSONEncoder().encode(deletedSession.snapshot))
            seedDB.close()
        }

        let deletedNoteID: String
        do {
            let model1 = AppModel(databaseURL: dbURL, wikiPath: root.path, preferences: defaults)
            let desk1 = PaperDesk(model: model1, defaults: defaults)
            desk1.show()

            deletedNoteID = try model1.notes.add(body: "Delete me").id
            survivingNoteID = try model1.notes.add(body: "Keep me").id

            desk1.open(.note(deletedNoteID))
            desk1.open(.article("a-gone"))
            XCTAssertTrue(model1.files.restoreFile("notes/doomed.md"))
            desk1.open(.file)
            desk1.open(.session(deletedSession.id))
            desk1.open(.newSession(doomedFolder.path))
            desk1.open(.note(survivingNoteID))

            desk1.willTerminate()
            desk1.hide()
        }

        // Inject a browser entry with a disallowed scheme alongside the items about to be deleted.
        var saved = OpenPapers.restore(from: defaults)
        saved.entries.append(OpenPapers.Entry(item: .browser(id: browserID, url: URL(string: "javascript:alert(1)"))))
        saved.save(to: defaults)

        // Delete backing records and disk paths while Piper is closed.
        do {
            let editDB = try PiperDatabase(url: dbURL)
            try editDB.deleteNote(id: deletedNoteID)
            try editDB.deleteArticle(id: "a-gone")
            try editDB.deleteSession(id: deletedSession.id.uuidString)
            editDB.close()
        }
        try FileManager.default.removeItem(at: doomedFile)
        try FileManager.default.removeItem(at: doomedFolder)

        let model2 = AppModel(databaseURL: dbURL, wikiPath: root.path, preferences: defaults)
        let desk2 = PaperDesk(model: model2, defaults: defaults)
        defer { desk2.hide() }
        desk2.show()

        // Only the surviving note and sanitized browser paper restored; notes/journal.md did not open as a fallback file paper.
        XCTAssertEqual(desk2.readers.map(\.item), [
            .note(survivingNoteID),
            .browser(id: browserID, initialURL: nil)
        ])
        XCTAssertFalse(desk2.paper.marks.open.contains(.file))

        let pruned = OpenPapers.restore(from: defaults)
        XCTAssertEqual(pruned.entries.map(\.item), [
            .note(survivingNoteID),
            .browser(id: browserID, url: nil)
        ])
    }

    func testBrowserPaperIdentityMatchesAcrossInitialURLAndTodayActivation() throws {
        let suite = "piper-browser-identity-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let model = AppModel(databaseURL: root.appendingPathComponent(".piper-browser.sqlite"),
                             wikiPath: root.path, preferences: defaults)
        let desk = PaperDesk(model: model, defaults: defaults)
        defer { desk.hide() }
        desk.show()

        let id = UUID()
        let url = try XCTUnwrap(URL(string: "https://harbor.example/chart"))
        let withURL = PaperItem.browser(id: id, initialURL: url)
        let withoutURL = PaperItem.browser(id: id, initialURL: nil)

        XCTAssertEqual(withURL.identity(in: model), withoutURL)
        XCTAssertEqual(withoutURL.identity(in: model), withoutURL)

        desk.open(withURL)
        XCTAssertEqual(desk.readers.count, 1)
        XCTAssertTrue(desk.paper.marks.isOpen(withoutURL))

        // Activating the browser row from Today opens `.browser(id: id, initialURL: nil)` and focuses the existing paper.
        desk.open(.note(try model.notes.add(body: "Other").id))
        XCTAssertEqual(desk.readers.count, 2)
        desk.paper.openFile(.browser(id: id))
        XCTAssertEqual(desk.readers.count, 2)
        XCTAssertEqual(desk.paper.marks.focusedPaper, withURL)
    }
}
