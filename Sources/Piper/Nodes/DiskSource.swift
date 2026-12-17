import Foundation
import Vault

/// Exposes mounted external folders on disk as flat, single-folder listings without modifying them.
@MainActor
final class DiskSource {

    // MARK: - Properties

    private let library: Library

    // MARK: - Initialization

    init(library: Library) {
        self.library = library
    }

    /// Returns the filesystem URL for a disk `NodeID`.
    func url(for folder: NodeID) -> URL? {
        guard case .disk(let root, let relative) = folder else { return nil }
        let vault = Vault(path: root)
        guard !relative.isEmpty else { return vault.root }
        return vault.root.appendingPathComponent(relative)
    }
}

// MARK: - NodeSource

extension DiskSource: NodeSource {

    func title(of folder: NodeID) -> String {
        guard case .disk(let root, let relative) = folder else { return "" }
        if relative.isEmpty {
            return URL(fileURLWithPath: root).lastPathComponent
        }
        return (relative as NSString).lastPathComponent
    }

    func breadcrumbs(of folder: NodeID) -> [NodeBreadcrumb] {
        guard case .disk(let root, let relative) = folder else { return [] }
        var crumbs = [
            NodeBreadcrumb(id: .disk(root: root, relative: ""), title: URL(fileURLWithPath: root).lastPathComponent) { [weak self] in
                guard let self else { return [] }
                return self.library.wikiPaths.map { path in
                    Node(id: .disk(root: path, relative: ""), title: URL(fileURLWithPath: path).lastPathComponent, kind: .folder)
                }
            }
        ]
        guard !relative.isEmpty else { return crumbs }
        let parts = relative.split(separator: "/").map(String.init)
        var current = ""
        for part in parts {
            let parent = current
            current = current.isEmpty ? part : current + "/" + part
            let crumbID = NodeID.disk(root: root, relative: current)
            let parentID = NodeID.disk(root: root, relative: parent)
            crumbs.append(NodeBreadcrumb(id: crumbID, title: part) { [weak self] in
                self?.children(of: parentID).filter(\.isFolder) ?? []
            })
        }
        return crumbs
    }

    func children(of folder: NodeID) -> [Node] {
        guard case .disk(let root, let relative) = folder,
              let directoryURL = url(for: folder) else { return [] }
        let keys: [URLResourceKey] = [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey, .contentModificationDateKey]
        guard let entries = try? FileManager.default.contentsOfDirectory(
            at: directoryURL,
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles]
        ) else { return [] }

        var folders: [Node] = []
        var files: [Node] = []

        for entry in entries {
            let name = entry.lastPathComponent
            guard !Vault.skippedFolders.contains(name) else { continue }
            guard let values = try? entry.resourceValues(forKeys: Set(keys)),
                  values.isSymbolicLink != true else { continue }
            let childRelative = relative.isEmpty ? name : relative + "/" + name
            if values.isDirectory == true {
                let count = immediateItemCount(in: entry)
                folders.append(Node(
                    id: .disk(root: root, relative: childRelative),
                    title: name,
                    kind: .folder,
                    date: values.contentModificationDate,
                    badgeCount: count
                ))
            } else if values.isRegularFile == true {
                files.append(Node(
                    id: .disk(root: root, relative: childRelative),
                    title: name,
                    kind: .file(.disk(url: entry)),
                    date: values.contentModificationDate
                ))
            }
        }

        folders.sort { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        files.sort { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        return folders + files
    }

    func supportsCapture(in folder: NodeID) -> Bool {
        false
    }
}

// MARK: - Private

private extension DiskSource {

    func immediateItemCount(in directory: URL) -> Int {
        guard let entries = try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.isSymbolicLinkKey],
            options: [.skipsHiddenFiles]
        ) else { return 0 }
        return entries.filter { entry in
            guard !Vault.skippedFolders.contains(entry.lastPathComponent) else { return false }
            return (try? entry.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) != true
        }.count
    }
}
