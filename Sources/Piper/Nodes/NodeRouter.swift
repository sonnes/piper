import Foundation

/// Routes a `NodeID` to either `DatabaseSource` or `DiskSource` and maps between tabs and root folders.
@MainActor
final class NodeRouter {

    // MARK: - Properties

    let database: DatabaseSource
    let disk: DiskSource

    // MARK: - Initialization

    init(database: DatabaseSource, disk: DiskSource) {
        self.database = database
        self.disk = disk
    }

    // MARK: - NodeSource Forwarding

    func source(for folder: NodeID) -> any NodeSource {
        switch folder {
        case .virtual: return database
        case .disk: return disk
        }
    }

    func title(of folder: NodeID) -> String {
        source(for: folder).title(of: folder)
    }

    func breadcrumbs(of folder: NodeID) -> [NodeBreadcrumb] {
        source(for: folder).breadcrumbs(of: folder)
    }

    func children(of folder: NodeID) -> [Node] {
        source(for: folder).children(of: folder)
    }

    func supportsCapture(in folder: NodeID) -> Bool {
        source(for: folder).supportsCapture(in: folder)
    }

    /// The root folder `NodeID` for a left-edge paper tab.
    func root(for tab: PaperTab) -> NodeID {
        switch tab {
        case .today: return .today
        case .notes: return .notes
        case .saved: return .saved
        case .feeds: return .feeds
        case .agents: return .agents
        case .folder(let path): return .disk(root: path, relative: "")
        }
    }

    /// The left-edge paper tab that owns `folder`.
    func tab(for folder: NodeID) -> PaperTab {
        switch folder {
        case .disk(let root, _):
            return .folder(root)
        case .virtual(let path):
            if path == "notes" || path.hasPrefix("notes/") { return .notes }
            if path == "saved" { return .saved }
            if path == "feeds" || path.hasPrefix("feeds/") || path == "favorites" { return .feeds }
            if path == "agents" { return .agents }
            return .today
        }
    }

    /// The parent folder of `folder`, or nil when already at a root folder.
    func parent(of folder: NodeID) -> NodeID? {
        let crumbs = breadcrumbs(of: folder)
        guard crumbs.count > 1 else { return nil }
        return crumbs[crumbs.count - 2].id
    }
}
