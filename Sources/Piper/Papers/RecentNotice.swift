import Feeds
import Foundation
import History

/// What Recently Read says in place of its rows: why Piper reads no history, or what the last scan found.
struct RecentNotice: Equatable {

    enum Action: String {
        case privacySettings = "Open Privacy Settings"
        case useHistory = "Use Browser History"
        case addFeed = "Add Feed"
    }

    let symbol: String
    let title: String
    let detail: String
    var action: Action?

    // MARK: - Initialization

    @MainActor
    init(scan: SiteScan, feeds: FeedStore) {
        guard scan.usesHistory else {
            self.init(symbol: "clock", title: "Browser history is off",
                      detail: "Piper does not read your history. With it, this list shows what you read in the last \(HistoryDigest.days) days.",
                      action: .useHistory)
            return
        }
        let browser = scan.browser?.name
        switch scan.state {
        case .scanning:
            self.init(symbol: "clock", title: "Reading \(browser.map { $0 + " history" } ?? "your history")",
                      detail: "Piper looks for the feeds of the sites that you read.")
        case .failed(let reason):
            let title = "Piper cannot read \(browser.map { $0 + " history" } ?? "your history")"
            if let source = scan.source, source.needsAccess {
                self.init(symbol: "lock", title: title,
                          detail: "\(source.name) needs Full Disk Access. The history stays on this Mac.", action: .privacySettings)
            } else if let browser, scan.browser?.isSupported == false {
                self.init(symbol: "clock", title: title,
                          detail: "\(browser) is your default browser. Piper does not support its history.", action: .addFeed)
            } else {
                self.init(symbol: "exclamationmark.triangle", title: title, detail: reason)
            }
        case .idle:
            self.init(checked: feeds.suggestions.filter { $0.visits > 0 && !$0.ignored && $0.checkedAt != nil })
        }
    }

    /// The notice of a scan that found no page.
    private init(checked sites: [Suggestion]) {
        let days = "the last \(HistoryDigest.days) days"
        if sites.isEmpty || sites.contains(where: { $0.feedURL != nil }) {
            self.init(symbol: "clock", title: "Nothing read this week",
                      detail: "Piper found no post of a site with a feed in \(days).", action: .addFeed)
        } else {
            self.init(symbol: "clock", title: "No sites with a feed this week",
                      detail: sites.count == 1
                          ? "Piper checked 1 site from \(days). It offers no feed."
                          : "Piper checked \(sites.count) sites from \(days). None of them offers a feed.",
                      action: .addFeed)
        }
    }

    private init(symbol: String, title: String, detail: String, action: Action? = nil) {
        self.symbol = symbol
        self.title = title
        self.detail = detail
        self.action = action
    }

    // MARK: - Summary

    /// The line under the title of Recently Read, while it lists pages. After a failed scan, it says so.
    @MainActor
    static func summary(scan: SiteScan, feeds: FeedStore) -> String {
        if case .failed = scan.state { return RecentNotice(scan: scan, feeds: feeds).title }
        return ["Last \(HistoryDigest.days) days", scan.browser?.name].compactMap { $0 }.joined(separator: " · ")
    }
}
