import AppKit
import Feeds
import Foundation
import History
import Observation

/// The default web browser of macOS.
struct DefaultBrowser: Equatable, Sendable {
    /// The name that Piper shows.
    let name: String
    /// False if `BrowserCatalog` cannot read the history of the browser.
    let isSupported: Bool

    /// Asks macOS for the app that opens web pages.
    static func current() -> DefaultBrowser? {
        guard let probe = URL(string: "https://example.com"),
              let app = NSWorkspace.shared.urlForApplication(toOpen: probe) else { return nil }
        if let name = Bundle(url: app)?.bundleIdentifier.flatMap(BrowserCatalog.browserName(forBundleIdentifier:)) {
            return DefaultBrowser(name: name, isSupported: true)
        }
        return DefaultBrowser(name: app.deletingPathExtension().lastPathComponent, isSupported: false)
    }
}

/// Finds the sites of recent history of the default browser and discovers a feed
/// for each site, powering Sites You Read Often in Add Feed.
///
/// History stays on the Mac. The scan sends one request to the home page of
/// each site, and a few more to confirm the feeds that the page names.
@MainActor
@Observable
final class SiteScan {

    enum State: Equatable {
        case idle
        case scanning
        case failed(String)
    }

    // MARK: - Properties

    /// Add Feed scans history again when it opens if the last scan is older than this.
    static let scanInterval: TimeInterval = 86_400
    /// The number of sites that the scan probes at the same time.
    nonisolated static let parallelScans = 4

    private(set) var state = State.idle
    /// The default browser at the last check.
    private(set) var browser: DefaultBrowser?
    /// The history of `browser`. Nil if Piper does not support the browser, or found no history of it.
    private(set) var source: HistorySource?
    private(set) var lastScan: Date?

    var blockedSites: [String] {
        didSet { preferences.set(blockedSites, forKey: AppDefaults.Key.blockedSites) }
    }

    var usesHistory: Bool {
        didSet {
            guard oldValue != usesHistory else { return }
            preferences.set(usesHistory, forKey: AppDefaults.Key.usesBrowserHistory)
            if usesHistory {
                scan()
            } else {
                running?.cancel()
                running = nil
                feeds.replaceSuggestions([])
                state = .idle
            }
        }
    }

    @ObservationIgnored private var running: Task<Void, Never>?
    @ObservationIgnored private let feeds: FeedStore
    @ObservationIgnored private let messages: Messages
    @ObservationIgnored private let preferences: UserDefaults
    @ObservationIgnored private let library: URL
    @ObservationIgnored private let defaultBrowser: @Sendable () -> DefaultBrowser?

    // MARK: - Initialization

    /// - Parameters:
    ///   - library: The Library folder that holds the history of the browsers.
    ///   - defaultBrowser: Gives the default browser. A test gives its own.
    init(feeds: FeedStore, messages: Messages, preferences: UserDefaults, library: URL = BrowserCatalog.userLibrary,
         defaultBrowser: @escaping @Sendable () -> DefaultBrowser? = { DefaultBrowser.current() }) {
        self.feeds = feeds
        self.messages = messages
        self.preferences = preferences
        self.library = library
        self.defaultBrowser = defaultBrowser
        blockedSites = Self.storedBlockedSites(in: preferences)
        usesHistory = Self.storedUsesHistory(in: preferences)
        lastScan = preferences.object(forKey: AppDefaults.Key.siteScanDate) as? Date
    }

    // MARK: - Preferences

    /// Reads the blocked sites. A list from before the adult sites were defaults gets them once.
    private static func storedBlockedSites(in preferences: UserDefaults) -> [String] {
        let stored = preferences.stringArray(forKey: AppDefaults.Key.blockedSites)
        guard !preferences.bool(forKey: AppDefaults.Key.blockedAdultSitesAdded) else { return stored ?? BlockedSites.defaults }
        preferences.set(true, forKey: AppDefaults.Key.blockedAdultSitesAdded)
        guard let stored else { return BlockedSites.defaults }
        let sites = BlockedSites.addingAdultSites(to: stored)
        preferences.set(sites, forKey: AppDefaults.Key.blockedSites)
        return sites
    }

    /// Reads the switch, which is on by default. A browser choice of None from an older Piper turns it off.
    private static func storedUsesHistory(in preferences: UserDefaults) -> Bool {
        if let choice = preferences.string(forKey: AppDefaults.Key.historySource) {
            preferences.set(choice != "none", forKey: AppDefaults.Key.usesBrowserHistory)
            preferences.removeObject(forKey: AppDefaults.Key.historySource)
        }
        return preferences.object(forKey: AppDefaults.Key.usesBrowserHistory) as? Bool ?? true
    }

    // MARK: - Scanning

    /// Finds the default browser and its history again.
    @discardableResult
    func refreshSource() -> Task<Void, Never> {
        Task { await findSource() }
    }

    /// Scans if the last scan is older than one day. Add Feed calls it when it opens.
    func scanIfStale(now: Date = Date()) {
        guard let lastScan else { scan(); return }
        if now.timeIntervalSince(lastScan) > Self.scanInterval { scan() }
    }

    /// Reads the history of the default browser. Returns the scan, or nil if history is off or a scan runs now.
    @discardableResult
    func scan() -> Task<Void, Never>? {
        guard usesHistory, state != .scanning else { return nil }
        state = .scanning
        let blocked = blockedSites
        let task = Task {
            await findSource()
            guard !Task.isCancelled else { return }
            guard let source, !source.needsAccess else {
                state = .failed(missingSourceReason)
                return
            }
            let (digest, error) = await Self.digest(source, blocked: blocked)
            guard !Task.isCancelled else { return }
            if let error { messages.report(error) }
            guard !digest.sites.isEmpty else {
                state = .failed("Piper found no sites in the last \(HistoryDigest.days) days of \(source.displayName) history.")
                return
            }
            let suggestions = await Self.suggestions(for: digest.sites)
            guard !Task.isCancelled else { return }
            feeds.replaceSuggestions(suggestions)
            let now = Date()
            lastScan = now
            preferences.set(now, forKey: AppDefaults.Key.siteScanDate)
            state = .idle
        }
        running = task
        return task
    }

    // MARK: - Parts

    private func findSource() async {
        let (library, defaultBrowser) = (library, defaultBrowser)
        (browser, source) = await Task.detached {
            let browser = defaultBrowser()
            guard let browser, browser.isSupported else { return (browser, nil) }
            return (browser, BrowserCatalog.source(ofBrowser: browser.name, library: library))
        }.value
    }

    /// Why Piper cannot read the history of the default browser.
    private var missingSourceReason: String {
        guard let browser else { return "Piper found no default browser on this Mac." }
        guard browser.isSupported else { return "Piper cannot read the history of \(browser.name), your default browser." }
        guard let source else { return "Piper found no history of \(browser.name), your default browser." }
        return "Piper needs Full Disk Access to read \(source.displayName). Open Settings > Feeds."
    }

    /// Reads the last `HistoryDigest.days` of visits from the source.
    private nonisolated static func digest(_ source: HistorySource, blocked: [String]) async -> (HistoryDigest, Error?) {
        await Task.detached {
            let now = Date()
            let since = now.addingTimeInterval(-Double(HistoryDigest.days) * 86_400)
            do {
                let visits = try HistoryReader.read(source, since: since)
                return (HistoryDigest(visits: visits, blocked: blocked, now: now), nil)
            } catch {
                return (HistoryDigest(visits: [], blocked: blocked, now: now), error)
            }
        }.value
    }

    /// Looks for a feed on the home page of each site, a few sites at a time.
    private nonisolated static func suggestions(for sites: [DigestSite]) async -> [Suggestion] {
        await withTaskGroup(of: Suggestion.self) { group in
            var queue = sites[...]
            var results: [Suggestion] = []
            func next() {
                guard let site = queue.popFirst() else { return }
                group.addTask {
                    let feed = (try? await FeedDiscovery.find("https://" + site.host))?.first
                    return Suggestion(host: site.host, feedURL: feed?.url, title: feed?.title,
                                      visits: site.visits, score: site.score)
                }
            }
            for _ in 0..<Self.parallelScans { next() }
            for await suggestion in group {
                results.append(suggestion)
                next()
            }
            return results
        }
    }
}
