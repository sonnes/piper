import Feeds
import Foundation

/// Identifies a virtual folder or file from the database, or a real folder or file on disk.
enum NodeID: Hashable, Codable, Sendable {
    case virtual(String)
    case disk(root: String, relative: String)

    // MARK: - Virtual Routes

    static let today = NodeID.virtual("today")
    static let notes = NodeID.virtual("notes")
    static let favorites = NodeID.virtual("favorites")
    static let feeds = NodeID.virtual("feeds")
    static let feedsUnread = NodeID.virtual("feeds/unread")
    static let feedsFavorites = NodeID.virtual("feeds/favorites")
    static let feedsRecent = NodeID.virtual("feeds/recent")
    static let agents = NodeID.virtual("agents")

    static func noteFolder(_ folder: String) -> NodeID {
        let trimmed = folder.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed == "Notes" { return .notes }
        if trimmed.hasPrefix("Notes/") {
            return .virtual("notes/" + String(trimmed.dropFirst("Notes/".count)))
        }
        return .virtual("notes/" + trimmed)
    }

    static func feed(_ feedID: String) -> NodeID {
        .virtual("feeds/" + feedID)
    }

    static func note(_ id: String) -> NodeID {
        .virtual("note/" + id)
    }

    static func article(_ id: String) -> NodeID {
        .virtual("article/" + id)
    }

    /// A page of the browser history that is not in its feed, by its host and path.
    static func page(_ url: String) -> NodeID {
        .virtual("page/" + url)
    }

    static func session(_ id: String) -> NodeID {
        .virtual("session/" + id)
    }

    static func browser(_ id: UUID) -> NodeID {
        .virtual("browser/" + id.uuidString)
    }

    /// True when the ID points to a mounted directory or file on disk.
    var isDisk: Bool {
        if case .disk = self { return true }
        return false
    }

    /// The `notes.folder` value corresponding to a `notes` virtual folder ID, or nil for other IDs.
    var noteFolderPath: String? {
        guard case .virtual(let path) = self else { return nil }
        if path == "notes" { return "Notes" }
        if path.hasPrefix("notes/") {
            return "Notes/" + String(path.dropFirst("notes/".count))
        }
        return nil
    }

    /// The feed URL (`feeds.id`) when this node represents one subscribed feed folder, or nil otherwise.
    var feedID: String? {
        guard case .virtual(let path) = self,
              path.hasPrefix("feeds/"),
              path != "feeds/unread",
              path != "feeds/favorites",
              path != "feeds/recent" else { return nil }
        return String(path.dropFirst("feeds/".count))
    }

    /// The note identifier (`notes.id`) when this node represents one note row, or nil otherwise.
    var noteID: String? {
        guard case .virtual(let path) = self, path.hasPrefix("note/") else { return nil }
        return String(path.dropFirst("note/".count))
    }
}

/// The concrete kind of a file node, used to open a paper and select a viewer.
enum FileKind: Hashable, Sendable {
    case article(id: String)
    case note(id: String, hasURL: Bool = false)
    case session(id: String)
    case disk(url: URL)
    case browser(id: UUID)
    /// A web page that opens on a new browser paper.
    case page(url: URL)
}

/// The site of a row that shows the site icon as its mark.
struct NodeSite: Hashable, Sendable {
    let feedID: String
    /// True for a site that Piper suggests now. Its row offers Subscribe and Ignore.
    let isSuggested: Bool
}

/// Whether a node is a navigable folder or an openable file.
enum NodeKind: Hashable, Sendable {
    case folder
    case file(FileKind)
}

/// One unified row in a folder list, whether backed by SQLite or disk.
struct Node: Identifiable, Hashable, Sendable {
    let id: NodeID
    let title: String
    let subtitle: String?
    let kind: NodeKind
    let date: Date?
    let state: ArticleState?
    let badgeCount: Int?
    let section: String?
    /// Set when the row shows the icon of a site in place of its other mark.
    let site: NodeSite?

    init(
        id: NodeID,
        title: String,
        subtitle: String? = nil,
        kind: NodeKind,
        date: Date? = nil,
        state: ArticleState? = nil,
        badgeCount: Int? = nil,
        section: String? = nil,
        site: NodeSite? = nil
    ) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.kind = kind
        self.date = date
        self.state = state
        self.badgeCount = badgeCount
        self.section = section
        self.site = site
    }

    var isFolder: Bool {
        if case .folder = kind { return true }
        return false
    }

    var fileKind: FileKind? {
        if case .file(let fileKind) = kind { return fileKind }
        return nil
    }
}

/// One segment in the breadcrumb trail of a folder paper.
struct NodeBreadcrumb: Identifiable {
    let id: NodeID
    let title: String
    let siblings: () -> [Node]
}

/// Provides folder titles, breadcrumb trails, and child rows for a tree of nodes.
@MainActor
protocol NodeSource {
    func title(of folder: NodeID) -> String
    func breadcrumbs(of folder: NodeID) -> [NodeBreadcrumb]
    func children(of folder: NodeID) -> [Node]
    func supportsCapture(in folder: NodeID) -> Bool
}
