import Foundation
import PiperDatabase

/// One plain note stored in the `notes` table.
public struct Note: Equatable, Hashable, Identifiable, Sendable {

    public static let defaultFolder = "Notes"

    public let id: String
    public var folder: String
    public var title: String?
    public var body: String
    public let createdAt: Date
    public var modifiedAt: Date

    public init(
        id: String = UUID().uuidString,
        folder: String = Note.defaultFolder,
        title: String? = nil,
        body: String,
        createdAt: Date = Date(),
        modifiedAt: Date? = nil
    ) {
        self.id = id
        self.folder = folder
        self.title = title
        self.body = body
        self.createdAt = createdAt
        self.modifiedAt = modifiedAt ?? createdAt
    }

    public init(_ record: NoteRecord) {
        self.init(
            id: record.id,
            folder: record.folder,
            title: record.title,
            body: record.body,
            createdAt: record.createdAt,
            modifiedAt: record.modifiedAt
        )
    }

    public var record: NoteRecord {
        NoteRecord(id: id, folder: folder, title: title, body: body, createdAt: createdAt, modifiedAt: modifiedAt)
    }

    /// The explicit title when present, or the first non-empty line of the body.
    public var displayTitle: String {
        if let title = title?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty {
            return title
        }
        return CaptureText.firstLine(body)
    }
}
