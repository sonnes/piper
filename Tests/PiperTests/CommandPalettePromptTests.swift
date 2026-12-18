import Feeds
import Notes
import PiperDatabase
import Vault
import XCTest
@testable import Piper

@MainActor
final class CommandPalettePromptTests: XCTestCase {

    /// The palette stays inside the visible part of the screen, also over a window at its edge.
    func testThePaletteStaysOnTheScreen() {
        let size = CommandPaletteController.Metrics.size
        let visible = NSRect(x: 0, y: 0, width: 1440, height: 875)
        let middle = CommandPaletteController.origin(over: NSRect(x: 400, y: 200, width: 640, height: 600), visible: visible)
        XCTAssertEqual(middle.x, 720 - size.width / 2)
        let corner = CommandPaletteController.origin(over: NSRect(x: 1300, y: -300, width: 400, height: 400), visible: visible)
        XCTAssertEqual(corner.x, visible.maxX - size.width)
        XCTAssertEqual(corner.y, visible.minY)
    }

    /// Add Feed keeps the home page of the site that the reader typed.
    func testTheSiteHomeIsTheOriginOfTheAddress() {
        XCTAssertEqual(PaletteResults.siteHome("example.com/blog"), "https://example.com")
        XCTAssertEqual(PaletteResults.siteHome("http://localhost:8080/feed.xml"), "http://localhost:8080")
        XCTAssertNil(PaletteResults.siteHome(""))
        XCTAssertNil(PaletteResults.siteHome("ftp://example.com"))
    }

    /// Go to File lists the subfolders of the open folder.
    func testGoToFileListsTheSubfoldersOfTheOpenFolder() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("piper-palette-folders-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("Talks/2026"), withIntermediateDirectories: true)
        try Data("# One\n".utf8).write(to: root.appendingPathComponent("Talks/2026/one.md"))
        defer { try? FileManager.default.removeItem(at: root) }
        let model = AppModel(databaseURL: root.appendingPathComponent(".captures.sqlite"), wikiPath: root.path,
                             preferences: temporaryDefaults())
        model.library.reload()
        try await waitFor("The scan finds the folders.") { model.library.folders.contains("Talks/2026") }
        let paper = FeedPaperModel(model: model, defaults: temporaryDefaults())
        let nodes = paper.allFolderNodes()
        let talks = nodes.first { $0.id == .disk(root: model.library.wikiPath, relative: "Talks/2026") }
        XCTAssertEqual(talks?.title, "2026")
        XCTAssertEqual(talks?.subtitle, root.lastPathComponent + "/Talks")
    }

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

    func testAddFeedListsSuggestionsAndImportsWhenEmptyAndDiscoveredFeedsWhenQuerying() {
        let suggestion = Suggestion(host: "jvns.ca", feedURL: "https://jvns.ca/atom.xml", title: "Julia Evans", visits: 9, score: 12)
        let empty = PaletteResults.addFeed("", discovered: [], suggestions: [suggestion]) { _ in false }
        XCTAssertEqual(empty.suggestions.map(\.id), ["suggestion:jvns.ca"])
        XCTAssertEqual(empty.imports.map(\.id), ["import:netNewsWire", "import:opmlFile"])
        XCTAssertTrue(empty.discovered.isEmpty)

        let found = [
            FeedDiscovery.Found(url: "https://jvns.ca/atom.xml", title: "Julia Evans", format: "Atom", articles: 20),
            FeedDiscovery.Found(url: "https://jvns.ca/til/feed.xml", title: "TIL", format: "RSS", articles: 10)
        ]
        let queried = PaletteResults.addFeed("jvns.ca", discovered: found, suggestions: [suggestion]) {
            $0 == "https://jvns.ca/atom.xml"
        }
        XCTAssertTrue(queried.suggestions.isEmpty)
        XCTAssertTrue(queried.imports.isEmpty)
        XCTAssertEqual(queried.discovered.map(\.id), ["discovered:https://jvns.ca/atom.xml", "discovered:https://jvns.ca/til/feed.xml"])
        if case .discoveredFeed(_, let subscribed) = queried.discovered.first {
            XCTAssertTrue(subscribed)
        } else {
            XCTFail("Expected discovered feed row")
        }

        XCTAssertTrue(PaletteResults.looksLikeFeedCandidate("jvns.ca"))
        XCTAssertTrue(PaletteResults.looksLikeFeedCandidate("https://daringfireball.net/feeds/main"))
        XCTAssertFalse(PaletteResults.looksLikeFeedCandidate("not a domain"))
        XCTAssertFalse(PaletteResults.looksLikeFeedCandidate("plainword"))
    }
}
