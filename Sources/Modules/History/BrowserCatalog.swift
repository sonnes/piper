import Foundation

/// How a source stores its data.
public enum HistorySourceFormat: String, Sendable {
    case chromium
    case firefox
    case safari
}

/// One browser profile on this Mac.
public struct HistorySource: Identifiable, Hashable, Sendable {
    public let id: String
    /// The name of the browser.
    public let name: String
    /// The database file. Nil when macOS refuses access to the source.
    public let database: URL?
    public let format: HistorySourceFormat

    public init(id: String, name: String, database: URL?, format: HistorySourceFormat) {
        self.id = id
        self.name = name
        self.database = database
        self.format = format
    }

    public var needsAccess: Bool { database == nil }
}

/// Finds the history of one browser under the Library folder of the user.
public enum BrowserCatalog {

    private struct BrowserFolder {
        let name: String
        let path: String
        let format: HistorySourceFormat
    }

    private static let folders = [
        BrowserFolder(name: "Chrome", path: "Google/Chrome", format: .chromium),
        BrowserFolder(name: "Arc", path: "Arc/User Data", format: .chromium),
        BrowserFolder(name: "Dia", path: "Dia/User Data", format: .chromium),
        BrowserFolder(name: "Brave", path: "BraveSoftware/Brave-Browser", format: .chromium),
        BrowserFolder(name: "Edge", path: "Microsoft Edge", format: .chromium),
        BrowserFolder(name: "Chromium", path: "Chromium", format: .chromium),
        BrowserFolder(name: "Firefox", path: "Firefox/Profiles", format: .firefox),
        BrowserFolder(name: "Zen", path: "zen/Profiles", format: .firefox)
    ]

    /// The folder of the Safari profiles under the Library folder. Each profile is a folder with a UUID name.
    /// The main history of Safari is not in it.
    private static let safariProfiles = "Containers/com.apple.Safari/Data/Library/Safari/Profiles"

    /// The Library folder of the user.
    public static let userLibrary = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library")

    /// Each profile of one browser that has a history database. A profile that macOS blocks has `needsAccess`.
    /// Empty if the browser is not in the catalog, or if it has no history on this Mac.
    public static func profiles(ofBrowser name: String, library: URL = userLibrary) -> [HistorySource] {
        if name == "Safari" { return safari(in: library) }
        guard let folder = folders.first(where: { $0.name == name }) else { return [] }
        return browser(in: library.appendingPathComponent("Application Support").appendingPathComponent(folder.path), folder)
    }

    /// Maps a macOS browser bundle identifier to its `BrowserCatalog` browser name. An edition
    /// that keeps its history in a folder of its own, such as Chrome Canary, gives nil.
    public static func browserName(forBundleIdentifier bundleID: String) -> String? {
        switch bundleID.lowercased() {
        case "com.apple.safari": return "Safari"
        case "com.google.chrome": return "Chrome"
        case "company.thebrowser.browser": return "Arc"
        case "company.thebrowser.dia": return "Dia"
        case "com.brave.browser": return "Brave"
        case "com.microsoft.edgemac": return "Edge"
        case "org.chromium.chromium": return "Chromium"
        case "org.mozilla.firefox", "org.mozilla.nightly": return "Firefox"
        case "app.zen-browser.zen", "org.mozilla.zen": return "Zen"
        default: return nil
        }
    }

    // MARK: - Private

    private static func browser(in folder: URL, _ browser: BrowserFolder) -> [HistorySource] {
        profiles(in: folder, name: browser.name, format: browser.format) { name in
            guard browser.format == .chromium else { return "places.sqlite" }
            return name == "Default" || name.hasPrefix("Profile ") ? "History" : nil
        }
    }

    private static func safari(in library: URL) -> [HistorySource] {
        let main = source("Safari", .safari, database: library.appendingPathComponent("Safari/History.db"))
        return [main].compactMap { $0 }
            + profiles(in: library.appendingPathComponent(safariProfiles), name: "Safari", format: .safari) { _ in "History.db" }
    }

    /// The profiles in the subfolders of `folder`. `file` gives the database of a subfolder, or nil if it is no
    /// profile. If macOS refuses to list `folder`, one source stands for its profiles and has `needsAccess`.
    private static func profiles(in folder: URL, name: String, format: HistorySourceFormat,
                                 file: (String) -> String?) -> [HistorySource] {
        do {
            return try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted().compactMap { subfolder in
                file(subfolder).flatMap { file in
                    source(name, format, database: folder.appendingPathComponent(subfolder).appendingPathComponent(file))
                }
            }
        } catch CocoaError.fileReadNoSuchFile {
            return []
        } catch {
            return [HistorySource(id: folder.path, name: name, database: nil, format: format)]
        }
    }

    /// Nil if the file does not exist. An open is the test, because macOS can show a file and refuse to read it.
    private static func source(_ name: String, _ format: HistorySourceFormat, database: URL) -> HistorySource? {
        let descriptor = open(database.path, O_RDONLY)
        if descriptor < 0, errno == ENOENT || errno == ENOTDIR { return nil }
        if descriptor >= 0 { close(descriptor) }
        return HistorySource(id: database.path, name: name, database: descriptor >= 0 ? database : nil, format: format)
    }
}
