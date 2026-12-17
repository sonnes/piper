import Foundation
import PiperDatabase
import Testing
@testable import Notes

@Suite(.serialized) @MainActor struct NotesStoreTests {

    private func makeStore() throws -> (NotesStore, PiperDatabase) {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("NotesTests-\(UUID().uuidString)/piper.sqlite")
        let database = try PiperDatabase(url: url)
        return (NotesStore(database: database), database)
    }

    @Test func addUpdateMoveDeleteWithUndo() throws {
        let (store, _) = try makeStore()
        #expect(store.folders() == [Note.defaultFolder])

        let added = try store.add(title: "First", body: "Hello world")
        #expect(store.all().count == 1)
        #expect(store.list(folder: Note.defaultFolder).map(\.id) == [added.id])

        // Undo add -> deletes
        store.undoManager.undo()
        #expect(store.all().isEmpty)

        // Redo add -> restores
        store.undoManager.redo()
        #expect(store.all().count == 1)

        // Update + undo
        let updated = try store.update(id: added.id, title: "Updated", body: "New body")
        #expect(updated.body == "New body")
        #expect(updated.title == "Updated")
        store.undoManager.undo()
        #expect(store.note(id: added.id)?.body == "Hello world")
        #expect(store.note(id: added.id)?.title == "First")

        // Move + folders + undo
        try store.move(id: added.id, to: "Projects")
        #expect(store.list(folder: "Projects").map(\.id) == [added.id])
        #expect(store.list(folder: Note.defaultFolder).isEmpty)
        #expect(store.folders() == [Note.defaultFolder, "Projects"])
        store.undoManager.undo()
        #expect(store.list(folder: Note.defaultFolder).map(\.id) == [added.id])

        // Delete + undo
        try store.delete(id: added.id)
        #expect(store.all().isEmpty)
        store.undoManager.undo()
        #expect(store.note(id: added.id)?.body == "Hello world")
    }

    @Test func pagesCacheSavesAndReadsByCanonicalURL() throws {
        let (store, _) = try makeStore()
        let url = try #require(URL(string: "https://www.example.com/post/?utm_source=test#top"))
        let clean = try #require(URL(string: "http://example.com/post"))
        try store.savePage(url: url, text: "Cached article text")
        #expect(try store.pageText(for: clean) == "Cached article text")
    }

    @Test func saveLinkDeduplicatesByCanonicalURLAndPreservesMetadata() throws {
        let (store, _) = try makeStore()
        let url = try #require(URL(string: "https://www.example.com/read/?utm_source=rss#intro"))
        let first = try store.saveLink(url: url, title: "Read", body: "Summary", source: "Example",
                                       contentHTML: "<p>Summary</p>", folder: "Notes/Reading")
        #expect(first.isNew)
        #expect(first.note.isLink)
        #expect(first.note.url == "https://example.com/read")
        #expect(first.note.source == "Example")
        #expect(first.note.contentHTML == "<p>Summary</p>")
        #expect(first.note.folder == "Notes/Reading")

        let duplicateURL = try #require(URL(string: "http://example.com/read"))
        let second = try store.saveLink(url: duplicateURL, title: "Different", body: "Other")
        #expect(!second.isNew)
        #expect(second.note.id == first.note.id)
        #expect(second.note.title == "Read")
        #expect(second.note.body == "Summary")
        #expect(store.all().count == 1)

        // Update and move preserve url/source/contentHTML.
        let updated = try store.update(id: first.note.id, body: "Updated body")
        #expect(updated.url == "https://example.com/read")
        #expect(updated.source == "Example")
        #expect(updated.contentHTML == "<p>Summary</p>")

        try store.move(id: first.note.id, to: "Notes")
        let moved = try #require(store.note(id: first.note.id))
        #expect(moved.url == "https://example.com/read")
        #expect(moved.source == "Example")

        // Delete and undo restore url/source/contentHTML.
        try store.delete(id: first.note.id)
        #expect(store.all().isEmpty)
        store.undoManager.undo()
        let restored = try #require(store.note(id: first.note.id))
        #expect(restored.url == "https://example.com/read")
        #expect(restored.source == "Example")
        #expect(restored.contentHTML == "<p>Summary</p>")
    }
}
