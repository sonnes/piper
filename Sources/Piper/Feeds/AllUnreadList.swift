import Captures
import Feeds
import Stream
import SwiftUI

/// Feeds › All Unread: the unread articles of every feed that is not Off,
/// in day groups, with no date limit.
///
/// The keys and the actions are the keys and the actions of the list of one
/// feed. An article that the reader reads stays in the list until the list
/// shows again.
struct AllUnreadList: View {
    @Bindable var model: AppModel
    let selectedID: String?
    let select: (Article?) -> Void
    /// Sets the keys of the list on the feed paper.
    var setKeys: ([PaperKey]) -> Void = { _ in }

    @State private var fetched: [Article] = []
    /// The feeds whose Earlier articles all show, by their IDs.
    @State private var expanded: Set<String> = []
    @State private var scrollTarget: String?

    private var feeds: FeedStore { model.feeds }
    private var actions: ArticleActions { model.articleActions }
    /// The list, built again only after a read of the database or a "more" row.
    @State private var list = UnreadList(articles: [], feeds: [])

    var body: some View {
        VStack(spacing: 0) {
            ArticleListHeader(feeds: feeds, hasUnread: hasUnread) { actions.markAllUnreadRead() }
            if list.groups.isEmpty {
                PaperEmpty(symbol: "checkmark.circle", title: "All Read", detail: "New articles of your feeds show here.")
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                            ForEach(list.groups, id: \.title) { group in
                                Section {
                                    ForEach(group.rows) { row($0) }
                                } header: {
                                    PaperGroupHeader(title: group.title)
                                }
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
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear {
            reload(keeping: false)
            setKeys(keys(list.articles))
        }
        .onChange(of: feeds.revision) { _, _ in reload(keeping: true) }
        .onChange(of: expanded) { _, _ in rebuild() }
        .onChange(of: list) { _, list in setKeys(keys(list.articles)) }
        .onChange(of: selectedID) { _, _ in setKeys(keys(list.articles)) }
    }

    /// True while a feed that is not Off has an unread article, for Mark All as Read.
    private var hasUnread: Bool {
        let shown = Set(feeds.feeds.filter { $0.mode != .off }.map(\.id))
        return fetched.contains { !$0.read && shown.contains($0.feedID) }
    }

    @ViewBuilder private func row(_ row: UnreadList.Row) -> some View {
        switch row {
        case .article(let article):
            FeedArticleRow(article: article, feed: feeds.feed(article.feedID), favicons: model.favicons,
                           selected: article.id == selectedID,
                           toggleRead: { actions.setRead(!article.read, ids: [article.id], undoable: true) }) {
                openPaper(article)
            }
            .id(article.id)
            .contextMenu { ArticleMenu(article: article, actions: actions) }
        case .more(let feedID, let count):
            Button { expanded.insert(feedID) } label: {
                Text("Show \(count) more from \(feeds.feed(feedID)?.title ?? feedID)")
                    .font(PiperTheme.paperUI(.body, weight: .medium))
                    .foregroundStyle(PiperTheme.brand)
                    .padding(Metrics.morePadding)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .id(row.id)
        }
    }

    private func reload(keeping: Bool) {
        fetched = feeds.articles(.allUnread, keeping: keeping ? Set(fetched.map(\.id)) : [])
        if let selectedID, !fetched.contains(where: { $0.id == selectedID }) { select(nil) }
        rebuild()
    }

    private func rebuild() {
        list = UnreadList(articles: fetched, feeds: feeds.feeds, expanded: expanded)
    }

    /// Selects the article and opens it as a reader paper, after a click, Return, or Space.
    private func openPaper(_ article: Article) {
        select(article)
        actions.openAsPaper(article)
    }

    /// The keys of the list: the arrows move the selection, Return opens the
    /// article as a paper, Space opens the next unread article, and K and B
    /// act on the selected article.
    private func keys(_ articles: [Article]) -> [PaperKey] {
        let selected = articles.first { $0.id == selectedID }
        return [
            PaperKey(key: .up, title: "move") { move(-1, in: articles) },
            PaperKey(key: .down, title: "move") { move(1, in: articles) },
            PaperKey(key: .enter, title: "open as a paper", isOn: { selected != nil }) {
                if let selected { openPaper(selected) }
            },
            PaperKey(key: .space, title: "next unread") {
                let start = articles.firstIndex { $0.id == selectedID }.map { $0 + 1 } ?? 0
                guard start <= articles.count, let next = articles[start...].first(where: { !$0.read }) else { return }
                openPaper(next)
                scrollTarget = next.id
            }
        ] + PaperKey.articleKeys(actions: actions) { selected }
    }

    private func move(_ delta: Int, in articles: [Article]) {
        guard let id = articles.map(\.id).step(from: selectedID, by: delta),
              let next = articles.first(where: { $0.id == id }) else { return }
        select(next)
        if !next.read { actions.setRead(true, ids: [next.id], undoable: false) }
        scrollTarget = next.id
    }
}

extension AllUnreadList {
    enum Metrics {
        /// The "Show N more from a feed" row under the first articles of a feed in Earlier.
        static let morePadding = EdgeInsets(top: 10, leading: 44, bottom: 6, trailing: 12)
    }
}
