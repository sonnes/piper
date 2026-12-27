import AppKit
import Foundation
import ImageIO
import PiperCore

/// Finds and keeps the icon of each site, as NetNewsWire does.
///
/// The store reads the icon links of the home page of the site. If the page
/// names no icon that loads, it tries `/favicon.ico`. It keeps each icon as a
/// file, so a restart does not fetch it again. It keeps the decoded images of
/// recent sites in memory, by host.
@MainActor
public final class FaviconStore {

    nonisolated static let imageLimit = 256
    nonisolated static let parallelLoads = 4

    private let folder: URL
    private let session: URLSession
    private let limiter = FeedFetchLimiter(limit: FaviconStore.parallelLoads)
    /// The decoded icon of each recent host. The system can drop entries.
    private let images: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = FaviconStore.imageLimit
        return cache
    }()
    /// The searches that run now, by host.
    private var loads: [String: Task<Data?, Never>] = [:]
    /// The hosts with no icon. A host with no icon waits for the next launch.
    private var missing: Set<String> = []

    public init(folder: URL? = nil, session: URLSession = .shared) {
        self.folder = folder ?? DataFolder.url.appendingPathComponent("Favicons")
        self.session = session
    }

    /// The decoded icon of the host, if the store holds it now. Starts no search.
    public func image(for host: String) -> NSImage? {
        images.object(forKey: Site(host: host).key as NSString)
    }

    /// The decoded icon of the host. Reads the kept icon, or looks for one on the site.
    public func loadImage(for host: String) async -> NSImage? {
        let host = Site(host: host).key
        if let image = images.object(forKey: host as NSString) { return image }
        guard let data = await load(host).value, let image = NSImage(data: data) else { return nil }
        images.setObject(image, forKey: host as NSString)
        return image
    }

    /// Reads the kept icon of the host, or looks for one on the site. One
    /// launch looks once for each host. The task gives nil if the site has no icon.
    @discardableResult
    public func load(_ host: String) -> Task<Data?, Never> {
        let host = Site(host: host).key
        if let task = loads[host] { return task }
        guard !host.isEmpty, !missing.contains(host) else { return Task { nil } }
        let file = folder.appendingPathComponent(host)
        let session = session
        let folder = folder
        let limiter = limiter
        let task = Task { () -> Data? in
            defer { loads[host] = nil }
            if let data = await Self.readKept(file) { return data }
            guard let data = await limiter.withSlot({ await Self.find(host, session: session) }) else {
                missing.insert(host)
                return nil
            }
            await Self.keep(data, in: folder, as: file)
            return data
        }
        loads[host] = task
        return task
    }

    /// The kept icon file, read off the main actor. Nil when the file is missing or is no image.
    private nonisolated static func readKept(_ file: URL) async -> Data? {
        await Task.detached {
            guard let data = try? Data(contentsOf: file), isImage(data) else { return nil }
            return data
        }.value
    }

    /// Writes the icon file off the main actor. A failed write costs only a fetch at the next launch.
    private nonisolated static func keep(_ data: Data, in folder: URL, as file: URL) async {
        await Task.detached {
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try? data.write(to: file, options: .atomic)
        }.value
    }

    /// The first icon of the site that loads as an image.
    nonisolated static func find(_ host: String, session: URLSession) async -> Data? {
        for candidate in await candidates(host, session: session) {
            if let data = try? await get(candidate, session: session), isImage(data) { return data }
        }
        return nil
    }

    /// The icon links of the home page, then `/favicon.ico`, then the Apple touch icons.
    nonisolated static func candidates(_ host: String, session: URLSession) async -> [URL] {
        guard let home = URL(string: "https://\(host)/") else { return [] }
        var links: [String] = []
        var touchIcons: [String] = []
        if let page = try? await get(home, session: session) {
            let metadata = HTMLMetadataParser.htmlMetadata(with: ParserData(url: home.absoluteString, data: page))
            links = metadata.favicons.filter { !($0.type ?? "").contains("svg") }.compactMap(\.urlString)
                .filter { !$0.lowercased().hasSuffix(".svg") }
            touchIcons = metadata.appleTouchIcons.compactMap(\.urlString)
        }
        let all = links + ["https://\(host)/favicon.ico"] + touchIcons
        var seen = Set<String>()
        return all.filter { seen.insert($0).inserted }.compactMap(URL.init(string:))
    }

    nonisolated static func isImage(_ data: Data) -> Bool {
        guard !data.isEmpty, let source = CGImageSourceCreateWithData(data as CFData, nil) else { return false }
        return CGImageSourceGetCount(source) > 0
    }

    private nonisolated static func get(_ url: URL, session: URLSession) async throws -> Data {
        let (data, response) = try await session.data(for: URLRequest(url: url, timeoutInterval: FeedFetch.timeout))
        if let status = (response as? HTTPURLResponse)?.statusCode, !(200..<300).contains(status) {
            throw FeedError("The server answered \(status).")
        }
        return data
    }
}
