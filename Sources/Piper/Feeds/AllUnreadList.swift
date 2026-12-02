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
    /// Shows Sources, from the empty list when no feed exists.
    var showSources: () -> Void = {}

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
            if list.groups.isEmpty {
                empty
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

    /// No feeds, every feed Off, or every article read.
    @ViewBuilder private var empty: some View {
        if feeds.feeds.isEmpty {
            VStack(spacing: Metrics.emptySpacing) {
                PaperEmpty(symbol: "dot.radiowaves.up.forward", title: "No Feeds", detail: "Add a feed on Sources.")
                    .fixedSize(horizontal: false, vertical: true)
                Button("Open Sources", action: showSources)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if feeds.feeds.allSatisfy({ $0.mode == .off }) {
            PaperEmpty(symbol: "eye.slash", title: "All Feeds Are Off", detail: "Turn a feed on in Sources to show its articles here.")
        } else {
            PaperEmpty(symbol: "checkmark.circle", title: "All Read", detail: "New articles of your feeds show here.")
        }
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
        fetched = ArticleListKeys.reload(.allUnread, keeping: keeping ? fetched : [], feeds: feeds,
                                         selectedID: selectedID, select: select)
        rebuild()
    }

    private func rebuild() {
        list = UnreadList(articles: fetched, feeds: feeds.feeds, expanded: expanded)
    }

    /// The keys and the moves of the list, in the order of the rows that show.
    private func navigation(_ articles: [Article]) -> ArticleListKeys {
        ArticleListKeys(articles: articles, selectedID: selectedID, actions: actions, select: select) { scrollTarget = $0 }
    }

    private func openPaper(_ article: Article) {
        navigation(list.articles).open(article)
    }

    private func keys(_ articles: [Article]) -> [PaperKey] { navigation(articles).keys }
}

extension AllUnreadList {
    enum Metrics {
        /// The "Show N more from a feed" row under the first articles of a feed in Earlier.
        static let morePadding = EdgeInsets(top: 10, leading: 44, bottom: 6, trailing: 12)
        /// The space between the empty state with no feeds and its button.
        static let emptySpacing: CGFloat = 12
    }
}
