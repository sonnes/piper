import AppKit
import Feeds
import Foundation
import History
import Observation
import OSLog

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

/// Keeps the suggested feeds and the read pages current with the history of the default browser.
///
/// History stays on the Mac. Once a week, the scan sends one request to the home page of
/// each site, and a few more to confirm the feeds that the page names. It fetches the feed
/// of each site that the user does not subscribe to.
@MainActor
@Observable
final class SiteScan {

    enum State: Equatable {
        case idle
        case scanning
        case failed(String)
    }

    // MARK: - Properties

    static let scanInterval: TimeInterval = 3_600
    /// The scan looks for the feeds of a site again after this time.
    nonisolated static let checkInterval: TimeInterval = 7 * 86_400
    /// The number of sites that the scan probes at the same time.
    nonisolated static let parallelScans = FeedStore.parallelFetches

    private nonisolated static let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "com.piper", category: "SiteScan")

    private(set) var state = State.idle
    /// The default browser at the last check.
    private(set) var browser: DefaultBrowser?
    /// The profiles of `browser`. Empty if Piper does not support the browser, or found no history of it.
    private(set) var profiles: [HistorySource] = []

    /// True if macOS blocks the history of each profile.
    var needsAccess: Bool { !profiles.isEmpty && profiles.allSatisfy(\.needsAccess) }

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
                feeds.clearHistory()
                state = .idle
            }
        }
    }

    @ObservationIgnored private var running: Task<Void, Never>?
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private let feeds: FeedStore
    @ObservationIgnored private let preferences: UserDefaults
    @ObservationIgnored private let session: URLSession
    @ObservationIgnored private let library: URL
    @ObservationIgnored private let defaultBrowser: @Sendable () -> DefaultBrowser?

    // MARK: - Initialization

    /// - Parameters:
    ///   - session: Gets the pages and the feeds of the sites.
    ///   - library: The Library folder that holds the history of the browsers.
    ///   - defaultBrowser: Gives the default browser. A test gives its own.
    init(feeds: FeedStore, preferences: UserDefaults, session: URLSession = .shared,
         library: URL = BrowserCatalog.userLibrary,
         defaultBrowser: @escaping @Sendable () -> DefaultBrowser? = { DefaultBrowser.current() }) {
        self.feeds = feeds
        self.preferences = preferences
        self.session = session
        self.library = library
        self.defaultBrowser = defaultBrowser
        blockedSites = Self.storedBlockedSites(in: preferences)
        usesHistory = Self.storedUsesHistory(in: preferences)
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
        Task { await findProfiles() }
    }

    /// Scans now, and then each hour. Only the app calls it, so a test reads no history of the user.
    func start() {
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: Self.scanInterval, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.scan() }
        }
        scan()
    }

    /// Reads the history of the default browser. Returns the scan, or nil if history is off or a scan runs now.
    @discardableResult
    func scan(now: Date = Date()) -> Task<Void, Never>? {
        guard usesHistory, state != .scanning else { return nil }
        state = .scanning
        let task = Task {
            await findProfiles()
            guard !Task.isCancelled else { return }
            let history = await readHistory(now: now)
            defer { Self.logger.notice("\(history.logLine, privacy: .public)") }
            guard !Task.isCancelled else { return }
            guard history.profilesRead > 0 else {
                state = .failed(history.errors.first?.localizedDescription ?? missingHistoryReason)
                return
            }
            do {
                try await update(from: history.visits, now: now)
                state = .idle
            } catch is CancellationError {
                // The switch went off, and it set the state.
            } catch {
                state = .failed(error.localizedDescription)
            }
        }
        running = task
        return task
    }

    // MARK: - Parts

    private func findProfiles() async {
        let (library, defaultBrowser) = (library, defaultBrowser)
        (browser, profiles) = await Task.detached {
            let browser = defaultBrowser()
            guard let browser, browser.isSupported else { return (browser, []) }
            return (browser, BrowserCatalog.profiles(ofBrowser: browser.name, library: library))
        }.value
    }

    private func readHistory(now: Date) async -> HistoryRead {
        let (profiles, blocked) = (profiles, blockedSites)
        return await Task.detached {
            let since = now.addingTimeInterval(-Double(HistoryDigest.days) * 86_400)
            return HistoryReader.read(profiles, since: since, blockedSites: blocked)
        }.value
    }

    /// Why Piper cannot read the history of the default browser.
    private var missingHistoryReason: String {
        guard let browser else { return "Piper found no default browser on this Mac." }
        guard browser.isSupported else { return "Piper cannot read the history of \(browser.name), your default browser." }
        guard needsAccess else { return "Piper found no history of \(browser.name), your default browser." }
        return "Piper needs Full Disk Access to read \(browser.name). Open Settings > Feeds."
    }

    /// Finds the sites, fetches the suggested feeds, then matches the visits to the articles.
    private func update(from visits: [Visit], now: Date) async throws {
        let blocked = blockedSites
        let excluded = feeds.subscribedHosts.union(feeds.ignoredHosts)
        let digest = await Task.detached {
            HistoryDigest(visits: visits, blocked: blocked, excluded: excluded, now: now)
        }.value
        try Task.checkCancellation()

        let sites = await Self.sites(of: digest, known: feeds.suggestions, session: session, limiter: feeds.limiter, now: now)
        try Task.checkCancellation()
        feeds.replaceSuggestions(sites)

        let suggestedRefresh = feeds.refreshSuggested(now: now)
        await withTaskCancellationHandler {
            await suggestedRefresh.value
        } onCancel: {
            suggestedRefresh.cancel()
        }
        try Task.checkCancellation()

        let ignored = feeds.ignoredHosts
        let (links, readSites, stored) = (feeds.articleLinks(), ReadLog.sites(of: feeds), feeds.readPages(now: now))
        let log = await Task.detached {
            let shown = visits.filter { visit in BlockedSites.host(of: visit.url).map { !ignored.contains($0) } ?? false }
            return ReadLog(visits: shown, links: links, sites: readSites, stored: stored)
        }.value
        try Task.checkCancellation()
        feeds.replaceReadPages(log.pages, readArticleIDs: log.readArticleIDs)
    }

    /// The sites of the digest with their feeds, a few sites at a time, then the earlier sites that did
    /// not rank. An earlier site stays while it has visits, or while its last check still counts.
    private nonisolated static func sites(of digest: HistoryDigest, known: [Suggestion], session: URLSession,
                                          limiter: FeedFetchLimiter, now: Date) async -> [Suggestion] {
        let known = Dictionary(known.map { ($0.host, $0) }, uniquingKeysWith: { first, _ in first })
        var results: [Suggestion] = []
        await withTaskGroup(of: Suggestion.self) { group in
            var queue = digest.sites[...]
            func next() {
                guard !Task.isCancelled, let site = queue.popFirst() else { return }
                let earlier = known[site.host]
                group.addTask { await check(site, earlier: earlier, session: session, limiter: limiter, now: now) }
            }
            for _ in 0..<Self.parallelScans { next() }
            for await suggestion in group {
                results.append(suggestion)
                next()
            }
        }
        let ranked = Set(results.map(\.host))
        for (host, site) in known where !ranked.contains(host) {
            let visits = digest.visitCounts[host] ?? 0
            if visits > 0 || isChecked(site, now: now) { results.append(site.with(visits: visits, score: 0)) }
        }
        return results
    }

    private nonisolated static func isChecked(_ site: Suggestion, now: Date) -> Bool {
        site.checkedAt.map { now.timeIntervalSince($0) < checkInterval } ?? false
    }

    /// Looks for the feeds on the home page of a site, if the last look is older than `checkInterval`.
    private nonisolated static func check(_ site: DigestSite, earlier: Suggestion?, session: URLSession,
                                          limiter: FeedFetchLimiter, now: Date) async -> Suggestion {
        if let earlier, isChecked(earlier, now: now) { return earlier.with(visits: site.visits, score: site.score) }
        do {
            let found = try await limiter.withSlot {
                try await FeedDiscovery.find("https://" + site.host, session: session)
            }
            return Suggestion(host: site.host, feedURL: found.first?.url, title: found.first?.title,
                              visits: site.visits, score: site.score, checkedAt: now, feedCount: found.count)
        } catch is CancellationError {
            return Suggestion(host: site.host, feedURL: earlier?.feedURL, title: earlier?.title,
                              visits: site.visits, score: site.score,
                              checkedAt: earlier?.checkedAt, feedCount: earlier?.feedCount ?? 0)
        } catch {
            // A Mac with no network did not look at the site, so the next scan looks again.
            let offline = [.notConnectedToInternet, .networkConnectionLost, .dataNotAllowed, .cancelled]
                .contains((error as? URLError)?.code)
            return Suggestion(host: site.host, feedURL: earlier?.feedURL, title: earlier?.title,
                              visits: site.visits, score: site.score,
                              checkedAt: offline ? earlier?.checkedAt : now, feedCount: earlier?.feedCount ?? 0)
        }
    }
}
