import AppKit
@testable import Feeds
import Notes
import PiperDatabase
import Vault
import XCTest
@testable import Piper

/// The verbs of Today: Favorite, Read with Undo, File, Delete, and the selection of several rows.
@MainActor
final class TodayModelTests: XCTestCase {

    private var root: URL!
    private var model: AppModel!
    private var today: TodayModel!

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("piper-today-tests-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("Talks"), withIntermediateDirectories: true)
        try "# Harbor talk\n".write(to: root.appendingPathComponent("Talks/harbor-talk.md"), atomically: true, encoding: .utf8)
        let database = try PiperDatabase(url: root.appendingPathComponent("piper.sqlite"))
        try database.saveFeed(Feed(id: "https://f.example/feed", title: "Fieldstone Weekly", nextFetch: .distantFuture).record)
        try database.insertOrUpdateArticles(["one", "two"].map {
            Article(id: $0, feedID: "https://f.example/feed", url: "https://f.example/\($0)", title: "Post \($0)",
                    summary: "", published: Date(), arrived: Date()).record
        })
        model = AppModel(database: database, wikiPath: root.path, preferences: temporaryDefaults())
        model.library.reload()
        today = TodayModel(model: model)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: root)
    }

    private func note(_ text: String, folder: String = Note.defaultFolder) throws -> TodayItem {
        .note(try model.notes.add(body: text, folder: folder))
    }

    private func article(_ id: String) throws -> TodayItem {
        let article = try XCTUnwrap(model.feeds.article(id))
        return .article(article, feed: model.feeds.feed(article.feedID))
    }

    private func stored(_ item: TodayItem) -> Note? {
        item.note.flatMap { model.notes.note(id: $0.id) }
    }

    // MARK: - Layout & Feeds

    /// The first line of the capture field sits at its vertical center: the
    /// middle of the lowercase letters is as far from the top as from the bottom.
    func testTheFirstLineOfTheCaptureFieldIsAtItsCenter() {
        let field = FolderPaperView.Metrics.self
        let middle = CaptureEditor.Metrics.firstLineMiddle(textInset: field.composerInset)
        XCTAssertEqual(middle, field.composerHeight / 2, accuracy: 0.01)
        XCTAssertGreaterThan(field.composerInset.height, 0)
    }

    /// Hide in Today turns the feed off, so its articles leave Today, and offers Undo.
    func testHideInTodayTurnsTheFeedOffWithUndo() throws {
        let feed = "https://f.example/feed"
        XCTAssertEqual(today.list(lens: .all).groups.flatMap(\.items).count, 2)
        today.hideInToday(feed: feed)
        XCTAssertEqual(model.feeds.feed(feed)?.mode, .off)
        XCTAssertEqual(today.undo?.message, "Hid Fieldstone Weekly in Today")
        XCTAssertTrue(today.list(lens: .all).groups.isEmpty)
        today.runUndo()
        XCTAssertEqual(model.feeds.feed(feed)?.mode, .on)
        XCTAssertEqual(today.list(lens: .all).groups.flatMap(\.items).count, 2)
    }

    // MARK: - Link Notes

    /// A link note with an empty body sends, copies, and files its address in place of the empty body.
    func testALinkNoteWithAnEmptyBodyUsesItsAddress() throws {
        let link = TodayItem.note(try model.notes.add(title: "Harbor tides", body: "", url: "https://h.example/tides"))
        XCTAssertEqual(TodayModel.sendText(link), "https://h.example/tides")
        XCTAssertEqual(TodayModel.copyText(link), "https://h.example/tides")
        XCTAssertEqual(TodayModel.noteText(link, markdown: true), "[Harbor tides](https://h.example/tides)")

        let pasteboard = NSPasteboard.withUniqueName()
        today.copy([link], to: pasteboard)
        XCTAssertEqual(pasteboard.string(forType: .string), "https://h.example/tides")

        XCTAssertTrue(today.file([link], to: .folder(root: root.path, folder: "Talks")))
        let filed = try FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent("Talks").path)
            .filter { $0 != "harbor-talk.md" }
        XCTAssertEqual(filed.count, 1)
        let text = try String(contentsOf: root.appendingPathComponent("Talks").appendingPathComponent(filed[0]), encoding: .utf8)
        XCTAssertTrue(text.contains("[Harbor tides](https://h.example/tides)"), text)
    }

    /// A link note can save an empty body, because it keeps its address. A plain note needs text.
    func testALinkNoteCanSaveAnEmptyBody() throws {
        let link = NoteEditSession(note: try model.notes.add(body: "Quote", url: "https://h.example/tides"))
        link.text = ""
        XCTAssertTrue(link.canSave)
        let plain = NoteEditSession(note: try model.notes.add(body: "Plain"))
        plain.text = "  "
        XCTAssertFalse(plain.canSave)
    }

    /// Capture in the editor saves the quote as a note, and only a capture toast names the key of Today.
    func testCaptureInTheEditorSavesTheQuoteAsANote() throws {
        let before = model.notes.all().count
        model.files.captureQuote("Tides turn twice a day.")
        XCTAssertEqual(model.notes.all().count, before + 1)
        XCTAssertTrue(model.notes.all().contains { $0.body == "Tides turn twice a day." })
        XCTAssertEqual(model.messages.last?.text, "Saved to Notes")
        XCTAssertEqual(model.messages.last?.isCapture, true)
        model.messages.show("Copied")
        XCTAssertEqual(model.messages.last?.isCapture, false)
    }

    /// A link note with a body keeps its body.
    func testALinkNoteWithABodyUsesItsBody() throws {
        let link = TodayItem.note(try model.notes.add(body: "A quote.", url: "https://h.example/tides"))
        XCTAssertEqual(TodayModel.sendText(link), "A quote.")
        XCTAssertEqual(TodayModel.noteText(link, markdown: true), "A quote.")
    }

    // MARK: - Note Folders

    /// A new empty note folder is a Move To target, and it stays after Piper quits.
    func testAnEmptyNoteFolderStaysAndIsAMoveTarget() throws {
        let database = try PiperDatabase(url: root.appendingPathComponent("folders.sqlite"))
        let store = NotesStore(database: database)
        try store.addFolder("Notes/Empty")
        XCTAssertTrue(store.folders().contains("Notes/Empty"))

        let reopened = NotesStore(database: try PiperDatabase(url: root.appendingPathComponent("folders.sqlite")))
        XCTAssertEqual(reopened.folders(), ["Notes", "Notes/Empty"])

        try model.notes.addFolder("Notes/Later")
        XCTAssertTrue(today.fileTargets(query: "").contains(.noteFolder("Notes/Later")))
    }

    // MARK: - Row Time

    /// An article row shows the year only for an earlier year. The date is in the time zone of the calendar.
    func testTheRowTimeShowsTheYearOfAnEarlierYear() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "Asia/Kolkata"))
        let locale = Locale(identifier: "en_GB")
        let now = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-12-02T06:00:00Z"))
        func text(_ iso: String) throws -> String {
            RowTime.text(try XCTUnwrap(ISO8601DateFormatter().date(from: iso)), now: now, calendar: calendar, locale: locale)
        }
        XCTAssertEqual(try text("2026-12-01T15:00:00Z"), "1 Dec")
        XCTAssertEqual(try text("2025-02-27T12:00:00Z"), "27 Feb 2025")
        // 19:51 GMT on 28 Feb 2025 is 01:21 on 1 Mar 2025 in India.
        XCTAssertEqual(try text("2025-02-28T19:51:35Z"), "1 Mar 2025")
        XCTAssertEqual(try text("2026-12-02T04:30:00Z"), "10:00")
    }

    // MARK: - Favorite & Read

    func testToggleFavoriteTogglesAnArticleBetweenFavAndRead() throws {
        today.toggleFavorite([try article("one")])
        XCTAssertEqual(model.feeds.article("one")?.state, .fav)
        XCTAssertEqual(model.feeds.article("one")?.read, true)
        today.toggleFavorite([try article("one")])
        XCTAssertEqual(model.feeds.article("one")?.state, .read)
    }

    func testKFavoritesAnArticleAndEMarksItReadWithUndo() throws {
        let keys = PaperKey.articleKeys(actions: model.articleActions, toggleRead: { [today] in
            today!.toggleRead([.article($0, feed: nil)])
        }) { self.model.feeds.article("two") }
        XCTAssertEqual(keys.map(\.key), [CommandKey("k", []), CommandKey("e", []), CommandKey("b", [])])
        XCTAssertEqual(model.feeds.article("two")?.state, .unread)
        keys[1].run()
        XCTAssertEqual(model.feeds.article("two")?.read, true)
        XCTAssertEqual(today.undo?.message, "Marked read · 1 item")
        today.runUndo()
        XCTAssertEqual(model.feeds.article("two")?.read, false)
        keys[0].run()
        XCTAssertEqual(model.feeds.article("two")?.state, .fav)
        XCTAssertFalse(PaperKey.articleKeys(actions: model.articleActions, toggleRead: { _ in }) { nil }.contains { $0.isOn() })
    }

    func testOpenInBrowserOpensTheLinkAndMarksTheArticleRead() throws {
        var opened: [URL] = []
        model.articleActions.openURL = { opened.append($0) }
        let article = try XCTUnwrap(model.feeds.article("one"))
        XCTAssertFalse(article.read)
        model.articleActions.openInBrowser(article)
        XCTAssertEqual(opened, [URL(string: "https://f.example/one")!])
        XCTAssertEqual(model.feeds.article("one")?.read, true)
    }

    func testToggleReadOffersUndo() throws {
        today.toggleRead([try article("one")])
        XCTAssertEqual(model.feeds.article("one")?.read, true)
        XCTAssertEqual(today.undo?.message, "Marked read · 1 item")

        today.runUndo()
        XCTAssertNil(today.undo)
        XCTAssertEqual(model.feeds.article("one")?.read, false)
    }

    /// A subscribed feed article cannot be deleted from Today, while a note and a saved link note can.
    func testDeleteIgnoresSubscribedArticleAndRemovesNotesWithUndo() throws {
        let feedArticle = try article("one")
        XCTAssertFalse(TodayModel.canDelete(feedArticle))
        today.delete([feedArticle])
        XCTAssertNotNil(model.feeds.article("one"))
        XCTAssertNil(today.undo)

        let item = try note("Delete me")
        let saved = try model.notes.saveLink(url: try XCTUnwrap(URL(string: "https://example.com/saved")), title: "Saved").note
        let savedItem = TodayItem.note(saved)
        XCTAssertTrue(TodayModel.canDelete(item))
        XCTAssertTrue(TodayModel.canDelete(savedItem))

        today.delete([item, savedItem])
        XCTAssertNil(stored(item))
        XCTAssertNil(model.notes.note(id: saved.id))
        today.runUndo()
        XCTAssertNotNil(stored(item))
        XCTAssertNotNil(model.notes.note(id: saved.id))
    }

    func testEditUndoAndRedoGoThroughTheSameStackAsTheUndoButton() throws {
        let item = try note("Crane 3 is down")
        today.delete([item])
        model.undoManager.undo()
        XCTAssertNotNil(stored(item))
        model.undoManager.redo()
        XCTAssertNil(stored(item))
    }

    func testFeedPaperDeleteNoteAdvancesSelectionAndPreservesUnsavedEditsOnUndo() throws {
        let suite = "piper-delete-note-tests-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let first = try model.notes.add(body: "First draft")
        let second = try model.notes.add(body: "Second note")
        let paper = FeedPaperModel(model: model, defaults: defaults)
        paper.choose(.notes)
        paper.selectedNode = .note(first.id)

        let session = model.editNote(first)
        session.text = "First draft with unsaved typing"

        paper.deleteNote(id: first.id)

        XCTAssertNil(model.notes.note(id: first.id))
        XCTAssertEqual(paper.selectedNode, .note(second.id))
        XCTAssertEqual(paper.today.undo?.message, "Deleted 1 item")

        paper.today.runUndo()
        XCTAssertEqual(model.notes.note(id: first.id)?.body, "First draft with unsaved typing")
    }

    // MARK: - File

    func testFileIntoANoteFolderMovesNotes() throws {
        let item = try note("Lift order: north dock first")
        XCTAssertTrue(today.file([item], to: .noteFolder("Harbor")))
        XCTAssertEqual(stored(item)?.folder, "Harbor")
    }

    /// Before the fix, Piper said "Moved to Harbor" and the article did not move.
    func testFileIntoANoteFolderReportsAnArticleThatStays() throws {
        let story = try article("one")
        XCTAssertFalse(today.file([story], to: .noteFolder("Harbor")))
        XCTAssertEqual(model.messages.last?.isError, true)
        XCTAssertNotEqual(model.messages.last?.text, "Moved to Harbor")

        let item = try note("Lift order: north dock first")
        XCTAssertTrue(today.file([item, try article("two")], to: .noteFolder("Harbor")))
        XCTAssertEqual(stored(item)?.folder, "Harbor")
        XCTAssertEqual(model.messages.last?.text, "Moved 1 item to Harbor · 1 item stayed in Feeds")
    }

    func testFileIntoAFolderSavesANewFile() throws {
        let item = try note("Tide tables list heights, not currents.")
        XCTAssertTrue(today.file([item], to: .folder(root: root.path, folder: "Talks")))
        let text = try String(contentsOf: root.appendingPathComponent("Talks/tide-tables-list-heights-not-currents.md"), encoding: .utf8)
        XCTAssertEqual(text, "Tide tables list heights, not currents.\n")
        // A second file with the same name gets a number.
        XCTAssertTrue(today.file([try note("Tide tables list heights, not currents.")], to: .folder(root: root.path, folder: "Talks")))
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("Talks/tide-tables-list-heights-not-currents-2.md").path))
    }

    func testFileIntoAFileAddsToItsEnd() throws {
        XCTAssertTrue(today.file([try note("Use this in the Thursday talk."), try article("one")], to: .file("Talks/harbor-talk.md")))
        let text = try String(contentsOf: root.appendingPathComponent("Talks/harbor-talk.md"), encoding: .utf8)
        XCTAssertEqual(text, "# Harbor talk\n\nUse this in the Thursday talk.\n\n- [Post one](https://f.example/one)\n")
        XCTAssertEqual(model.feeds.article("one")?.read, true)
    }

    /// A file that Piper cannot read stays as it is. Before the fix, Piper
    /// read such a file as empty and replaced it with the new text.
    func testFileIntoAFileThatCannotBeReadLeavesItAndReportsAnError() throws {
        let unreadable = root.appendingPathComponent("Talks/harbor-talk.md")
        try FileManager.default.setAttributes([.posixPermissions: 0o200], ofItemAtPath: unreadable.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: unreadable.path) }
        let latin = root.appendingPathComponent("Talks/latin.md")
        let bytes = Data([0x43, 0x61, 0x66, 0xE9, 0x0A])
        try bytes.write(to: latin)
        let item = try note("Use this in the Thursday talk.")

        XCTAssertFalse(today.file([item], to: .file("Talks/harbor-talk.md")))
        XCTAssertEqual(model.messages.last?.isError, true)
        XCTAssertFalse(today.file([item], to: .file("Talks/latin.md")))
        XCTAssertEqual(model.messages.last?.isError, true)

        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: unreadable.path)
        XCTAssertEqual(try String(contentsOf: unreadable, encoding: .utf8), "# Harbor talk\n")
        XCTAssertEqual(try Data(contentsOf: latin), bytes)
    }

    func testFileIntoAMissingFileCreatesIt() throws {
        XCTAssertTrue(today.file([try note("Gate 4 closes at six.")], to: .file("Talks/gates.md")))
        XCTAssertEqual(try String(contentsOf: root.appendingPathComponent("Talks/gates.md"), encoding: .utf8), "Gate 4 closes at six.\n")
    }

    func testFileTargetsListNoteFoldersThenDiskFoldersThenFiles() {
        let files = ["Harbor/talk.md", "image.png", "Harbor/plan.markdown"]
            .map { VaultFile(relativePath: $0, size: 0, modifiedAt: Date(), text: "") }
        let targets = FileTarget.targets(noteFolders: ["Notes", "Harbor"], roots: ["/n/Field Notes", "/n/Talks"], active: "/n/Talks",
                                         folders: ["Harbor"], files: files, query: "")
        XCTAssertEqual(targets, [.noteFolder("Notes"), .noteFolder("Harbor"), .folder(root: "/n/Field Notes", folder: ""),
                                 .folder(root: "/n/Talks", folder: ""), .folder(root: "/n/Talks", folder: "Harbor"),
                                 .file("Harbor/plan.markdown"), .file("Harbor/talk.md")])
        XCTAssertEqual(targets[4].title, "Talks / Harbor")
        let search = FileTarget.targets(noteFolders: ["Notes", "Harbor"], roots: ["/n/Talks"], active: "/n/Talks",
                                        folders: ["Harbor"], files: files, query: "harb")
        XCTAssertEqual(search, [.noteFolder("Harbor"), .folder(root: "/n/Talks", folder: "Harbor"),
                                .file("Harbor/plan.markdown"), .file("Harbor/talk.md")])
    }

    // MARK: - List & Counts

    func testTheListIsBuiltAgainOnlyWhenAnInputChanges() throws {
        let first = today.list(lens: .all)
        let builds = today.builds
        today.select(first.order[0])
        today.move(1, extending: true, in: today.list(lens: .all).order)
        _ = today.list(lens: .all)
        XCTAssertEqual(today.builds, builds)
        _ = try note("Crane 3 is down")
        XCTAssertEqual(today.list(lens: .all).groups.flatMap(\.items).count, 3)
        XCTAssertEqual(today.builds, builds + 1)
        _ = today.list(lens: .notes)
        today.query = "crane"
        _ = today.list(lens: .notes)
        XCTAssertEqual(today.builds, builds + 3)
    }

    func testTheCountsTrackNotesAndFavorites() throws {
        _ = try note("Crane 3 is down")
        _ = try note("Harbor note", folder: "Harbor")
        _ = try model.notes.saveLink(url: try XCTUnwrap(URL(string: "https://example.com/saved")), title: "Saved")
        today.toggleFavorite([try article("one")])
        let counts = today.counts()
        XCTAssertEqual(counts.lenses[.notes], 3)
        XCTAssertEqual(counts.lenses[.favorites], 1)
        XCTAssertEqual(counts.folders["Notes"], 2)
        XCTAssertEqual(counts.folders["Harbor"], 1)
        XCTAssertEqual(counts.open, 3)
    }

    func testAnOpenedArticleStaysUntilTheListShowsAgain() throws {
        today.open(article: "one")
        model.articleActions.setRead(true, ids: ["one"], undoable: false)
        XCTAssertTrue(today.list(lens: .all).order.contains(.article("one")))
        today.resetKeeping()
        XCTAssertFalse(today.list(lens: .all).order.contains(.article("one")))
    }

    // MARK: - Selection & Copy

    func testCommandClickShiftClickAndShiftArrowSelectSeveralRows() {
        let order: [TodayItem.Ref] = [.note(UUID().uuidString), .article("a"), .article("b"), .note(UUID().uuidString)]
        today.select(order[0])
        XCTAssertFalse(today.multiple)
        today.extend(to: order[2], range: true, in: order)
        XCTAssertEqual(today.selection, Set(order[0...2]))
        XCTAssertTrue(today.multiple)
        today.extend(to: order[1], range: false, in: order)
        XCTAssertEqual(today.selection, [order[0], order[2]])
        today.clearSelection()
        today.move(1, extending: false, in: order)
        XCTAssertEqual(today.selection, [order[0]])
        today.move(1, extending: true, in: order)
        XCTAssertEqual(today.selection, [order[0], order[1]])
        XCTAssertTrue(today.multiple)
        today.keepSelection(in: [order[1]])
        XCTAssertEqual(today.selection, [order[1]])
    }

    func testCopyFormatsSelectionAsList() throws {
        let first = try note("Lift order: north dock first on Tuesdays")
        let second = try note("Crane 3 is down until the 28th")
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("com.piper.test." + UUID().uuidString))
        defer { pasteboard.releaseGlobally() }
        today.copy([first, second], asList: true, to: pasteboard)
        XCTAssertEqual(pasteboard.string(forType: .string),
                       "1. Lift order: north dock first on Tuesdays\n\n2. Crane 3 is down until the 28th")
        XCTAssertEqual(model.messages.last?.text, "Copied")
    }

    // MARK: - Capture Field

    func testTheCaptureFieldTellsNotesLinksAndSourcesApart() {
        XCTAssertEqual(CaptureDraft("Ask Mira about the lift order"), .note)
        XCTAssertEqual(CaptureDraft(" https://tides.example/guide \n"), .link(URL(string: "https://tides.example/guide")!))
        XCTAssertEqual(CaptureDraft("https://tides.example"), .source(URL(string: "https://tides.example")!))
        XCTAssertEqual(CaptureDraft("https://tides.example/feed.xml"), .source(URL(string: "https://tides.example/feed.xml")!))
        XCTAssertEqual(CaptureDraft("https://tides.example/blog/feed"), .source(URL(string: "https://tides.example/blog/feed")!))
        XCTAssertEqual(CaptureDraft("https://tides.example/?p=4"), .link(URL(string: "https://tides.example/?p=4")!))
        XCTAssertEqual(CaptureDraft("see https://tides.example/guide"), .note)
    }

    func testAHashLineAloneNamesASection() {
        XCTAssertEqual(CaptureDraft("# Research"), .section("Research"))
        XCTAssertEqual(CaptureDraft("#  Field notes  "), .section("Field notes"))
        XCTAssertEqual(CaptureDraft("# "), .section(""))
        XCTAssertEqual(CaptureDraft("# literal\nheading"), .note)
        XCTAssertEqual(CaptureDraft("#hashtag"), .note)
    }
}
