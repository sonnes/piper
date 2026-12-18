import AppKit
import Carbon
import XCTest
@testable import Piper

@MainActor
final class CommandTests: XCTestCase {
    func testNoTwoCommandsShareAKey() {
        let keyed = Command.allCases.compactMap { command in command.key.map { (command, $0) } }
        for (index, first) in keyed.enumerated() {
            for second in keyed[(index + 1)...] {
                XCTAssertNotEqual(first.1, second.1, "\(first.0) and \(second.0) share \(first.1.glyph)")
            }
        }
        XCTAssertFalse(keyed.contains { $0.1 == CaptureShortcut.spaceKey }, "The capture hotkey shares a key with a command.")
    }

    func testTheGlyphAndTheNameListTheModifiersInMenuOrder() {
        XCTAssertEqual(CommandKey("n").glyph, "⌘N")
        XCTAssertEqual(CommandKey("n", [.command, .shift]).glyph, "⇧⌘N")
        XCTAssertEqual(CommandKey("c", [.command, .option]).name, "Option-Command-C")
        XCTAssertEqual(CommandKey("w", [.option, .control]).glyph, "⌃⌥W")
        XCTAssertEqual(CaptureShortcut.controlOptionSpace.glyph, "⌃⌥Space")
    }

    /// Today, Notes, and Feeds take the numbers of their tabs in the column.
    func testTodayNotesAndFeedsTakeTheNumbersOfTheirTabs() {
        let column = PaperTab.column(folders: ["/notes"], showsAgents: true)
        XCTAssertEqual(Command.today.key, CommandKey(String(PaperTab.number(of: .today, in: column) ?? 0)))
        XCTAssertEqual(Command.notes.key, CommandKey(String(PaperTab.number(of: .notes, in: column) ?? 0)))
        XCTAssertEqual(Command.notes.menu, .window)
        XCTAssertEqual(Command.feeds.key, CommandKey(String(PaperTab.number(of: .feeds, in: column) ?? 0)))
    }

    /// Command-1 shows Today and Command-2 shows Notes from every paper.
    func testCommandOneIsTodayAndCommandPIsGoToFile() throws {
        XCTAssertEqual(command(for: try event("1", [.command])), .today)
        XCTAssertEqual(command(for: try event("2", [.command])), .notes)
        XCTAssertEqual(command(for: try event("p", [.command])), .goToFile)
        XCTAssertEqual(command(for: try event("P", [.shift, .command])), .commandPalette)
        XCTAssertEqual(command(for: try event("K", [.shift, .command])), .markAllAsRead)
        XCTAssertEqual(command(for: try event("3", [.command])), .feeds)
        XCTAssertNil(command(for: try event("4", [.command])))
    }

    func testKeypadEnterIsReturnAndForwardDeleteIsDelete() throws {
        XCTAssertTrue(CommandKey.enter.matches(try event("\u{3}", [])))
        XCTAssertTrue(CommandKey.delete.matches(try event("\u{F728}", [])))
        XCTAssertFalse(CommandKey.enter.matches(try event("\r", [.shift])))
        XCTAssertEqual(CommandKey.up.shifted.glyph, "⇧↑")
    }

    func testEveryCommandIsInAMenuOrInThePaletteOrInAView() {
        let statusCommands = Command.statusMenu.joined()
        for command in Command.allCases where command.menu == nil && !statusCommands.contains(command) {
            XCTAssertEqual(command, .toggleFileSource, "\(command) has no place")
        }
        XCTAssertTrue(Command.find.isInPalette)
        XCTAssertFalse(Command.copy.isInPalette)
    }

    /// The palette offers a command only while the menu enables it.
    func testThePaletteOffersOnlyTheEnabledCommands() {
        let idle = Command.palette(in: Command.Context(editorHasFocus: false, showsFeedList: false))
        XCTAssertFalse(idle.contains(.markAllAsRead))
        XCTAssertFalse(idle.contains(.find))
        XCTAssertFalse(idle.contains(.deleteNote))
        XCTAssertTrue(idle.contains(.refresh))
        let noteFocused = Command.palette(in: Command.Context(editorHasFocus: false, showsFeedList: false, hasFocusedNote: true))
        XCTAssertTrue(noteFocused.contains(.deleteNote))
        let feedList = Command.palette(in: Command.Context(editorHasFocus: false, showsFeedList: true))
        XCTAssertTrue(feedList.contains(.markAllAsRead))
        XCTAssertTrue(idle.contains(.openLocation))
        XCTAssertTrue(idle.contains(.newBrowser))
        XCTAssertFalse(idle.contains(.reloadPage))
        XCTAssertFalse(idle.contains(.stopLoading))
        XCTAssertFalse(idle.contains(.savePage))
        let browser = Command.palette(in: Command.Context(
            editorHasFocus: false, showsFeedList: false,
            browserHasFocus: true, browserHasURL: true, browserIsLoading: true
        ))
        XCTAssertTrue(browser.contains(.find))
        XCTAssertTrue(browser.contains(.reloadPage))
        XCTAssertTrue(browser.contains(.stopLoading))
        XCTAssertTrue(browser.contains(.savePage))
        XCTAssertTrue(browser.contains(.copyLink))
        XCTAssertTrue(browser.contains(.openInDefaultBrowser))
        XCTAssertTrue(browser.contains(.zoomIn))
    }

    func testTheGlobalHotkeysTakeTheirCarbonKeysFromTheKeyTable() throws {
        let send = GlobalHotkey.carbon(try XCTUnwrap(Command.sendClipboard.key))
        XCTAssertEqual(send.keyCode, UInt32(kVK_ANSI_W))
        XCTAssertEqual(send.modifiers, UInt32(controlKey | optionKey))
        let capture = GlobalHotkey.carbon(CaptureShortcut.spaceKey)
        XCTAssertEqual(capture.keyCode, UInt32(kVK_Space))
        XCTAssertEqual(capture.modifiers, UInt32(controlKey | optionKey))
    }

    private func command(for event: NSEvent) -> Command? {
        Command.allCases.first { $0.key?.matches(event) == true }
    }

    private func event(_ characters: String, _ modifiers: NSEvent.ModifierFlags) throws -> NSEvent {
        try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0, windowNumber: 0,
                                       context: nil, characters: characters, charactersIgnoringModifiers: characters,
                                       isARepeat: false, keyCode: 0))
    }
}
