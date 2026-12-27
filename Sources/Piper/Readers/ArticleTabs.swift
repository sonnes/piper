import Foundation
import Observation
import PiperCore

/// The tab (Reader or Web) that each article shows, and the default tab per site.
@MainActor @Observable
final class ArticleTabs {

    @ObservationIgnored var changed: (() -> Void)?
    private var tabs: [String: ArticleTab] = [:]
    private var siteTabs: [String: ArticleTab]
    @ObservationIgnored private let preferences: UserDefaults

    init(preferences: UserDefaults) {
        self.preferences = preferences
        siteTabs = (preferences.dictionary(forKey: AppDefaults.Key.siteTabs) as? [String: Int] ?? [:])
            .compactMapValues { ArticleTab(rawValue: $0) }
    }

    func openingTab(for url: URL) -> ArticleTab {
        Site(url).flatMap { siteTabs[$0.key] } ?? .reader
    }

    func tab(for articleID: String, url: URL) -> ArticleTab {
        tabs[articleID] ?? openingTab(for: url)
    }

    func keep(for articleID: String, url: URL) {
        tabs[articleID] = tab(for: articleID, url: url)
    }

    /// Restores the saved tab of an open article without changing the default tab of its site.
    func restore(_ tab: ArticleTab, for articleID: String) {
        tabs[articleID] = tab
    }

    /// Drops the tab of an article whose paper closed. The next paper opens on the tab of its site.
    func forget(_ articleID: String) {
        tabs[articleID] = nil
    }

    func choose(_ tab: ArticleTab, for articleID: String, url: URL) {
        let tabChanged = tabs[articleID] != tab
        tabs[articleID] = tab
        if let site = Site(url)?.key, siteTabs[site] != tab {
            siteTabs[site] = tab
            preferences.set(siteTabs.mapValues(\.rawValue), forKey: AppDefaults.Key.siteTabs)
        }
        if tabChanged { changed?() }
    }
}

/// The tabs of an article in its reader paper.
enum ArticleTab: Int {
    case reader
    case web
}
