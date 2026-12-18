import AppKit
import Observation
import Vault
import XCTest
@testable import Piper

@MainActor
final class WikiRefreshTests: XCTestCase {
    private var root: URL!

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("piper-refresh-tests-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDown() async throws { try FileManager.default.removeItem(at: root) }

    private func makeModel() -> AppModel {
        AppModel(databaseURL: root.appendingPathComponent(".captures.sqlite"), wikiPath: root.path, preferences: temporaryDefaults())
    }

    func testAChangedFileUpdatesOnlyItsEntry() async throws {
        try Data("# One\n".utf8).write(to: root.appendingPathComponent("one.md"))
        try Data("# Two\n".utf8).write(to: root.appendingPathComponent("two.md"))
        let model = makeModel()
        model.library.reload()
        try await waitFor("The initial scan finishes.") { !model.library.loading && model.library.files.count == 2 }
        let two = try XCTUnwrap(model.library.files.first { $0.id == "two.md" })

        let one = root.appendingPathComponent("one.md")
        try Data("# One, renamed\nMore text.\n".utf8).write(to: one)
        model.library.filesChanged([one.path])
        XCTAssertFalse(model.library.loading, "A change to one file scans no folder.")
        XCTAssertEqual(model.library.files.first { $0.id == "one.md" }?.text, "# One, renamed\nMore text.\n")
        XCTAssertEqual(model.library.files.first { $0.id == "two.md" }, two)
        XCTAssertEqual(model.library.wikiTargets.map(\.title), ["One, renamed", "Two"])

        // A save that wrote what the library holds changes nothing.
        let changed = ObservedFlag()
        withObservationTracking { _ = model.library.files } onChange: { changed.fired = true }
        model.library.filesChanged([one.path])
        XCTAssertFalse(changed.fired)

        // A new file goes in path order, and a removed file goes away.
        let zero = root.appendingPathComponent("a-zero.md")
        try Data("# Zero\n".utf8).write(to: zero)
        try FileManager.default.removeItem(at: root.appendingPathComponent("two.md"))
        model.library.filesChanged([zero.path, root.appendingPathComponent("two.md").path])
        XCTAssertEqual(model.library.files.map(\.id), ["a-zero.md", "one.md"])
        XCTAssertFalse(model.library.loading)

        // A new folder scans the folder again.
        try FileManager.default.createDirectory(at: root.appendingPathComponent("new"), withIntermediateDirectories: true)
        model.library.filesChanged([root.appendingPathComponent("new").path])
        XCTAssertTrue(model.library.loading)
        try await waitFor("The scan finds the new folder.") { model.library.folders.contains("new") }
    }

    /// Move To saves the edits of the open file and the file paper follows the file to its new folder.
    func testMovingTheOpenFileSavesItsEditsAndFollowsIt() async throws {
        try FileManager.default.createDirectory(at: root.appendingPathComponent("Archive"), withIntermediateDirectories: true)
        try Data("# Draft\n".utf8).write(to: root.appendingPathComponent("draft.md"))
        let model = makeModel()
        model.library.reload()
        try await waitFor("The editor opens.") { model.files.editor != nil && !model.library.loading }
        XCTAssertEqual(model.files.selectedDocument, "draft.md")
        model.files.editor?.text = "# Draft\nUnsaved line.\n"

        let moved = try await model.files.moveFile("draft.md", toFolder: "Archive")
        XCTAssertEqual(moved, "Archive/draft.md")
        XCTAssertEqual(model.files.selectedDocument, "Archive/draft.md")
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("draft.md").path))
        let text = try String(contentsOf: root.appendingPathComponent("Archive/draft.md"), encoding: .utf8)
        XCTAssertEqual(text, "# Draft\nUnsaved line.\n")
        try await waitFor("The scan finds the moved file and opens it.") {
            !model.library.loading && model.files.currentDocument?.id == "Archive/draft.md" && model.files.editor != nil
        }
        XCTAssertNil(model.files.editors["draft.md"])
    }

    /// Move To refuses a folder outside the open folder and a name that the folder already holds.
    func testMovingAFileStaysInsideTheFolderAndKeepsOtherFiles() async throws {
        try FileManager.default.createDirectory(at: root.appendingPathComponent("Archive"), withIntermediateDirectories: true)
        try Data("one\n".utf8).write(to: root.appendingPathComponent("one.txt"))
        try Data("other\n".utf8).write(to: root.appendingPathComponent("Archive/one.txt"))
        let model = makeModel()
        model.library.reload()
        try await waitFor("The scan finishes.") { !model.library.loading && model.library.files.count == 2 }

        do {
            try await model.files.moveFile("one.txt", toFolder: "../outside")
            XCTFail("A folder outside the open folder is refused.")
        } catch {}
        do {
            try await model.files.moveFile("one.txt", toFolder: "Archive")
            XCTFail("A file of the same name is kept.")
        } catch {}
        XCTAssertEqual(try String(contentsOf: root.appendingPathComponent("Archive/one.txt"), encoding: .utf8), "other\n")
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("one.txt").path))
    }

    func testALargeFileOpensAndSavesWithAllOfItsText() async throws {
        let text = "# Big\n" + String(repeating: "Line of the large note.\n", count: Vault.headerSize / 10)
        let url = root.appendingPathComponent("big.md")
        try Data(text.utf8).write(to: url)
        let model = makeModel()
        model.library.reload()
        try await waitFor("The initial scan finishes.") { !model.library.loading && !model.library.files.isEmpty }
        let listed = try XCTUnwrap(model.library.files.first)
        XCTAssertTrue(listed.isHeaderOnly)
        XCTAssertEqual(listed.title, "Big")

        model.files.openDocument("big.md")
        XCTAssertEqual(model.files.currentDocument?.text, text)
        XCTAssertEqual(model.files.editor?.text, text)

        model.files.editorChanged(path: "big.md", text: text + "Added.\n")
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), text + "Added.\n")
        model.library.filesChanged([url.path])
        XCTAssertEqual(model.files.editor?.text, text + "Added.\n")
        XCTAssertFalse(model.files.editor?.hasChanges ?? true)
        XCTAssertEqual(model.files.editor?.status, .saved)
    }

    func testTheActiveFolderListsTheScanWithoutReadingTheDisk() async throws {
        try FileManager.default.createDirectory(at: root.appendingPathComponent("notes"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("empty"), withIntermediateDirectories: true)
        try Data("# A\n".utf8).write(to: root.appendingPathComponent("notes/a.md"))
        try Data("# B\n".utf8).write(to: root.appendingPathComponent("b.md"))
        let model = makeModel()
        model.library.reload()
        try await waitFor("The initial scan finishes.") { !model.library.loading && model.library.files.count == 2 }
        let source = DiskSource(library: model.library)
        let top = NodeID.disk(root: root.path, relative: "")

        let rows = source.children(of: top)
        XCTAssertEqual(rows.map(\.title), ["empty", "notes", "b.md"])
        XCTAssertEqual(rows.first { $0.title == "notes" }?.badgeCount, 1)
        XCTAssertEqual(rows.first { $0.title == "empty" }?.badgeCount, 0)
        XCTAssertEqual(source.children(of: .disk(root: root.path, relative: "notes")).map(\.title), ["a.md"])

        // The list follows the library, not the disk, until the library learns of a change.
        try Data("# C\n".utf8).write(to: root.appendingPathComponent("c.md"))
        XCTAssertFalse(source.children(of: top).contains { $0.title == "c.md" })
        model.library.filesChanged([root.appendingPathComponent("c.md").path])
        XCTAssertTrue(source.children(of: top).contains { $0.title == "c.md" })
    }

    func testChangesInNestedFoldersRefreshWithoutManualReload() async throws {
        let model = makeModel()
        model.library.reload()
        try await waitFor("The initial scan finishes.") { !model.library.loading }

        let folder = root.appendingPathComponent("notes/nested")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try await waitFor("The empty folder appears.") { model.library.folders.contains("notes/nested") }

        let url = folder.appendingPathComponent("note.md")
        try Data("# Original\n".utf8).write(to: url)
        try await waitFor("The new file appears.") { model.library.files.contains { $0.id == "notes/nested/note.md" } }
        model.files.openDocument("notes/nested/note.md")

        try Data("# Updated\n".utf8).write(to: url, options: .atomic)
        try await waitFor("The open document updates.") { model.files.editor?.text == "# Updated\n" }

        let renamed = root.appendingPathComponent("renamed")
        try FileManager.default.moveItem(at: root.appendingPathComponent("notes"), to: renamed)
        try await waitFor("The folder move updates its descendants.") {
            model.library.folders.contains("renamed/nested") && !model.library.folders.contains("notes") &&
                model.library.files.map(\.id) == ["renamed/nested/note.md"]
        }
        try FileManager.default.removeItem(at: renamed)
        try await waitFor("The removed folder and its file disappear.") { model.library.files.isEmpty && model.library.folders.isEmpty }
        XCTAssertNil(model.files.currentDocument)
    }

    func testVisibilityChangesRefreshTheFolders() async throws {
        var folder = root.appendingPathComponent("raw")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isHidden = true
        try folder.setResourceValues(values)
        let model = makeModel()
        model.library.reload()
        try await waitFor("The initial scan finishes.") { !model.library.loading }
        XCTAssertFalse(model.library.folders.contains("raw"))

        values.isHidden = false
        try folder.setResourceValues(values)
        try await waitFor("The unhidden folder appears.") { model.library.folders.contains("raw") }
        values.isHidden = true
        try folder.setResourceValues(values)
        try await waitFor("The hidden folder disappears.") { !model.library.folders.contains("raw") }
    }

    func testRefreshPreservesDraftWhenTheFileChangesOrDisappears() async throws {
        let url = root.appendingPathComponent("note.md")
        try Data("# Original\n".utf8).write(to: url)
        let model = makeModel()
        model.library.reload()
        try await waitFor("The editor opens.") { model.files.editor != nil && !model.library.loading }
        let edit = try XCTUnwrap(model.files.editor)
        edit.text = "# Unsaved draft\n"

        try Data("# External change\n".utf8).write(to: url, options: .atomic)
        try Data("New file\n".utf8).write(to: root.appendingPathComponent("other.txt"))
        try await waitFor("Other changes appear while the draft stays open.") {
            model.library.files.count == 2 && model.library.files.first { $0.id == "note.md" }?.text == "# External change\n"
        }
        XCTAssertTrue(model.files.editor === edit)
        XCTAssertEqual(edit.text, "# Unsaved draft\n")
        XCTAssertEqual(edit.status, .conflict)
        XCTAssertFalse(model.files.saveEditor(edit))
        XCTAssertEqual(try String(contentsOf: url), "# External change\n")

        try FileManager.default.removeItem(at: url)
        try await waitFor("The removed file leaves the list.") { !model.library.files.contains { $0.id == "note.md" } }
        XCTAssertEqual(model.files.currentDocument?.id, "note.md")
        XCTAssertTrue(model.files.editor === edit)
        XCTAssertEqual(edit.text, "# Unsaved draft\n")
        model.files.openDocument("other.txt")
        XCTAssertEqual(model.files.currentDocument?.id, "other.txt")
        XCTAssertTrue(model.files.editors["note.md"] === edit, "The draft stays until the reader chooses")
    }

    func testChangingRootsDuringAScanStartsWatchingTheNewRoot() async throws {
        let first = root.appendingPathComponent("first")
        let second = root.appendingPathComponent("second")
        for folder in [first, second] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data(folder.lastPathComponent.utf8).write(to: folder.appendingPathComponent("value.txt"))
        }
        let model = AppModel(databaseURL: root.appendingPathComponent(".captures.sqlite"), wikiPath: first.path, preferences: temporaryDefaults())
        model.library.reload()
        XCTAssertTrue(model.library.loading)
        model.library.changeWiki(to: second.path)
        try await waitFor("The scan uses the new root.") { !model.library.loading && model.library.files.first?.text == "second" }
        try Data("New root update".utf8).write(to: second.appendingPathComponent("value.txt"), options: .atomic)
        try await waitFor("The watcher follows the new root.") { model.library.files.first?.text == "New root update" }
        XCTAssertEqual(model.library.files.map(\.id), ["value.txt"])
    }

    func testChangingTheFolderScansItOnce() async throws {
        let next = root.appendingPathComponent("next")
        try FileManager.default.createDirectory(at: next, withIntermediateDirectories: true)
        try Data("# Next\n".utf8).write(to: next.appendingPathComponent("next.md"))
        let library = Library(wikiPath: root.path, preferences: temporaryDefaults(), skills: SkillFolders(preferences: temporaryDefaults()))
        let scans = ScanCounter()
        library.delegate = scans
        library.start()
        try await waitFor("The first scan finishes.") { scans.count > 0 && !library.loading }
        // The watcher can report the files that the test just wrote, after its latency.
        try await Task.sleep(for: .seconds(1))
        try await waitFor("The scans settle.") { !library.loading }
        let before = scans.count

        library.changeWiki(to: next.path)
        try await waitFor("The scan of the new folder finishes.") { scans.count > before && !library.loading }
        XCTAssertEqual(scans.count, before + 1)
        XCTAssertEqual(library.files.map(\.id), ["next.md"])
    }

    func testFailedScanKeepsItsMessageForTheFolderTree() async throws {
        let missing = root.appendingPathComponent("missing")
        let model = AppModel(databaseURL: root.appendingPathComponent(".captures.sqlite"), wikiPath: missing.path, preferences: temporaryDefaults())
        model.library.reload()
        try await waitFor("The scan finishes.") { !model.library.loading }
        XCTAssertEqual(model.library.scanError, "The folder is unavailable. Make sure that it exists, or remove its tab and add the folder again.")
        try FileManager.default.createDirectory(at: missing, withIntermediateDirectories: true)
        model.library.reload()
        try await waitFor("The second scan finishes.") { !model.library.loading && model.library.scanError == nil }
    }

    func testChangingWikiResetsTheOldDocumentAndSearch() async throws {
        try Data("# Old\n".utf8).write(to: root.appendingPathComponent("old.md"))
        let folder = root.appendingPathComponent("next")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("# New\n".utf8).write(to: folder.appendingPathComponent("new.md"))
        let model = makeModel()
        model.library.reload()
        try await waitFor("The initial scan finishes.") { !model.library.loading }
        model.files.openDocument("old.md")
        model.files.initialDocument = "old.md"
        model.library.changeWiki(to: folder.path)
        XCTAssertNil(model.files.selectedDocument, "The old file closes before the scan.")
        try await waitFor("The new folder scan finishes.") { !model.library.loading }
        XCTAssertEqual(model.files.selectedDocument, "new.md")
        XCTAssertEqual(model.library.files.map(\.id), ["new.md"])
        XCTAssertNil(model.files.initialDocument)
    }

    func testChangingWikiSavesAnEditFirst() async throws {
        let url = root.appendingPathComponent("old.md")
        try Data("# Old\n".utf8).write(to: url)
        let model = makeModel()
        model.library.reload()
        try await waitFor("The initial scan finishes.") { !model.library.loading }
        model.files.editor?.text += "QA draft"
        model.library.changeWiki(to: root.appendingPathComponent("next").path)
        XCTAssertEqual(model.library.wikiPath, root.appendingPathComponent("next").path)
        XCTAssertEqual(try String(contentsOf: url), "# Old\nQA draft")
    }

    func testChangingWikiStopsWhenAnEditHasAConflict() async throws {
        let url = root.appendingPathComponent("old.md")
        try Data("# Old\n".utf8).write(to: url)
        let model = makeModel()
        model.library.reload()
        try await waitFor("The initial scan finishes.") { !model.library.loading }
        let session = try XCTUnwrap(model.files.editor)
        session.text += "QA draft"
        try Data("# Agent edit\n".utf8).write(to: url)
        model.library.changeWiki(to: root.appendingPathComponent("next").path)
        XCTAssertEqual(model.library.wikiPath, root.path)
        XCTAssertTrue(model.files.editor === session)
        XCTAssertTrue(session.hasChanges)
        XCTAssertEqual(try String(contentsOf: url), "# Agent edit\n")
    }
}

/// Counts the scans of a library.
@MainActor
private final class ScanCounter: LibraryDelegate {
    private(set) var count = 0

    func librarySettle(_ library: Library) -> Bool { true }
    func libraryDidChangeFolder(_ library: Library) {}
    func library(_ library: Library, didScan previous: [VaultFile]) { count += 1 }
}

/// Records that an observed value changed. The change handler can run on any thread.
private final class ObservedFlag: @unchecked Sendable {
    var fired = false
}
