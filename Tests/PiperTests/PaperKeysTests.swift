import AppKit
import XCTest
@testable import Piper

/// The keyboard of the papers: the number keys, the key table of a paper window, and the hint strip.
@MainActor
final class PaperKeysTests: XCTestCase {

    // MARK: - Step

    func testTheCursorStartsAtAnEndAndStopsAtTheLastRow() {
        let rows: [NodeID] = [.today, .notes, .feeds]
        XCTAssertEqual(rows.step(from: nil, by: 1), rows.first)
        XCTAssertEqual(rows.step(from: nil, by: -1), rows.last)
        XCTAssertEqual(rows.step(from: rows[1], by: 1), rows[2])
        XCTAssertEqual(rows.step(from: rows.last, by: 1), rows.last)
        XCTAssertEqual(rows.step(from: rows.first, by: -1), rows.first)
        XCTAssertNil([NodeID]().step(from: nil, by: 1))
    }

    // MARK: - Number Keys

    func testFixedTabsPrecedeMountedFolders() {
        let tabs = PaperTab.column(folders: ["/notes", "/talks"], showsAgents: false)
        XCTAssertEqual(tabs, [.today, .notes, .feeds, .folder("/notes"), .folder("/talks")])
        XCTAssertEqual(PaperTab.number(of: .today, in: tabs), 1)
        XCTAssertEqual(PaperTab.number(of: .notes, in: tabs), 2)
        XCTAssertEqual(PaperTab.number(of: .feeds, in: tabs), 3)
        XCTAssertEqual(PaperTab.number(of: .folder("/notes"), in: tabs), 4)
        XCTAssertNil(PaperTab.number(of: .agents, in: tabs))
        let withAgents = PaperTab.column(folders: ["/notes"], showsAgents: true)
        XCTAssertEqual(withAgents, [.today, .notes, .feeds, .agents, .folder("/notes")])
        XCTAssertEqual(PaperTab.number(of: .agents, in: withAgents), 4)
        XCTAssertEqual(PaperTab.number(of: .folder("/notes"), in: withAgents), 5)
    }

    // MARK: - Scroll

    func testAScrollStopsAtTheTopAndTheBottomOfTheContent() {
        XCTAssertEqual(PaperScroll.offset(100, by: 40, content: 1000, visible: 400), 140)
        XCTAssertEqual(PaperScroll.offset(20, by: -40, content: 1000, visible: 400), 0)
        XCTAssertEqual(PaperScroll.offset(580, by: 40, content: 1000, visible: 400), 600)
        XCTAssertEqual(PaperScroll.offset(0, by: 40, content: 300, visible: 400), 0, "Short content does not scroll.")
    }

    func testAPageMovesMostOfTheVisibleHeight() {
        XCTAssertEqual(PaperScroll.pageHeight(visible: 800), 680)
    }

    func testPageUpAndPageDownMatchTheirKeys() throws {
        XCTAssertTrue(CommandKey.pageDown.matches(try event("\u{F72D}", [])))
        XCTAssertTrue(CommandKey.pageUp.matches(try event("\u{F72C}", [])))
        XCTAssertFalse(CommandKey.pageDown.matches(try event("\u{F72C}", [])))
        XCTAssertEqual(CommandKey.pageDown.glyph, "⇟")
    }

    // MARK: - Key Table

    func testTheWindowRunsTheFirstKeyThatIsOn() throws {
        var ran: [String] = []
        let window = PaperWindow(paperSize: NSSize(width: 600, height: 560), minimumPaperSize: ReaderPaperController.Metrics.minimumSize)
        window.keys = {
            [PaperKey(key: .escape, title: "back to the list", isOn: { false }) { ran.append("index") },
             PaperKey(key: .escape, title: "clear the selection") { ran.append("selection") },
             PaperKey(key: .escape, title: "end the search") { ran.append("search") }]
        }
        window.keyDown(with: try event("\u{1B}"))
        window.cancelOperation(nil)
        XCTAssertEqual(ran, ["selection", "selection"])
    }

    func testATextViewKeepsThePlainKeysButNotTheKeysThatWorkInText() throws {
        var ran: [String] = []
        let window = PaperWindow(paperSize: NSSize(width: 600, height: 560), minimumPaperSize: ReaderPaperController.Metrics.minimumSize)
        window.keys = {
            [PaperKey(key: CommandKey("k", []), title: "keep") { ran.append("keep") },
             PaperKey(key: CommandKey("3"), title: "tab", inText: true) { ran.append("tab") }]
        }
        let text = NSTextView(frame: NSRect(x: 0, y: 0, width: 100, height: 20))
        window.contentView?.addSubview(text)
        XCTAssertTrue(window.makeFirstResponder(text))
        XCTAssertTrue(window.editsText)
        XCTAssertTrue(window.performKeyEquivalent(with: try event("3", [.command])))
        window.keyDown(with: try event("k"))
        XCTAssertEqual(ran, ["tab"])
        XCTAssertTrue(window.perform(CommandKey("k", [])), "The reader page sends its letters past the focus.")
        XCTAssertEqual(ran, ["tab", "keep"])
    }

    // MARK: - Hints

    func testTheHintStripListsExactlyTheKeysThatAreOn() {
        var selected = false
        let table = [
            PaperKey(key: .up, title: "move") {},
            PaperKey(key: .down, title: "move") {},
            PaperKey(key: CommandKey("k", []), title: "keep", isOn: { selected }) {},
            PaperKey(key: CommandKey("e", []), title: "done", isOn: { selected }) {},
            PaperKey(key: .space, title: "done", isOn: { selected }) {},
            PaperKey(key: CommandKey("b", []), title: "open in browser") {}
        ] + (1...4).map { PaperKey(key: CommandKey(String($0), []), title: "lens") {} }
            + (3...5).map { PaperKey(key: CommandKey(String($0)), title: "tab") {} }
        XCTAssertEqual(Hint.hints(table), [
            Hint(keys: ["↑", "↓"], label: "move"), Hint(keys: ["B"], label: "open in browser"),
            Hint(keys: ["1–4"], label: "lens"), Hint(keys: ["⌘3–5"], label: "tab")
        ])
        selected = true
        XCTAssertEqual(Hint.hints(table).map(\.label), ["move", "keep", "done", "open in browser", "lens", "tab"])
        XCTAssertEqual(Hint.hints(table)[2].keys, ["E", "Space"])
    }

    /// A narrow screen drops hints from the end, down to one.
    func testTheHintStripTriesFewerHintsFromTheEnd() {
        XCTAssertEqual(Hint.fittingCounts(3), [3, 2, 1])
        XCTAssertEqual(Hint.fittingCounts(0), [0])
    }

    private func event(_ characters: String, _ modifiers: NSEvent.ModifierFlags = []) throws -> NSEvent {
        try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0, windowNumber: 0,
                                       context: nil, characters: characters, charactersIgnoringModifiers: characters,
                                       isARepeat: false, keyCode: 0))
    }
}
