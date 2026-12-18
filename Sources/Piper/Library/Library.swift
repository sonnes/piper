import AppKit
import Observation
import Vault

/// The file editor of the active folder. The library asks it before the
/// folder changes, and tells it what each scan found.
@MainActor
protocol LibraryDelegate: AnyObject {
    /// Saves each edit. False keeps the active folder.
    func librarySettle(_ library: Library) -> Bool
    func libraryDidChangeFolder(_ library: Library)
    /// - Parameter previous: The files before the scan.
    func library(_ library: Library, didScan previous: [VaultFile])
}

/// The folders of the user, and the files of the active folder.
///
/// Piper scans one folder at a time. A `VaultWatcher` scans it again when its
/// files change.
@MainActor @Observable
final class Library {
    private(set) var wikiPaths: [String] {
        didSet {
            preferences.set(wikiPaths, forKey: AppDefaults.Key.wikiPaths)
            skills.paths = wikiPaths
        }
    }
    /// The active folder. `changeWiki(to:)` changes it.
    private(set) var wikiPath: String {
        didSet {
            preferences.set(wikiPath, forKey: AppDefaults.Key.vaultPath)
            vault = Vault(path: wikiPath)
        }
    }
    /// The vault of the active folder.
    private(set) var vault: Vault
    var files: [VaultFile] = [] {
        didSet {
            if Self.targetsDiffer(oldValue, files) { cachedWikiTargets = nil }
        }
    }
    /// Every folder of the vault, including the ones that hold no file.
    var folders: [String] = []
    var problems: [String] = []
    /// Why the last scan failed, for example a folder that does not exist.
    private(set) var scanError: String?
    private(set) var loading = false
    @ObservationIgnored weak var delegate: LibraryDelegate?
    @ObservationIgnored private var watcher: VaultWatcher?
    @ObservationIgnored private var reloadPending = false
    @ObservationIgnored private var cachedWikiTargets: [EditorOpenRequest.WikiTarget]?
    @ObservationIgnored private let preferences: UserDefaults
    @ObservationIgnored private let skills: SkillFolders

    /// - Parameter wikiPath: The active folder. Nil reads it from the preferences.
    init(wikiPath: String?, preferences: UserDefaults, skills: SkillFolders) {
        self.preferences = preferences
        self.skills = skills
        let activePath = wikiPath ?? preferences.string(forKey: AppDefaults.Key.vaultPath) ?? Vault.defaultPath
        self.wikiPath = activePath
        vault = Vault(path: activePath)
        var savedPaths = wikiPath == nil ? preferences.stringArray(forKey: AppDefaults.Key.wikiPaths) ?? [] : []
        if !savedPaths.contains(activePath) { savedPaths.append(activePath) }
        self.wikiPaths = savedPaths
        skills.paths = savedPaths
    }

    /// True when the path names the active folder, also through a symbolic link.
    func isActive(_ path: String) -> Bool {
        Vault(path: path).root == vault.root
    }

    /// The folder that a new agent session works in: the folder of the Send
    /// buttons, or else the open folder.
    var agentFolder: String { skills.defaultFolder?.path ?? vault.root.path }

    /// Scans the active folder and starts its watcher. After that, the
    /// watcher scans when a file changes, and this does nothing.
    func start() {
        if watcher == nil { reload() }
    }

    func reload() {
        let repo = vault
        if watcher?.vault.root != repo.root {
            watcher?.stop()
            let watcher = VaultWatcher(vault: repo) { [weak self] paths in self?.filesChanged(paths) }
            self.watcher = watcher
            watcher.start()
        }
        guard !loading else { reloadPending = true; return }
        reloadPending = false
        loading = true
        Task {
            defer {
                loading = false
                if reloadPending { reload() }
            }
            let result = await Task.detached { Result { try repo.scan() } }.value
            guard repo.root == vault.root else {
                reloadPending = true
                return
            }
            switch result {
            case .success(let scan):
                problems = scan.problems
                scanError = nil
                let previous = files
                files = scan.files
                folders = scan.folders
                delegate?.library(self, didScan: previous)
            case .failure(let error):
                files = []
                folders = []
                scanError = error.localizedDescription
            }
        }
    }

    /// The Markdown files that a wiki link can name. Piper builds the list again
    /// only after a path or a title changes, not after each save.
    var wikiTargets: [EditorOpenRequest.WikiTarget] {
        let files = files
        if let cachedWikiTargets { return cachedWikiTargets }
        let targets = files.filter(\.isMarkdown).map { file in
            EditorOpenRequest.WikiTarget(path: file.id, target: (file.id as NSString).deletingPathExtension, title: file.title)
        }
        cachedWikiTargets = targets
        return targets
    }

    /// Takes the paths of a group of watcher events. A change to a file updates
    /// the entry of that file. A save that wrote what `files` holds changes nothing.
    /// Any other change, such as a new folder, scans the folder again.
    func filesChanged(_ paths: [String]) {
        guard !loading, scanError == nil, paths.count <= Metrics.incrementalLimit else { return reload() }
        var updated = files
        for path in paths {
            let url = URL(fileURLWithPath: path)
            guard let relative = vault.relativePath(for: url) else { return reload() }
            let parts = relative.split(separator: "/")
            if parts.contains(where: { $0.hasPrefix(".") || Vault.skippedFolders.contains(String($0)) }) { continue }
            let index = updated.firstIndex { $0.relativePath == relative }
            let fileURL = vault.root.appendingPathComponent(relative)
            var isDirectory: ObjCBool = false
            if FileManager.default.fileExists(atPath: fileURL.path, isDirectory: &isDirectory),
               (try? fileURL.resourceValues(forKeys: [.isHiddenKey]).isHidden) != true {
                guard !isDirectory.boolValue else { return reload() }
                let folder = (relative as NSString).deletingLastPathComponent
                guard folder.isEmpty || folders.contains(folder) else { return reload() }
                guard let file = try? vault.scannedFile(relative) else {
                    if let index { updated.remove(at: index) }
                    continue
                }
                if let index {
                    if updated[index] != file { updated[index] = file }
                } else {
                    let position = updated.firstIndex {
                        $0.relativePath.localizedStandardCompare(relative) == .orderedDescending
                    } ?? updated.endIndex
                    updated.insert(file, at: position)
                }
            } else if folders.contains(where: { $0 == relative || $0.hasPrefix(relative + "/") }) {
                return reload()
            } else if let index {
                updated.remove(at: index)
            }
        }
        guard updated.count != files.count || zip(updated, files).contains(where: { $0 != $1 }) else { return }
        let previous = files
        files = updated
        delegate?.library(self, didScan: previous)
    }

    func chooseWiki() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.prompt = "Add"
        panel.message = "Choose folders. Each folder gets a tab."
        guard panel.runModal() == .OK else { return }
        addWikiFolders(panel.urls.map(\.path))
    }

    /// True while a folder can leave the list. The last folder stays, because
    /// the window needs one folder to show.
    var canRemoveFolder: Bool { wikiPaths.count > 1 }

    /// Takes a folder off the folder list and its tab off the feed paper. The folder on disk does not change.
    ///
    /// The active folder moves to the next folder in the list first.
    func removeWikiFolder(_ path: String) {
        guard canRemoveFolder, let index = wikiPaths.firstIndex(of: path) else { return }
        if path == wikiPath {
            let next = wikiPaths[index == 0 ? 1 : index - 1]
            changeWiki(to: next)
            guard wikiPath == next else { return }
        }
        wikiPaths.removeAll { $0 == path }
    }

    func addWikiFolders(_ paths: [String]) {
        guard let first = paths.first, delegate?.librarySettle(self) ?? true else { return }
        for path in paths { registerWikiFolder(path) }
        changeWiki(to: first)
    }

    func changeWiki(to path: String) {
        guard delegate?.librarySettle(self) ?? true else { return }
        wikiPath = registerWikiFolder(path)
        files = []
        folders = []
        delegate?.libraryDidChangeFolder(self)
        reload()
    }

    private static func targetsDiffer(_ old: [VaultFile], _ new: [VaultFile]) -> Bool {
        old.count != new.count || zip(old, new).contains { $0.relativePath != $1.relativePath || $0.title != $1.title }
    }

    /// Returns the listed path of the folder, and adds the folder when the list
    /// does not have it. Two paths to the same folder are one folder.
    @discardableResult private func registerWikiFolder(_ path: String) -> String {
        let root = Vault(path: path).root
        if let existing = wikiPaths.first(where: { Vault(path: $0).root == root }) { return existing }
        wikiPaths.append(path)
        return path
    }
}

extension Library {
    enum Metrics {
        /// The most changed paths in one group of watcher events that Piper
        /// applies one by one. More paths scan the folder again.
        static let incrementalLimit = 64
    }
}
