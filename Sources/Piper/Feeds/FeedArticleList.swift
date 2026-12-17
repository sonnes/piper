import Feeds
import SwiftUI

/// The articles of one feed, in the list of the feed paper.
///
/// Space goes to the next unread article, as in NetNewsWire. K keeps the
/// article, B opens it in the browser, and Shift-Command-K marks every article as read.
struct FeedArticleList: View {
    @Bindable var model: AppModel
    let feedID: String
    let selectedID: String?
    let select: (Article?) -> Void
    /// Sets the keys of the list on the feed paper.
    var setKeys: ([PaperKey]) -> Void = { _ in }

    @State private var articles: [Article] = []
    @State private var scrollTarget: String?
    @Environment(\.paperDesk) private var desk

    private var feeds: FeedStore { model.feeds }
    private var actions: ArticleActions { model.articleActions }
    private var feed: Feed? { feeds.feed(feedID) }

    var body: some View {
        VStack(spacing: 0) {
            if articles.isEmpty {
                PaperEmpty(symbol: "dot.radiowaves.up.forward", title: "No Articles", detail: feed?.error)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            ForEach(articles) { article in
                                FeedArticleRow(article: article, feed: feed, favicons: model.favicons,
                                               selected: article.id == selectedID,
                                               toggleRead: { actions.setRead(!article.read, ids: [article.id], undoable: true) }) {
                                    openPaper(article)
                                }
                                .id(article.id)
                                .contextMenu { ArticleMenu(article: article, actions: actions) }
                            }
                        }
                        .padding(PaperRowMetrics.listPadding)
                    }
                    .onChange(of: scrollTarget) { _, id in
                        guard let id else { return }
                        proxy.scrollTo(id)
                    }
                }
            }
        }
        .onAppear {
            reload(keeping: false)
            setKeys(keys)
        }
        .onChange(of: feedID) { _, _ in reload(keeping: false) }
        .onChange(of: feeds.revision) { _, _ in reload(keeping: true) }
        .onChange(of: articles.map(\.id)) { _, _ in setKeys(keys) }
        .onChange(of: selectedID) { _, _ in setKeys(keys) }
    }

    private func reload(keeping: Bool) {
        articles = ArticleListKeys.reload(.feed(feedID), keeping: keeping ? articles : [], feeds: feeds,
                                          selectedID: selectedID, select: select)
    }

    private var navigation: ArticleListKeys {
        ArticleListKeys(articles: articles, selectedID: selectedID, actions: actions, select: select) { scrollTarget = $0 }
    }

    private func openPaper(_ article: Article) {
        navigation.open(article)
    }

    private var keys: [PaperKey] { navigation.keys }
}

extension FeedArticleList {
    enum Metrics {
        /// The space between the actions of a list of articles on the title row.
        static let actionSpacing: CGFloat = 14
    }
}

/// The keys of a list of articles and the moves that they make, for the
/// list of one feed and for All Unread. The arrows move the selection and
/// mark the article as read, Return opens the article as a paper, Space opens
/// the next unread article, and K and B act on the selected article.
@MainActor
struct ArticleListKeys {
    /// The articles in the order of the list.
    let articles: [Article]
    let selectedID: String?
    let actions: ArticleActions
    let select: (Article?) -> Void
    /// Scrolls the list to the article with the ID.
    let scroll: (String) -> Void

    var keys: [PaperKey] {
        let selected = articles.first { $0.id == selectedID }
        return [
            PaperKey(key: .up, title: "move") { move(-1) },
            PaperKey(key: .down, title: "move") { move(1) },
            PaperKey(key: .enter, title: "open as a paper", isOn: { selected != nil }) {
                if let selected { open(selected) }
            },
            PaperKey(key: .space, title: "next unread") { openNextUnread() }
        ] + PaperKey.articleKeys(actions: actions) { selected }
    }

    /// Selects the article and opens it as a reader paper, after a click, Return, or Space.
    func open(_ article: Article) {
        select(article)
        actions.openAsPaper(article)
    }

    func move(_ delta: Int) {
        guard let id = articles.map(\.id).step(from: selectedID, by: delta),
              let next = articles.first(where: { $0.id == id }) else { return }
        select(next)
        if !next.read { actions.setRead(true, ids: [next.id], undoable: false) }
        scroll(next.id)
    }

    private func openNextUnread() {
        let start = articles.firstIndex { $0.id == selectedID }.map { $0 + 1 } ?? 0
        guard start <= articles.count, let next = articles[start...].first(where: { !$0.read }) else { return }
        open(next)
        scroll(next.id)
    }

    /// Reads the articles of the filter again. The articles in `keeping` stay
    /// after the reader reads them. A selected article that left the list
    /// loses the selection.
    static func reload(_ filter: FeedFilter, keeping: [Article], feeds: FeedStore, selectedID: String?,
                       select: (Article?) -> Void) -> [Article] {
        let articles = feeds.articles(filter, keeping: Set(keeping.map(\.id)))
        if let selectedID, !articles.contains(where: { $0.id == selectedID }) { select(nil) }
        return articles
    }
}

/// The actions of a list of articles, on the title row of the feed paper:
/// an error mark, Refresh All Feeds, and Mark All as Read.
struct ArticleListActions: View {
    let feeds: FeedStore
    var error: String?
    let hasUnread: Bool
    let markAllRead: () -> Void

    var body: some View {
        HStack(spacing: FeedArticleList.Metrics.actionSpacing) {
            if let error {
                Image(systemName: "exclamationmark.triangle").foregroundStyle(PiperTheme.warning)
                    .help(error)
            }
            if feeds.fetching.isEmpty {
                RowAction(symbol: "arrow.clockwise", title: "Refresh All Feeds") { feeds.refreshAll() }
            } else {
                ProgressView().controlSize(.small).frame(width: PaperRowMetrics.rowActionSize)
            }
            RowAction(symbol: "envelope.open", title: Command.markAllAsRead.title + " · " + (Command.markAllAsRead.key?.name ?? ""),
                      tint: hasUnread ? PiperTheme.brand : PiperTheme.paperFaint, action: markAllRead)
                .disabled(!hasUnread)
        }
        .font(PiperTheme.paperUI(.body, weight: .medium))
    }
}

/// The context menu of an article row: read, keep, open in the browser, and copy the link.
struct ArticleMenu: View {
    let article: Article
    let actions: ArticleActions

    var body: some View {
        Button(article.read ? "Mark as Unread" : "Mark as Read") { actions.setRead(!article.read, ids: [article.id], undoable: true) }
        Button(article.isFavorite ? "Remove Favorite" : "Favorite") { actions.toggleFavorite(article) }
        Divider()
        Button("Open in Browser") { actions.openInBrowser(article) }
        Button("Copy Link") { actions.copyLink(article) }
    }
}

/// One article in a list of articles: the icon of the site with the unread dot, the title, and the host.
struct FeedArticleRow: View {
    let article: Article
    let feed: Feed?
    let favicons: FaviconStore
    let selected: Bool
    let toggleRead: () -> Void
    let action: () -> Void

    var body: some View {
        PaperRow(item: .article(article.id), selected: selected, time: RowTime.text(article.date), action: action) {
            ZStack(alignment: .topTrailing) {
                SiteIcon(favicons: favicons, host: feed?.host ?? "", title: feed?.title ?? "")
                if !article.read { UnreadDot().offset(TodayRow.Metrics.unreadDotOffset) }
            }
        } content: {
            VStack(alignment: .leading, spacing: 0) {
                PaperRowTitle(text: Text(article.title), bold: !article.read)
                PaperRowMeta {
                    Text(feed?.host ?? "")
                }
            }
        } actions: {
            RowAction(symbol: article.read ? "circle.fill" : "circle", title: article.read ? "Mark as Unread" : "Mark as Read",
                      action: toggleRead)
        }
    }
}
