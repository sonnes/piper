import Foundation
import Observation
import PiperCore
import PiperDatabase

/// The notes store backed by `PiperDatabase`'s `notes` and `pages` tables,
/// with `UndoManager` support for add, update, move, and delete.
@MainActor @Observable
public final class NotesStore {

    // MARK: - Properties

    public private(set) var notes: [Note] = [] {
        didSet { notesByID = Dictionary(notes.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first }) }
    }
    public private(set) var revision = 0
    @ObservationIgnored private var notesByID: [String: Note] = [:]
    public let undoManager: UndoManager
    @ObservationIgnored public var reportUndoError: (@MainActor (Error) -> Void)?
    @ObservationIgnored private let database: PiperDatabase?
    @ObservationIgnored private let groupsExplicitly: Bool

    // MARK: - Initialization

    /// - Parameters:
    ///   - database: The shared `PiperDatabase`. Nil keeps the store empty.
    ///   - undoManager: Nil creates an undo manager with `groupsByEvent = false`
    ///     so each change is its own undo step in tests.
    public init(database: PiperDatabase?, undoManager: UndoManager? = nil, report: (@MainActor (Error) -> Void)? = nil) {
        self.database = database
        if let undoManager {
            self.undoManager = undoManager
            self.groupsExplicitly = false
        } else {
            let manager = UndoManager()
            manager.groupsByEvent = false
            self.undoManager = manager
            self.groupsExplicitly = true
        }
        self.reportUndoError = report
        reload(report: report)
    }

    // MARK: - Reading

    public func all() -> [Note] {
        _ = revision
        return notes
    }

    public func list(folder: String) -> [Note] {
        _ = revision
        return notes.filter { $0.folder == folder }
    }

    public func note(id: String) -> Note? {
        _ = revision
        return notesByID[id]
    }

    public func folders() -> [String] {
        _ = revision
        guard let database else { return [Note.defaultFolder] }
        let stored = (try? database.noteFolders()) ?? []
        var unique = Set(stored).union((try? database.emptyNoteFolders()) ?? [])
        unique.insert(Note.defaultFolder)
        return unique.sorted { lhs, rhs in
            if lhs == Note.defaultFolder { return true }
            if rhs == Note.defaultFolder { return false }
            return lhs.localizedCaseInsensitiveCompare(rhs) == .orderedAscending
        }
    }

    // MARK: - Writing

    /// Keeps a new note folder that holds no note yet. `folders()` lists it, also after Piper quits.
    public func addFolder(_ folder: String) throws {
        guard let database, folder != Note.defaultFolder else { return }
        try database.saveEmptyNoteFolder(folder)
        revision += 1
    }

    @discardableResult
    public func add(title: String? = nil, body: String, url: String? = nil, source: String? = nil,
                    contentHTML: String? = nil, folder: String = Note.defaultFolder, now: Date = Date()) throws -> Note {
        if url == nil {
            guard !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw PiperError("The note is empty.")
            }
        }
        let targetFolder = folder.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedFolder = targetFolder.isEmpty ? Note.defaultFolder : targetFolder
        let note = Note(folder: resolvedFolder, title: trimmed(title), body: body,
                        url: trimmed(url), source: trimmed(source), contentHTML: trimmed(contentHTML),
                        createdAt: now, modifiedAt: now)
        let db = try openDatabase()
        try db.saveNote(note.record)
        reload()
        registerUndo { store in
            try store.delete(id: note.id)
        }
        return note
    }

    /// Saves a web link as a note, deduplicating by canonical URL.
    /// If a note with the same canonical URL already exists, returns it with `isNew: false` without modifying it.
    @discardableResult
    public func saveLink(url: URL, title: String? = nil, body: String = "", source: String? = nil,
                         contentHTML: String? = nil, folder: String = Note.defaultFolder,
                         now: Date = Date()) throws -> (note: Note, isNew: Bool) {
        let canonical = CaptureLinks.canonical(url)
        let db = try openDatabase()
        if let existing = try db.note(byURL: canonical).map(Note.init) {
            return (existing, false)
        }
        let targetFolder = folder.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedFolder = targetFolder.isEmpty ? Note.defaultFolder : targetFolder
        let note = Note(folder: resolvedFolder, title: trimmed(title), body: body,
                        url: canonical, source: trimmed(source), contentHTML: trimmed(contentHTML),
                        createdAt: now, modifiedAt: now)
        try db.saveNote(note.record)
        reload()
        registerUndo { store in
            try store.delete(id: note.id)
        }
        return (note, true)
    }

    @discardableResult
    public func update(id: String, title: String? = nil, body: String, now: Date = Date()) throws -> Note {
        let db = try openDatabase()
        guard let previous = try db.note(id: id).map(Note.init) else {
            throw PiperError("The note no longer exists.")
        }
        if !previous.isLink {
            guard !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw PiperError("The note is empty.")
            }
        }
        let updated = Note(id: previous.id, folder: previous.folder,
                           title: trimmed(title) ?? previous.title,
                           body: body, url: previous.url, source: previous.source,
                           contentHTML: previous.contentHTML, createdAt: previous.createdAt, modifiedAt: now)
        guard updated.title != previous.title || updated.body != previous.body else { return previous }
        try db.saveNote(updated.record)
        reload()
        registerUndo { store in
            try store.replace(with: previous)
        }
        return updated
    }

    public func move(id: String, to folder: String, now: Date = Date()) throws {
        let targetFolder = folder.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedFolder = targetFolder.isEmpty ? Note.defaultFolder : targetFolder
        let db = try openDatabase()
        guard let previous = try db.note(id: id).map(Note.init) else {
            throw PiperError("The note no longer exists.")
        }
        guard previous.folder != resolvedFolder else { return }
        let moved = Note(id: previous.id, folder: resolvedFolder, title: previous.title, body: previous.body,
                         url: previous.url, source: previous.source, contentHTML: previous.contentHTML,
                         createdAt: previous.createdAt, modifiedAt: now)
        try db.saveNote(moved.record)
        reload()
        registerUndo { store in
            try store.move(id: previous.id, to: previous.folder)
        }
    }

    public func delete(id: String) throws {
        let db = try openDatabase()
        guard let previous = try db.note(id: id).map(Note.init) else { return }
        try db.deleteNote(id: id)
        reload()
        registerUndo { store in
            try store.restore(previous)
        }
    }

    public func restore(_ note: Note) throws {
        let db = try openDatabase()
        try db.saveNote(note.record)
        reload()
        registerUndo { store in
            try store.delete(id: note.id)
        }
    }

    // MARK: - Pages Cache

    public func savePage(url: URL, text: String, savedAt: Date = Date()) throws {
        let db = try openDatabase()
        try db.savePage(PageRecord(url: CaptureLinks.canonical(url), text: text, savedAt: savedAt))
    }

    public func page(for url: URL) throws -> PageRecord? {
        try openDatabase().page(url: CaptureLinks.canonical(url))
    }

    public func pageText(for url: URL) throws -> String? {
        try page(for: url)?.text
    }

    // MARK: - Private

    private func trimmed(_ value: String?) -> String? {
        guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else {
            return nil
        }
        return value
    }

    private func replace(with note: Note) throws {
        let db = try openDatabase()
        let previous = try db.note(id: note.id).map(Note.init)
        try db.saveNote(note.record)
        reload()
        if let previous {
            registerUndo { store in
                try store.replace(with: previous)
            }
        }
    }

    private func openDatabase() throws -> PiperDatabase {
        guard let database else { throw PiperError("The database is not open.") }
        return database
    }

    private func reload(report: (@MainActor (Error) -> Void)? = nil) {
        guard let database else {
            notes = []
            revision += 1
            return
        }
        do {
            notes = try database.notes().map(Note.init)
        } catch {
            (report ?? reportUndoError)?(error)
        }
        revision += 1
    }

    private func registerUndo(_ action: @escaping @MainActor (NotesStore) throws -> Void) {
        if groupsExplicitly { undoManager.beginUndoGrouping() }
        undoManager.registerUndo(withTarget: self) { store in
            do {
                try action(store)
            } catch {
                store.reportUndoError?(error)
            }
        }
        if groupsExplicitly { undoManager.endUndoGrouping() }
    }
}
