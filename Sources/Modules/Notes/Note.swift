import Foundation
import PiperDatabase

/// One note or saved link stored in the `notes` table.
public struct Note: Equatable, Hashable, Identifiable, Sendable {

    public static let defaultFolder = "Notes"

    public let id: String
    public var folder: String
    public var title: String?
    public var body: String
    public var url: String?
    public var source: String?
    public var contentHTML: String?
    public let createdAt: Date
    public var modifiedAt: Date

    public var isLink: Bool { url != nil }

    public init(
        id: String = UUID().uuidString,
        folder: String = Note.defaultFolder,
        title: String? = nil,
        body: String,
        url: String? = nil,
        source: String? = nil,
        contentHTML: String? = nil,
        createdAt: Date = Date(),
        modifiedAt: Date? = nil
    ) {
        self.id = id
        self.folder = folder
        self.title = title
        self.body = body
        self.url = url
        self.source = source
        self.contentHTML = contentHTML
        self.createdAt = createdAt
        self.modifiedAt = modifiedAt ?? createdAt
    }

    public init(_ record: NoteRecord) {
        self.init(
            id: record.id,
            folder: record.folder,
            title: record.title,
            body: record.body,
            url: record.url,
            source: record.source,
            contentHTML: record.contentHTML,
            createdAt: record.createdAt,
            modifiedAt: record.modifiedAt
        )
    }

    public var record: NoteRecord {
        NoteRecord(
            id: id,
            folder: folder,
            title: title,
            body: body,
            url: url,
            source: source,
            contentHTML: contentHTML,
            createdAt: createdAt,
            modifiedAt: modifiedAt
        )
    }

    /// The explicit title when present, or the first non-empty line of the body, or the URL.
    public var displayTitle: String {
        if let title = title?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty {
            return title
        }
        let line = CaptureText.firstLine(body)
        if !line.isEmpty { return line }
        return url ?? ""
    }
}
