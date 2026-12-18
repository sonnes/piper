import Foundation
import PiperCore

/// One file in the vault folder.
///
/// A vault holds files of any kind. Piper reports what the folder contains and
/// applies no document scheme to it. Frontmatter is optional metadata.
public struct VaultFile: Identifiable {

    // MARK: Properties

    /// The path from the vault root, with no leading slash.
    public let relativePath: String
    /// The last path component, with its extension.
    public let name: String
    /// The parent path from the vault root. Empty for a file in the root.
    public let folder: String
    /// The size of the file in bytes.
    public let size: Int
    /// The date of the last change to the content.
    public let modifiedAt: Date
    /// True when Piper can show the file as text.
    public let isText: Bool
    /// The content of the file. `nil` when the file is not text, or when a scan
    /// read only its header. See `isHeaderOnly`.
    public let text: String?
    /// The name to show in a list. Non-Markdown files keep their extension.
    ///
    /// The frontmatter `title` key comes first. Then the first Markdown heading
    /// of the body. Then the file name without its extension.
    public let title: String
    /// The reason a frontmatter block failed to parse.
    ///
    /// A file without a block has no problem. Only broken YAML gives a value here.
    public let frontmatterProblem: String?

    private let frontmatterBody: String?

    public var id: String { relativePath }
    public var isMarkdown: Bool { Self.isMarkdown(name) }

    private static let markdownExtensions: Set<String> = ["md", "markdown", "mdown", "mkd", "mkdn"]

    /// True when the extension of the path is a Markdown extension, in any case.
    public static func isMarkdown(_ path: String) -> Bool {
        markdownExtensions.contains((path as NSString).pathExtension.lowercased())
    }

    /// The text after the frontmatter block, or the whole text when no block exists.
    /// Empty when the file has no text in memory.
    public var body: String { frontmatterBody ?? text ?? "" }

    /// True when the file is text and a scan kept only its header in memory.
    /// `Vault.file(_:)` reads the whole text.
    public var isHeaderOnly: Bool { isText && text == nil }

    // MARK: Lifecycle

    /// A file with all of its text, or with no text when it is not text.
    public init(relativePath: String, size: Int, modifiedAt: Date, text: String?) {
        self.init(relativePath: relativePath, size: size, modifiedAt: modifiedAt, text: text, header: text, isText: text != nil)
    }

    /// A text file of which a scan read only `header`, the start of the file.
    /// The title and the frontmatter problem come from the header.
    public init(relativePath: String, size: Int, modifiedAt: Date, header: String) {
        self.init(relativePath: relativePath, size: size, modifiedAt: modifiedAt, text: nil, header: header, isText: true)
    }

    private init(relativePath: String, size: Int, modifiedAt: Date, text: String?, header: String?, isText: Bool) {
        let name = (relativePath as NSString).lastPathComponent
        self.relativePath = relativePath
        self.name = name
        self.folder = (relativePath as NSString).deletingLastPathComponent
        self.size = size
        self.modifiedAt = modifiedAt
        self.isText = isText
        self.text = text
        let frontmatter = Self.isMarkdown(relativePath) ? header.map(Frontmatter.parse) : nil
        self.frontmatterProblem = frontmatter?.problem
        self.frontmatterBody = text == nil ? nil : frontmatter?.body
        self.title = Self.title(name: name, frontmatter: frontmatter, body: frontmatter?.body ?? "")
    }
}

// MARK: - Hashable

extension VaultFile: Hashable {

    public static func == (lhs: VaultFile, rhs: VaultFile) -> Bool {
        lhs.relativePath == rhs.relativePath && lhs.size == rhs.size && lhs.modifiedAt == rhs.modifiedAt
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(relativePath)
    }
}

// MARK: - Headings

private extension VaultFile {

    static func title(name: String, frontmatter: Frontmatter?, body: String) -> String {
        guard isMarkdown(name) else { return name }
        if let value = frontmatter?.string("title"), !value.trimmingCharacters(in: .whitespaces).isEmpty {
            return value
        }
        if let heading = firstHeading(of: body) { return heading }
        return (name as NSString).deletingPathExtension
    }

    /// Returns the text of a leading `# Heading` line.
    ///
    /// Blank lines before the heading are allowed. Any other text stops the search.
    static func firstHeading(of body: String) -> String? {
        for line in body.components(separatedBy: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty { continue }
            guard trimmed.hasPrefix("# ") else { return nil }
            let heading = trimmed.dropFirst(2).trimmingCharacters(in: .whitespaces)
            return heading.isEmpty ? nil : heading
        }
        return nil
    }
}
