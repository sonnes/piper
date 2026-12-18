import AppKit
import Feeds
import Foundation
import History
import Observation

/// Finds the sites of recent browser history from one selected or auto-detected browser
/// and discovers a feed for each site, powering Sites You Read Often in Add Feed.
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

    nonisolated static let automaticSourceID = "auto"
    nonisolated static let disabledSourceID = "none"
    /// Add Feed scans history again when it opens if the last scan is older than this.
    static let scanInterval: TimeInterval = 86_400
    /// The number of sites that the scan probes at the same time.
    nonisolated static let parallelScans = 4

    private(set) var state = State.idle
    private(set) var sources: [HistorySource] = []
    private(set) var lastScan: Date?

    var blockedSites: [String] {
        didSet { preferences.set(blockedSites, forKey: AppDefaults.Key.blockedSites) }
    }

    /// Either `automaticSourceID`, `disabledSourceID`, or a single `HistorySource.id`.
    var selectedSourceID: String {
        didSet {
            preferences.set(selectedSourceID, forKey: AppDefaults.Key.historySource)
            guard oldValue != selectedSourceID else { return }
            if selectedSourceID == Self.disabledSourceID {
                feeds.replaceSuggestions([])
                state = .idle
            } else {
                scan()
            }
        }
    }

    @ObservationIgnored private let feeds: FeedStore
    @ObservationIgnored private let messages: Messages
    @ObservationIgnored private let preferences: UserDefaults

    // MARK: - Initialization

    init(feeds: FeedStore, messages: Messages, preferences: UserDefaults) {
        self.feeds = feeds
        self.messages = messages
        self.preferences = preferences
        blockedSites = preferences.stringArray(forKey: AppDefaults.Key.blockedSites) ?? BlockedSites.defaults
        selectedSourceID = preferences.string(forKey: AppDefaults.Key.historySource) ?? Self.automaticSourceID
        lastScan = preferences.object(forKey: AppDefaults.Key.siteScanDate) as? Date
    }

    // MARK: - Source Resolution

    /// Resolves the single active browser source for the current `selectedSourceID`.
    func activeSource(defaultBrowser: String? = SiteScan.defaultBrowserName()) -> HistorySource? {
        Self.resolveSource(from: sources, selection: selectedSourceID, defaultBrowserName: defaultBrowser)
    }

    /// Pure single-source resolver shared with unit tests.
    nonisolated static func resolveSource(
        from sources: [HistorySource],
        selection: String,
        defaultBrowserName: String?,
        now: Date = Date()
    ) -> HistorySource? {
        if selection == disabledSourceID { return nil }
        if selection != automaticSourceID, let explicit = sources.first(where: { $0.id == selection }) {
            return explicit
        }
        return BrowserCatalog.autoDetectedSource(from: sources, defaultBrowserName: defaultBrowserName, now: now)
    }

    /// Returns the `BrowserCatalog` name of the user's system default web browser on macOS, if recognized.
    nonisolated static func defaultBrowserName() -> String? {
        guard let probe = URL(string: "https://example.com"),
              let appURL = NSWorkspace.shared.urlForApplication(toOpen: probe),
              let bundleID = Bundle(url: appURL)?.bundleIdentifier else { return nil }
        return BrowserCatalog.browserName(forBundleIdentifier: bundleID)
    }

    // MARK: - Scanning

    func refreshSources() {
        Task {
            sources = await Task.detached { BrowserCatalog.sources() }.value
        }
    }

    /// Scans if the last scan is older than one day. Add Feed calls it when it opens.
    func scanIfStale(now: Date = Date()) {
        guard selectedSourceID != Self.disabledSourceID else { return }
        guard let lastScan else { return scan() }
        if now.timeIntervalSince(lastScan) > Self.scanInterval { scan() }
    }

    func scan() {
        guard state != .scanning else { return }
        let selection = selectedSourceID
        if selection == Self.disabledSourceID {
            feeds.replaceSuggestions([])
            state = .idle
            return
        }
        state = .scanning
        let blocked = blockedSites
        Task {
            let found = await Task.detached { BrowserCatalog.sources() }.value
            let defaultBrowser = await Task.detached { Self.defaultBrowserName() }.value
            sources = found
            guard let chosen = Self.resolveSource(from: found, selection: selection, defaultBrowserName: defaultBrowser) else {
                state = .failed("Piper found no browser history on this Mac.")
                return
            }
            guard !chosen.needsAccess else {
                state = .failed("Piper needs Full Disk Access to read \(chosen.displayName). Open Settings > Feeds.")
                return
            }
            let (digest, error) = await Self.digest(chosen, blocked: blocked)
            if let error { messages.report(error) }
            guard !digest.sites.isEmpty else {
                state = .failed("Piper found no sites in the last \(HistoryDigest.days) days of \(chosen.displayName) history.")
                return
            }
            feeds.replaceSuggestions(await Self.suggestions(for: digest.sites))
            let now = Date()
            lastScan = now
            preferences.set(now, forKey: AppDefaults.Key.siteScanDate)
            state = .idle
        }
    }

    // MARK: - Parts

    /// Reads the last `HistoryDigest.days` of visits from the single chosen browser source.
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
