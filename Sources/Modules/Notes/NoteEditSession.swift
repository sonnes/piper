import Foundation
import Observation

/// The text of one note while an editor holds it open.
@MainActor @Observable
public final class NoteEditSession: Identifiable {

    public let id = UUID()
    public var note: Note
    public var text: String
    public var hasChanges: Bool { text != note.body }

    public init(note: Note) {
        self.note = note
        self.text = note.body
    }
}
