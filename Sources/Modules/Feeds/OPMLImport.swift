import Foundation

/// Reads and writes OPML 2.0 subscription files, including NetNewsWire's On My Mac list.
public enum OPMLImport {

    /// One feed outline read from an OPML document, with its enclosing folder name if nested.
    public struct Entry: Equatable, Sendable {
        public let feedURL: String
        public let title: String?
        public let homePageURL: String?
        public let folder: String?

        public init(feedURL: String, title: String?, homePageURL: String?, folder: String? = nil) {
            self.feedURL = feedURL
            self.title = title
            self.homePageURL = homePageURL
            self.folder = folder
        }
    }

    /// The OPML file of the On My Mac account of NetNewsWire.
    public static var netNewsWireFile: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(
            "Library/Containers/com.ranchero.NetNewsWire-Evergreen/Data/Library/Application Support/NetNewsWire/Accounts/OnMyMac/Subscriptions.opml")
    }

    /// Each feed in the file, flattened across folders.
    public static func feeds(in file: URL) throws -> [OPMLFeedSpecifier] {
        let document = try parseDocument(in: file)
        return specifiers(of: document)
    }

    /// Each feed in the file with its enclosing OPML folder name preserved.
    public static func entries(in file: URL) throws -> [Entry] {
        let document = try parseDocument(in: file)
        return (document.children ?? []).flatMap { entries(of: $0, folder: nil) }
    }

    /// Renders `feeds` as an OPML 2.0 XML document, preserving `feed.folder` groupings when present.
    public static func export(_ feeds: [Feed], title: String = "Piper Subscriptions") -> String {
        let sorted = feeds.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        var lines: [String] = [
            "<?xml version=\"1.0\" encoding=\"UTF-8\"?>",
            "<opml version=\"2.0\">",
            "  <head>",
            "    <title>\(xmlEscaped(title))</title>",
            "  </head>",
            "  <body>"
        ]

        let ungrouped = sorted.filter { ($0.folder?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "").isEmpty }
        for feed in ungrouped {
            lines.append("    \(outlineTag(for: feed))")
        }

        let grouped = Dictionary(grouping: sorted.compactMap { feed -> (String, Feed)? in
            guard let folder = feed.folder?.trimmingCharacters(in: .whitespacesAndNewlines), !folder.isEmpty else {
                return nil
            }
            return (folder, feed)
        }, by: \.0)

        for folder in grouped.keys.sorted(by: { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }) {
            let escapedFolder = xmlEscaped(folder)
            lines.append("    <outline text=\"\(escapedFolder)\" title=\"\(escapedFolder)\">")
            for (_, feed) in grouped[folder] ?? [] {
                lines.append("      \(outlineTag(for: feed))")
            }
            lines.append("    </outline>")
        }

        lines.append("  </body>")
        lines.append("</opml>\n")
        return lines.joined(separator: "\n")
    }

    // MARK: - Private

    private static func parseDocument(in file: URL) throws -> OPMLDocument {
        let data: Data
        do {
            data = try Data(contentsOf: file)
        } catch {
            throw FeedError("Piper cannot read \(file.lastPathComponent). If it is the NetNewsWire file, give Piper Full Disk Access, or export the subscriptions from NetNewsWire and import that file.")
        }
        return try OPMLParser.parseOPML(with: ParserData(url: file.absoluteString, data: data))
    }

    private static func specifiers(of item: OPMLItem) -> [OPMLFeedSpecifier] {
        (item.feedSpecifier.map { [$0] } ?? []) + (item.children ?? []).flatMap(specifiers(of:))
    }

    private static func entries(of item: OPMLItem, folder: String?) -> [Entry] {
        if let spec = item.feedSpecifier {
            return [Entry(feedURL: spec.feedURL, title: spec.title, homePageURL: spec.homePageURL, folder: folder)]
        }
        let itemTitle = item.titleFromAttributes?.trimmingCharacters(in: .whitespacesAndNewlines)
        let nextFolder: String?
        if let itemTitle, !itemTitle.isEmpty {
            nextFolder = folder.map { "\($0)/\(!itemTitle.isEmpty ? itemTitle : "")" } ?? itemTitle
        } else {
            nextFolder = folder
        }
        return (item.children ?? []).flatMap { entries(of: $0, folder: nextFolder) }
    }

    private static func outlineTag(for feed: Feed) -> String {
        let title = xmlEscaped(feed.title)
        let xmlURL = xmlEscaped(feed.id)
        if let home = feed.home, !home.isEmpty {
            return "<outline type=\"rss\" text=\"\(title)\" title=\"\(title)\" xmlUrl=\"\(xmlURL)\" htmlUrl=\"\(xmlEscaped(home))\"/>"
        }
        return "<outline type=\"rss\" text=\"\(title)\" title=\"\(title)\" xmlUrl=\"\(xmlURL)\"/>"
    }

    private static func xmlEscaped(_ string: String) -> String {
        var result = ""
        result.reserveCapacity(string.count)
        for char in string {
            switch char {
            case "&": result += "&amp;"
            case "<": result += "&lt;"
            case ">": result += "&gt;"
            case "\"": result += "&quot;"
            case "'": result += "&apos;"
            default: result.append(char)
            }
        }
        return result
    }
}
