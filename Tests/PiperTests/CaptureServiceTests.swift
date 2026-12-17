import Feeds
import Notes
import PiperDatabase
import XCTest
@testable import Piper

@MainActor
final class CaptureServiceTests: XCTestCase {

    private var folder: URL!
    private let page = URL(string: "https://www.example.dev/notes/wal?utm_source=feed")!
    private let otherPage = URL(string: "https://example.dev/notes/other")!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("capture-service-tests-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: folder) }

    private func makeStores() throws -> (NotesStore, FeedStore) {
        let database = try PiperDatabase(url: folder.appendingPathComponent("piper.sqlite"))
        return (NotesStore(database: database), FeedStore(database: database) { XCTFail("\($0)") })
    }

    func testACaptureOnAWebPageSavesToSavedFeedAndDeduplicates() throws {
        let (notes, feeds) = try makeStores()
        let first = try CaptureService.save(CapturedSelection(text: "", sourceURL: page.absoluteString, title: "WAL"), notes: notes, feeds: feeds)
        guard case .article(let id, isNew: true) = first else {
            return XCTFail("Expected new saved article")
        }
        XCTAssertEqual(feeds.articles(.saved).map(\.id), [id])

        let samePage = URL(string: "https://example.dev/notes/wal#intro")!
        let second = try CaptureService.save(CapturedSelection(text: "", sourceURL: samePage.absoluteString, title: "WAL"), notes: notes, feeds: feeds)
        XCTAssertEqual(second, .article(id, isNew: false))
        XCTAssertEqual(feeds.articles(.saved).count, 1)
    }

    func testACaptureOutsideABrowserIsANote() throws {
        let (notes, feeds) = try makeStores()
        guard case .note(let note) = try CaptureService.save(CapturedSelection(text: "a plain selection", sourceURL: nil), notes: notes, feeds: feeds) else {
            return XCTFail("Expected a plain note")
        }
        XCTAssertEqual(notes.note(id: note.id)?.body, "a plain selection")
        XCTAssertThrowsError(try CaptureService.save(CapturedSelection(text: "", sourceURL: nil), notes: notes, feeds: feeds))
    }

    func testAStoredShortcutReadsAsAShortcutOfSettings() {
        XCTAssertEqual(CaptureShortcut(stored: nil), .shiftShift)
        XCTAssertEqual(CaptureShortcut(stored: "Shift, Shift"), .shiftShift)
        XCTAssertEqual(CaptureShortcut(stored: "Control-Option-Space"), .controlOptionSpace)
        XCTAssertEqual(CaptureShortcut(stored: "Control-Option-C"), .controlOptionSpace)
        XCTAssertEqual(CaptureShortcut(stored: "Something Else"), .shiftShift)
    }

    func testACaptureWithPiperInFrontAsksForAnotherApp() throws {
        let (notes, feeds) = try makeStores()
        let messages = Messages()
        let service = CaptureService(notes: notes, feeds: feeds, messages: messages, shortcut: { .shiftShift }, isTrusted: { true })
        service.capture(frontmost: nil)
        XCTAssertEqual(messages.last?.text, "Select text in another app first")
        service.capture(frontmost: .current)
        XCTAssertEqual(messages.last?.text, "Select text in another app first")
        XCTAssertTrue(notes.all().isEmpty)
    }

    func testACaptureAfterARevokeChecksTheAccessAgain() throws {
        let (notes, feeds) = try makeStores()
        let messages = Messages()
        var trusted = true
        let service = CaptureService(notes: notes, feeds: feeds, messages: messages, shortcut: { .shiftShift }, isTrusted: { trusted })
        defer { service.stop() }
        service.start()
        XCTAssertTrue(service.isAccessibilityEnabled)
        XCTAssertFalse(service.waitsForAccessibility)

        trusted = false
        service.capture(frontmost: nil)
        XCTAssertEqual(messages.last?.text, "Enable Accessibility in Settings")
        XCTAssertFalse(service.isAccessibilityEnabled)
        XCTAssertTrue(service.waitsForAccessibility)

        trusted = true
        service.start()
        XCTAssertTrue(service.isAccessibilityEnabled)
        XCTAssertFalse(service.waitsForAccessibility)
    }
}
