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
}
