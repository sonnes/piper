import Feeds
import Notes
import PiperDatabase
import Vault
import XCTest
@testable import Piper

@MainActor
final class CommandPalettePromptTests: XCTestCase {

    func testEnteringExitingAndRefusalState() {
        let state = PaletteState()
        let prompt = PalettePrompt(kind: .addFeed, title: "Add Feed", placeholder: "https://example.com/feed.xml")
        state.enter(prompt)
        XCTAssertEqual(state.activePrompt, prompt)
        XCTAssertEqual(state.query, "")
        XCTAssertNil(state.refusal)

        state.updateQuery("not-a-url")
        state.refuse("Enter a valid http or https feed URL.")
        XCTAssertEqual(state.refusal, "Enter a valid http or https feed URL.")
        // Backspace on non-empty query does not exit prompt.
        XCTAssertFalse(state.handleBackspace())
        XCTAssertEqual(state.activePrompt, prompt)

        // Updating query clears refusal.
        state.updateQuery("")
        XCTAssertNil(state.refusal)
        // Backspace on empty query exits prompt.
        XCTAssertTrue(state.handleBackspace())
        XCTAssertNil(state.activePrompt)

        // Escape exits prompt without dismissing; second Escape returns false to dismiss.
        state.enter(prompt)
        state.updateQuery("draft")
        XCTAssertTrue(state.handleEscape())
        XCTAssertNil(state.activePrompt)
        XCTAssertEqual(state.query, "")
        XCTAssertFalse(state.handleEscape())
    }

    func testGoToFileReturnsFTS5AndDiskResults() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("piper-palette-tests-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let database = try PiperDatabase(url: root.appendingPathComponent("piper.sqlite"))
        try database.saveFeed(FeedRecord(id: "https://example.com/rss", title: "Example"))
        try database.saveNote(NoteRecord(id: "n1", folder: "Notes", title: "Harbor Schedule", body: "Tide tables for Thursday"))
        try database.saveArticle(ArticleRecord(articleID: "a1", feedID: "https://example.com/rss", uniqueID: "u1",
                                               title: "Harbor Guide", url: "https://example.com/harbor"))

        let diskFiles = [makeFile("# Harbor Notes\n", path: "Harbor.md")]
        let folders = [Node(id: .today, title: "Today", kind: .folder)]

        let results = PaletteResults.goToFile("Harbor", database: database, files: diskFiles, folders: folders, recent: [])
        let hitIDs = Set(results.hits.map(\.id))
        XCTAssertTrue(hitIDs.contains("hit:note:n1"))
        XCTAssertTrue(hitIDs.contains("hit:article:a1"))
        XCTAssertEqual(results.files.map(\.id), ["file:Harbor.md"])

        let empty = PaletteResults.goToFile("", database: database, files: diskFiles, folders: folders, recent: ["Harbor.md"])
        XCTAssertEqual(empty.files.map(\.id), ["file:Harbor.md"])
        XCTAssertTrue(empty.folders.contains { $0.id == "action:new-browser" })
    }
}
