import Foundation
import PiperCore

/// The result of one scan of the vault folder.
public struct VaultScan {

    /// Every regular file below the root, sorted by path.
    public let files: [VaultFile]
    /// Every folder below the root, sorted by path. A folder that holds no file
    /// is here, because the browser shows it.
    public let folders: [String]
    /// The files that Piper could not read, with the reason for each one.
    public let problems: [String]

    public init(files: [VaultFile], folders: [String] = [], problems: [String]) {
        self.files = files
        self.folders = folders
        self.problems = problems
    }
}

/// A folder of files that Piper browses.
///
/// The vault has no required layout, no required file names, and no required
/// metadata. Piper reads the folder and reports what is in it.
public struct Vault {

    // MARK: Properties

    /// The folder that Piper uses when the reader has chosen none.
    public static let defaultPath = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Desktop/Wiki").path

    /// The root folder, with symbolic links in the path resolved.
    public let root: URL

    /// The size limit for a file that Piper loads into memory during a scan.
    ///
    /// A larger file is listed with `isText` false and no text. The reader can
    /// still see its name, its size, and its date.
    public static let textSizeLimit = 4 * 1024 * 1024

    /// The most bytes of one file that a scan reads. A larger text file is
    /// listed with its header only. `file(_:)` reads the whole text.
    public static let headerSize = 4 * 1024

    /// The folder names that a scan does not enter.
    public static let skippedFolders: Set<String> = ["node_modules", "venv", "__pycache__"]

    // MARK: Lifecycle

    /// Makes a vault for a folder path. The path can start with a tilde and
    /// can pass through symbolic links.
    public init(path: String) {
        root = URL(fileURLWithPath: (path as NSString).expandingTildeInPath, isDirectory: true)
            .standardizedFileURL.resolvingSymlinksInPath()
    }

    /// True when the URL names a file or folder below the root.
    public func contains(_ url: URL) -> Bool {
        url.standardizedFileURL.resolvingSymlinksInPath().path.hasPrefix(root.path + "/")
    }

    /// The path from the root of a URL below the root, or nil for any other URL.
    public func relativePath(for url: URL) -> String? {
        contains(url) ? relativePath(of: url) : nil
    }

    /// Returns the URL for a path inside the vault.
    ///
    /// A path that starts with a slash is relative to the root. Any other path is
    /// relative to the folder of `document`, or to the root when `document` is nil.
    /// A path that leaves the root throws, and so does a path through a symbolic link.
    public func containedURL(_ path: String, relativeTo document: String? = nil) throws -> URL {
        let base = document.map { root.appendingPathComponent($0).deletingLastPathComponent() } ?? root
        let url = (path.hasPrefix("/")
            ? root.appendingPathComponent(String(path.dropFirst()))
            : base.appendingPathComponent(path)).standardizedFileURL
        guard url.path.hasPrefix(root.path + "/") else { throw PiperError("This path leaves the vault folder.") }
        var componentURL = root
        for component in url.path.dropFirst(root.path.count + 1).split(separator: "/") {
            componentURL.appendPathComponent(String(component))
            if (try? FileManager.default.destinationOfSymbolicLink(atPath: componentURL.path)) != nil {
                throw PiperError("Piper does not follow symbolic links inside the vault.")
            }
        }
        return url
    }

    // MARK: Files

    /// Lists every regular file below the root.
    ///
    /// The scan skips hidden files, symbolic links, and the folders in
    /// `skippedFolders`. A file that Piper cannot read goes into `problems`, and
    /// the scan continues. The scan lists the folders as well as the files,
    /// because a folder that holds no file is still a place to put one.
    public func scan() throws -> VaultScan {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: root.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            throw PiperError("The folder is unavailable. Make sure that it exists, or remove its tab and add the folder again.")
        }
        var problems: [String] = []
        let keys: [URLResourceKey] = [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey,
                                      .fileSizeKey, .contentModificationDateKey]
        guard let enumerator = FileManager.default.enumerator(
            at: root,
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles],
            errorHandler: { url, error in
                problems.append("\(url.lastPathComponent): \(error.localizedDescription)")
                return true
            }
        ) else { throw PiperError("Cannot read the vault folder.") }

        var files: [VaultFile] = []
        var folders: [String] = []
        for case let url as URL in enumerator {
            if Self.skippedFolders.contains(url.lastPathComponent) {
                enumerator.skipDescendants()
                continue
            }
            let values: URLResourceValues
            do { values = try url.resourceValues(forKeys: Set(keys)) }
            catch {
                problems.append("\(url.lastPathComponent): \(error.localizedDescription)")
                continue
            }
            if values.isSymbolicLink == true {
                enumerator.skipDescendants()
                continue
            }
            if values.isDirectory == true {
                folders.append(relativePath(of: url))
                continue
            }
            guard values.isRegularFile == true else { continue }
            let path = relativePath(of: url)
            do { files.append(try scannedFile(at: url, path: path, values: values)) }
            catch { problems.append("\(path): \(error.localizedDescription)") }
        }
        let sorted = files.sorted { $0.relativePath.localizedStandardCompare($1.relativePath) == .orderedAscending }
        let sortedFolders = folders.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        return VaultScan(files: sorted, folders: sortedFolders, problems: problems)
    }

    /// Reads the bytes of one file at a path inside the vault.
    public func read(_ path: String) throws -> Data {
        try Data(contentsOf: containedURL(path))
    }

    /// Reads one file at a path inside the vault, with its text and metadata.
    public func file(_ path: String) throws -> VaultFile {
        let url = try containedURL(path)
        let keys: [URLResourceKey] = [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]
        let values = try url.resourceValues(forKeys: Set(keys))
        guard values.isRegularFile == true else { throw PiperError("\(path) is not a file.") }
        return try file(at: url, path: relativePath(of: url), values: values)
    }

    /// Reads one file at a path inside the vault the way a scan reads it: a text
    /// file larger than `headerSize` comes with its header only.
    public func scannedFile(_ path: String) throws -> VaultFile {
        let url = try containedURL(path)
        let keys: [URLResourceKey] = [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]
        let values = try url.resourceValues(forKeys: Set(keys))
        guard values.isRegularFile == true else { throw PiperError("\(path) is not a file.") }
        return try scannedFile(at: url, path: relativePath(of: url), values: values)
    }

    /// Writes data to a path inside the vault.
    ///
    /// The write is atomic. Piper creates the parent folders that are missing.
    public func write(_ data: Data, to path: String) throws {
        let url = try containedURL(path)
        let folder = url.deletingLastPathComponent()
        if !FileManager.default.fileExists(atPath: folder.path) {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        try data.write(to: url, options: .atomic)
    }

    /// Writes UTF-8 text to a path inside the vault.
    public func write(_ text: String, to path: String) throws {
        try write(Data(text.utf8), to: path)
    }

    /// Adds UTF-8 text to the end of a file inside the vault. One blank line
    /// goes between the old text and the new text. A missing or empty file
    /// takes the new text as it is.
    ///
    /// Only a missing file counts as empty. Any other read failure, or a file
    /// that is not UTF-8, throws and leaves the file as it was.
    public func append(_ text: String, to path: String) throws {
        var current = ""
        do {
            guard let decoded = String(data: try read(path), encoding: .utf8) else {
                throw PiperError("\(path) is not UTF-8 text.")
            }
            current = decoded
        } catch CocoaError.fileReadNoSuchFile {
            current = ""
        }
        let separator = current.isEmpty || current.hasSuffix("\n\n") ? "" : current.hasSuffix("\n") ? "\n" : "\n\n"
        try write(current + separator + text.drop(while: \.isNewline), to: path)
    }

    /// Returns a path in `folder` that no file has: `base.ext`, or else
    /// `base-2.ext`, `base-3.ext`, and so on.
    public func freeName(_ base: String, ext: String, in folder: String) -> String {
        var path = (folder as NSString).appendingPathComponent("\(base).\(ext)")
        var number = 2
        while FileManager.default.fileExists(atPath: root.appendingPathComponent(path).path) {
            path = (folder as NSString).appendingPathComponent("\(base)-\(number).\(ext)")
            number += 1
        }
        return path
    }
}

// MARK: - Reading

private extension Vault {

    func relativePath(of url: URL) -> String {
        guard contains(url) else { return url.lastPathComponent }
        return String(url.standardizedFileURL.resolvingSymlinksInPath().path.dropFirst(root.path.count + 1))
    }

    func file(at url: URL, path: String, values: URLResourceValues) throws -> VaultFile {
        let size = values.fileSize ?? 0
        let modifiedAt = values.contentModificationDate ?? Date.distantPast
        var text: String?
        if size <= Self.textSizeLimit {
            let data = try Data(contentsOf: url)
            if !data.contains(0) { text = String(data: data, encoding: .utf8) }
        }
        return VaultFile(relativePath: path, size: size, modifiedAt: modifiedAt, text: text)
    }

    /// Reads at most `headerSize` bytes. A file that fits keeps all of its text.
    func scannedFile(at url: URL, path: String, values: URLResourceValues) throws -> VaultFile {
        let size = values.fileSize ?? 0
        guard size > Self.headerSize, size <= Self.textSizeLimit else {
            return try file(at: url, path: path, values: values)
        }
        let modifiedAt = values.contentModificationDate ?? Date.distantPast
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let data = try handle.read(upToCount: Self.headerSize) ?? Data()
        guard !data.contains(0), let header = Self.decodeHeader(data) else {
            return VaultFile(relativePath: path, size: size, modifiedAt: modifiedAt, text: nil)
        }
        return VaultFile(relativePath: path, size: size, modifiedAt: modifiedAt, header: header)
    }
}

// MARK: - Headers

extension Vault {

    /// Decodes UTF-8 bytes that can end inside a character of up to four bytes.
    static func decodeHeader(_ data: Data) -> String? {
        for cut in 0...3 where cut < data.count {
            if let text = String(data: data.dropLast(cut), encoding: .utf8) { return text }
        }
        return nil
    }
}
