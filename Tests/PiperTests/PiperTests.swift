import XCTest
import Yams
@testable import Piper
import PiperCore
import Notes
import PiperDatabase
import Vault

final class PiperTests: XCTestCase {
    private var folder: URL!
    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("piper-tests-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try FileManager.default.removeItem(at: folder) }

    func testGestureRejectsTypingAndHeldShift() {
        var gesture = ShiftGesture()
        XCTAssertFalse(gesture.shift(down: true, time: 0, otherModifier: false))
        XCTAssertFalse(gesture.shift(down: false, time: 0.08, otherModifier: false))
        XCTAssertFalse(gesture.shift(down: true, time: 0.15, otherModifier: false))
        XCTAssertTrue(gesture.shift(down: false, time: 0.20, otherModifier: false))
        XCTAssertFalse(gesture.shift(down: true, time: 1, otherModifier: false))
        gesture.cancel()
        XCTAssertFalse(gesture.shift(down: false, time: 1.1, otherModifier: false))
        XCTAssertFalse(gesture.shift(down: true, time: 2, otherModifier: false))
        XCTAssertFalse(gesture.shift(down: false, time: 3, otherModifier: false))
        XCTAssertFalse(gesture.shift(down: true, time: 3.1, otherModifier: true))
    }

    @MainActor func testPersistenceUndoAndExactText() throws {
        let url = folder.appendingPathComponent("piper.sqlite")
        let database = try PiperDatabase(url: url)
        let store = NotesStore(database: database)
        let text = "  αβ\n\t`code`\n"
        XCTAssertNoThrow(try store.add(body: text))
        XCTAssertNoThrow(try store.add(body: "second"))
        XCTAssertEqual(store.notes.count, 2)
        store.undoManager.undo()
        XCTAssertEqual(store.notes.count, 1)
        XCTAssertEqual(NotesStore(database: try PiperDatabase(url: url)).notes[0].body, text)
        XCTAssertNoThrow(try store.add(body: "# literal heading"))
        XCTAssertEqual(store.notes.map(\.body).contains("# literal heading"), true)
    }

    // MARK: Frontmatter is optional

    func testFrontmatterIsReadWhenPresentAndAbsenceIsNotAProblem() {
        let raw = "---\ntype: Custom\ntitle: Test\ncustom: [a, b]\n---\nBody\n"
        let doc = makeFile(raw, path: "topics/test.md")
        XCTAssertNil(doc.frontmatterProblem)
        XCTAssertEqual(doc.title, "Test")
        XCTAssertEqual(doc.body, "Body\n")

        // A plain file is a file, not a problem.
        let plain = makeFile("Just text, no block.\n", path: "notes.md")
        XCTAssertNil(plain.frontmatterProblem)
        XCTAssertEqual(plain.body, "Just text, no block.\n")
        XCTAssertEqual(plain.title, "notes")

        XCTAssertNotNil(makeFile("---\ntitle: [broken\n---\ntext", path: "bad.md").frontmatterProblem)
    }

    func testAPathThatLeavesTheVaultThrows() throws {
        let vault = Vault(path: folder.path)
        XCTAssertThrowsError(try vault.containedURL("../../outside.md"))
    }
}
