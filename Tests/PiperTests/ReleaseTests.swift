import AppKit
import Notes
import PiperCore
import PiperDatabase
import XCTest
@testable import Piper

@MainActor
final class ReleaseTests: XCTestCase {
    private var folder: URL!
    private var databaseURL: URL { folder.appendingPathComponent("piper.sqlite") }

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("piper-release-tests-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() async throws { try FileManager.default.removeItem(at: folder) }

    func testFreshAppHasOnlyNotesAndNoSeededContent() {
        let model = AppModel(databaseURL: databaseURL, wikiPath: folder.appendingPathComponent("Wiki").path, preferences: temporaryDefaults())
        XCTAssertEqual(model.notes.folders(), ["Notes"])
        XCTAssertTrue(model.notes.all().isEmpty)
        XCTAssertTrue(model.library.files.isEmpty)
        XCTAssertTrue(model.feeds.feeds.isEmpty)
        XCTAssertNotNil(model.feeds.savedFeed)
        XCTAssertFalse(FileManager.default.fileExists(atPath: model.library.wikiPath))
    }

    func testSelectionRangeUsesUTF16AndRejectsInvalidBounds() {
        let text = "a👋🏽你好\nend"
        XCTAssertEqual(CapturedSelection.substring(text, range: CFRange(location: 1, length: 6)), "👋🏽你好")
        XCTAssertEqual(CapturedSelection.substring(text, range: CFRange(location: 7, length: 4)), "\nend")
        for range in [CFRange(location: -1, length: 1), CFRange(location: 0, length: 0), CFRange(location: 0, length: -1), CFRange(location: 11, length: 1), CFRange(location: 1, length: Int.max), CFRange(location: Int.max, length: 1)] {
            XCTAssertNil(CapturedSelection.substring(text, range: range))
        }
    }

    func testNoteEditorSaveAfterDeleteFailsAndPreservesDraft() throws {
        let model = AppModel(databaseURL: databaseURL, wikiPath: folder.path, preferences: temporaryDefaults())
        let created = try model.notes.add(body: "original")
        let session = model.editNote(created)
        session.text = "unsaved edit"
        try model.notes.delete(id: created.id)
        XCTAssertFalse(model.saveNoteEdit(session))
        XCTAssertEqual(session.text, "unsaved edit")
        XCTAssertTrue(session.hasChanges)
        XCTAssertEqual(model.messages.last?.isError, true)
        XCTAssertTrue(model.noteEdits[session.id] === session)
    }
}
