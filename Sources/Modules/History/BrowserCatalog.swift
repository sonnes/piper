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
    public let name: String
    public let profile: String?
    /// The database file. Nil when macOS refuses access to the source.
    public let database: URL?
    public let format: HistorySourceFormat
    /// Modification timestamp of the history database file, when known.
    public let modifiedAt: Date?

    public init(id: String, name: String, profile: String?, database: URL?, format: HistorySourceFormat,
                modifiedAt: Date? = nil) {
        self.id = id
        self.name = name
        self.profile = profile
        self.database = database
        self.format = format
        self.modifiedAt = modifiedAt
    }

    public var needsAccess: Bool { database == nil }

    public var displayName: String {
        profile.map { "\(name) · \($0)" } ?? name
    }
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

    /// The Library folder of the user.
    public static let userLibrary = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library")

    /// The most recent readable profile of one browser. If macOS blocks each profile, the source has `needsAccess`.
    /// Nil if the browser is not in the catalog, or if it has no history on this Mac.
    public static func source(ofBrowser name: String, library: URL = userLibrary) -> HistorySource? {
        let profiles = profiles(ofBrowser: name, library: library)
        return mostRecent(in: profiles.filter { !$0.needsAccess }) ?? mostRecent(in: profiles)
    }

    /// Each profile of one browser that has a history database.
    static func profiles(ofBrowser name: String, library: URL) -> [HistorySource] {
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

    private static func mostRecent(in sources: [HistorySource]) -> HistorySource? {
        sources.max { lhs, rhs in
            let leftDate = lhs.modifiedAt ?? .distantPast
            let rightDate = rhs.modifiedAt ?? .distantPast
            if leftDate != rightDate { return leftDate < rightDate }
            if (lhs.profile == "Default") != (rhs.profile == "Default") {
                return rhs.profile == "Default"
            }
            return lhs.id > rhs.id
        }
    }

    private static func browser(in folder: URL, _ browser: BrowserFolder) -> [HistorySource] {
        guard FileManager.default.fileExists(atPath: folder.path) else { return [] }
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path) else {
            return [HistorySource(id: browser.name, name: browser.name, profile: nil, database: nil, format: browser.format)]
        }
        switch browser.format {
        case .chromium:
            let titles = chromiumProfileNames(in: folder)
            return names.filter { $0 == "Default" || $0.hasPrefix("Profile ") }.sorted().compactMap { name in
                source(browser, profile: titles[name] ?? name, database: folder.appendingPathComponent(name).appendingPathComponent("History"))
            }
        default:
            return names.sorted().compactMap { name in
                let profile = name.split(separator: ".", maxSplits: 1).last.map(String.init) ?? name
                return source(browser, profile: profile, database: folder.appendingPathComponent(name).appendingPathComponent("places.sqlite"))
            }
        }
    }

    private static func source(_ browser: BrowserFolder, profile: String, database: URL) -> HistorySource? {
        guard FileManager.default.fileExists(atPath: database.path) else { return nil }
        let readable = isReadable(database)
        return HistorySource(
            id: database.path,
            name: browser.name,
            profile: profile,
            database: readable ? database : nil,
            format: browser.format,
            modifiedAt: modificationDate(of: database)
        )
    }

    /// The profile names that a Chromium browser shows, by folder name.
    private static func chromiumProfileNames(in folder: URL) -> [String: String] {
        guard let data = try? Data(contentsOf: folder.appendingPathComponent("Local State")),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let profile = root["profile"] as? [String: Any],
              let cache = profile["info_cache"] as? [String: [String: Any]] else { return [:] }
        return cache.compactMapValues { $0["name"] as? String }
    }

    private static func safari(in library: URL) -> [HistorySource] {
        let database = library.appendingPathComponent("Safari/History.db")
        guard FileManager.default.fileExists(atPath: database.path) else { return [] }
        let readable = isReadable(database)
        return [HistorySource(
            id: database.path,
            name: "Safari",
            profile: nil,
            database: readable ? database : nil,
            format: .safari,
            modifiedAt: modificationDate(of: database)
        )]
    }

    private static func modificationDate(of url: URL) -> Date? {
        try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
    }

    /// An open is the test, because macOS can show a file and refuse to read it.
    private static func isReadable(_ url: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        try? handle.close()
        return true
    }
}
