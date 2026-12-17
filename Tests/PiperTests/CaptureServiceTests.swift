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

    private func makeStore() throws -> NotesStore {
        let database = try PiperDatabase(url: folder.appendingPathComponent("piper.sqlite"))
        return NotesStore(database: database)
    }

    func testACaptureOnAWebPageSavesAsLinkNoteAndDeduplicates() async throws {
        let notes = try makeStore()
        let first = try await CaptureService.save(CapturedSelection(text: "", sourceURL: page.absoluteString, title: "WAL"), notes: notes)
        guard case .link(let note, isNew: true, isTweet: false) = first else {
            return XCTFail("Expected new saved link note")
        }
        XCTAssertEqual(notes.all().map(\.id), [note.id])
        XCTAssertTrue(note.isLink)

        let samePage = URL(string: "https://example.dev/notes/wal#intro")!
        let second = try await CaptureService.save(CapturedSelection(text: "", sourceURL: samePage.absoluteString, title: "WAL"), notes: notes)
        guard case .link(let secondNote, isNew: false, isTweet: false) = second else {
            return XCTFail("Expected duplicate link note")
        }
        XCTAssertEqual(secondNote.id, note.id)
        XCTAssertEqual(notes.all().count, 1)
    }

    func testACaptureOutsideABrowserIsANote() async throws {
        let notes = try makeStore()
        guard case .note(let note) = try await CaptureService.save(CapturedSelection(text: "a plain selection", sourceURL: nil), notes: notes) else {
            return XCTFail("Expected a plain note")
        }
        XCTAssertEqual(notes.note(id: note.id)?.body, "a plain selection")
        XCTAssertEqual(notes.note(id: note.id)?.folder, "Notes")
        do {
            _ = try await CaptureService.save(CapturedSelection(text: "   ", sourceURL: nil), notes: notes)
            XCTFail("Expected empty selection to throw")
        } catch {
            XCTAssertEqual(error.localizedDescription, "Select text in another app first")
        }
    }

    func testSaveExternalLinkDeduplicatesWithoutClobberingExistingNote() async throws {
        let model = AppModel(databaseURL: folder.appendingPathComponent("model.sqlite"))
        let first = await model.saveExternalLink(url: page, title: "WAL")
        let saved = try XCTUnwrap(first)
        XCTAssertTrue(saved.isNew)
        XCTAssertEqual(model.messages.last?.text, "Saved")

        let samePage = URL(string: "http://example.dev/notes/wal/#section")!
        let secondResult = await model.saveExternalLink(url: samePage, title: "WAL Updated")
        let second = try XCTUnwrap(secondResult)
        XCTAssertFalse(second.isNew)
        XCTAssertEqual(second.note.id, saved.note.id)
        XCTAssertEqual(second.note.title, "WAL")
        XCTAssertEqual(model.notes.all().count, 1)
        XCTAssertEqual(model.messages.last?.text, "Already saved")
    }

    func testWebCapturePrefersSelectedTextOverPageTextAndCapsLength() async throws {
        let notes = try makeStore()
        let selected = String(repeating: "a", count: CaptureService.pageTextLimit + 50)
        _ = try await CaptureService.save(
            CapturedSelection(text: selected, sourceURL: page.absoluteString, title: "WAL", pageText: "full page"),
            notes: notes
        )
        let cached = try XCTUnwrap(try notes.pageText(for: page))
        XCTAssertEqual(cached.count, CaptureService.pageTextLimit)

        _ = try await CaptureService.save(
            CapturedSelection(text: "   ", sourceURL: otherPage.absoluteString, title: "Other", pageText: "full page body"),
            notes: notes
        )
        XCTAssertEqual(try notes.pageText(for: otherPage), "full page body")
    }

    func testSaveExternalLinkFetchesTweetOEmbedAndFallsBackToLink() async throws {
        let model = AppModel(databaseURL: folder.appendingPathComponent("tweets.sqlite"))
        let tweetURL = URL(string: "https://x.com/alice/status/123456789")!
        let embed = TweetOEmbed(
            authorName: "Alice",
            authorURL: "https://twitter.com/alice",
            html: "<blockquote><p>Hello world</p></blockquote>",
            text: "Hello world"
        )
        let savedResult = await model.saveExternalLink(url: tweetURL) { _ in embed }
        let saved = try XCTUnwrap(savedResult)
        XCTAssertTrue(saved.isNew)
        XCTAssertTrue(saved.isTweet)
        XCTAssertEqual(saved.note.title, "Alice")
        XCTAssertEqual(saved.note.body, "Hello world")
        XCTAssertEqual(saved.note.contentHTML, embed.html)
        XCTAssertEqual(saved.note.source, "Alice")
        XCTAssertEqual(try model.notes.pageText(for: tweetURL), "Hello world")
        XCTAssertEqual(model.messages.last?.text, "Saved tweet")

        let secondTweet = URL(string: "https://x.com/bob/status/987654321")!
        let fallbackResult = await model.saveExternalLink(url: secondTweet) { _ in nil }
        let fallback = try XCTUnwrap(fallbackResult)
        XCTAssertTrue(fallback.isNew)
        XCTAssertTrue(fallback.isTweet)
        XCTAssertEqual(fallback.note.url, secondTweet.absoluteString)
        XCTAssertNil(try model.notes.pageText(for: secondTweet))
    }

    func testAStoredShortcutReadsAsAShortcutOfSettings() {
        XCTAssertEqual(CaptureShortcut(stored: nil), .shiftShift)
        XCTAssertEqual(CaptureShortcut(stored: "Shift, Shift"), .shiftShift)
        XCTAssertEqual(CaptureShortcut(stored: "Control-Option-Space"), .controlOptionSpace)
        XCTAssertEqual(CaptureShortcut(stored: "Control-Option-C"), .controlOptionSpace)
        XCTAssertEqual(CaptureShortcut(stored: "Something Else"), .shiftShift)
    }

    func testACaptureWithPiperInFrontAsksForAnotherApp() throws {
        let notes = try makeStore()
        let messages = Messages()
        let service = CaptureService(notes: notes, messages: messages, shortcut: { .shiftShift }, isTrusted: { true })
        service.capture(frontmost: nil)
        XCTAssertEqual(messages.last?.text, "Select text in another app first")
        service.capture(frontmost: .current)
        XCTAssertEqual(messages.last?.text, "Select text in another app first")
        XCTAssertTrue(notes.all().isEmpty)
    }

    func testACaptureAfterARevokeChecksTheAccessAgain() throws {
        let notes = try makeStore()
        let messages = Messages()
        var trusted = true
        let service = CaptureService(notes: notes, messages: messages, shortcut: { .shiftShift }, isTrusted: { trusted })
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
