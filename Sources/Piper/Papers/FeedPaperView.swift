import AppKit
import Captures
import Feeds
import SwiftUI

/// The feed paper: the column of tabs on its left edge, and the sheet with
/// the scoped list or the index of the active tab.
struct FeedPaperView: View {
    @Bindable var paper: FeedPaperModel
    @Bindable var model: AppModel
    /// The window of the paper, for the keyboard focus of the list.
    let window: () -> NSWindow?

    @State private var namingSection = false
    @Environment(\.paperDesk) private var desk
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        // The active tab lies over the paper. The other tabs lie under it.
        ZStack(alignment: .topLeading) {
            tabs(.under)
            sheet
                .padding(.leading, PaperTabs.Metrics.tabVisible)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { paper.paperHeight = $0 }
            tabs(.over)
        }
        .padding(PaperWindow.Metrics.shadowInsets)
        // The title bar is hidden, so the paper starts at the top margin of the window.
        .ignoresSafeArea(.container, edges: .top)
        .environment(paper.marks)
        .sheet(isPresented: $namingSection) {
            NewSectionSheet(sections: model.store.sections) { name in
                do { try model.store.chooseSection(name) } catch { return model.messages.report(error) }
                namingSection = false
                paper.pick(.today(section: model.store.activeSection))
            }
        }
        .onChange(of: model.library.wikiPaths) { paper.assignColors() }
        .onChange(of: model.library.loading) { paper.recordFileCount() }
        .onChange(of: model.library.files.count) { paper.recordFileCount() }
        .onChange(of: model.store.sections) { _, sections in
            if case .today(let section?) = paper.state.scope, !sections.contains(section) { paper.pick(.today(section: nil)) }
        }
    }

    // MARK: - Parts

    private func tabs(_ layer: PaperTabs.Layer) -> some View {
        let tabs = paper.tabs
        let lengths = tabs.map { TabColumn.labelLength(title: $0.title, count: paper.count(of: $0)) }
        let addLength = TabColumn.labelLength(title: TabColumn.addLabel, count: 0)
        let removeFolder: ((String) -> Void)? = model.library.canRemoveFolder ? { model.library.removeWikiFolder($0) } : nil
        return PaperTabs(layer: layer, tabs: tabs, active: paper.state.tab, color: paper.color(of:), count: paper.count(of:),
                         stubs: TabColumn.usesStubs(lengths: lengths, addLength: addLength, paperHeight: paper.paperHeight),
                         choose: paper.choose, addFolder: paper.addFolder,
                         removeFolder: removeFolder)
            .padding(.top, PaperTabs.Metrics.tabsTop)
    }

    private var sheet: some View {
        VStack(spacing: 0) {
            header
            ZStack {
                if paper.showsIndex {
                    FeedPaperIndex(paper: paper, model: model).transition(.opacity)
                } else {
                    list.transition(.opacity)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .animation(reduceMotion ? nil : .easeInOut(duration: PaperWindow.Metrics.fade), value: paper.showsIndex)
        }
        .background(PiperTheme.paper)
        .clipShape(RoundedRectangle(cornerRadius: PaperWindow.Metrics.cornerRadius, style: .continuous))
        .paperShadow(focused: paper.marks.feedFocused)
        .foregroundStyle(PiperTheme.paperInk)
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: Metrics.headerSpacing) {
            // The title takes the room first. It shrinks before it truncates.
            if showsScopeMenu {
                ScopeMenu(paper: paper) { namingSection = true }
                    .layoutPriority(1)
            } else {
                Text(paper.showsIndex ? paper.state.tab.title : title)
                    .font(PiperTheme.paperTitle(.title))
                    .lineLimit(1).minimumScaleFactor(Metrics.titleMinimumScale).truncationMode(.tail)
                    .layoutPriority(1)
                    .accessibilityAddTraits(.isHeader)
            }
            Spacer(minLength: Metrics.headerGap)
            if !paper.showsIndex { listActions }
            if paper.showsIndex {
                Button(action: paper.showList) {
                    HStack(spacing: Metrics.backSpacing) {
                        KeyCap(text: "esc")
                        Text("Back to the list")
                    }
                    .font(PiperTheme.paperUI(.body, weight: .medium))
                    .foregroundStyle(PiperTheme.paperMuted)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Show the list · Escape")
            } else if !paper.state.isAtBase {
                Button(action: paper.showBase) {
                    HStack(spacing: Metrics.backSpacing) {
                        KeyCap(text: "esc")
                        Text("Back to " + paper.baseTitle)
                    }
                    .font(PiperTheme.paperUI(.body, weight: .medium))
                    .foregroundStyle(PiperTheme.paperMuted)
                    .fixedSize()
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Show \(paper.baseTitle) · Escape")
                moreMenu
            } else {
                // The date, or the unread count on All Unread, leaves the header when the title needs its room.
                ViewThatFits {
                    Text(paper.state.scope == .allUnread ? "\(paper.allUnreadCount) unread"
                         : Date().formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)))
                        .font(PiperTheme.paperUI(.body)).foregroundStyle(PiperTheme.paperFaint)
                        .monospacedDigit()
                        .fixedSize()
                    Color.clear.frame(width: 0, height: 0)
                }
                moreMenu
            }
        }
        .padding(Metrics.headerPadding)
        .background(WindowDragArea())
    }

    /// Refresh and Mark All as Read, on the title row of All Unread and of the list of one feed.
    @ViewBuilder private var listActions: some View {
        switch paper.state.scope {
        case .allUnread, .feed:
            ArticleListActions(feeds: model.feeds, error: feedError, hasUnread: paper.listHasUnread, markAllRead: paper.markAllRead)
        default:
            EmptyView()
        }
    }

    /// The last error of the feed that the list shows.
    private var feedError: String? {
        guard case .feed(let id) = paper.state.scope else { return nil }
        return model.feeds.feed(id)?.error
    }

    private var moreMenu: some View {
        Menu {
            item(.newCapture)
            Button("New Section…") { namingSection = true }
            Button("Add Folder…") { paper.addFolder() }
            item(.addFeed)
            Divider()
            Button("Show in Finder") { NSWorkspace.shared.open(model.library.vault.root) }
            if case .folder(let path) = paper.state.tab, model.library.canRemoveFolder {
                Button("Remove Folder") { model.library.removeWikiFolder(path) }
            }
            item(.refresh)
            item(.settings)
        } label: {
            Image(systemName: "ellipsis.circle").font(.system(size: Metrics.moreGlyph)).foregroundStyle(PiperTheme.paperMuted)
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        .help("More").accessibilityLabel("More")
    }

    /// A menu item that runs a command of the `Command` table, as the menu bar does.
    private func item(_ command: Command) -> some View {
        Button(command.title) { desk?.commands?.perform(command) }
    }

    @ViewBuilder private var list: some View {
        switch paper.state.scope {
        case .today, .done:
            TodayView(today: paper.today, paper: paper, model: model, window: window)
        case .allUnread:
            AllUnreadList(model: model, selectedID: paper.selectedArticle,
                          select: { paper.selectedArticle = $0?.id },
                          setKeys: { paper.listKeys = $0 },
                          showSources: { paper.showSources() })
        case .feed(let feed):
            FeedArticleList(model: model, feedID: feed, selectedID: paper.selectedArticle,
                            select: { paper.selectedArticle = $0?.id },
                            setKeys: { paper.listKeys = $0 })
        case .sources:
            SourcesView(paper: paper, model: model)
        case .folder:
            FolderTreeView(paper: paper, library: model.library)
        case .sessions(let folder):
            SessionList(model: model, folder: folder, setKeys: { paper.listKeys = $0 })
        case .hackerNews:
            HackerNewsList(hackerNews: paper.hackerNews, model: model, setKeys: { paper.listKeys = $0 })
        }
    }

    // MARK: - Text

    /// True while the title of the list is the scope menu: on the list of Today and of Feeds.
    private var showsScopeMenu: Bool {
        !paper.showsIndex && paper.state.tab.hasScopeMenu
    }

    /// The tab and the scope, for example "Agents · Talks".
    private var title: String {
        paper.state.title { model.feeds.feed($0)?.title }.text
    }
}

extension FeedPaperView {
    enum Metrics {
        /// The smallest scale of the title of the feed paper before it truncates.
        static let titleMinimumScale: CGFloat = 0.7
        static let headerPadding = EdgeInsets(top: 28, leading: 32, bottom: 0, trailing: 24)
        static let headerSpacing: CGFloat = 12
        /// The least space between the title and the items at the end of the header.
        static let headerGap: CGFloat = 8
        /// The space between Back to the List and its key.
        static let backSpacing: CGFloat = 8
        static let moreGlyph: CGFloat = 16
    }
}

/// A key on the keyboard, such as esc.
struct KeyCap: View {
    let text: String

    var body: some View {
        Text(text)
            .font(PiperTheme.paperUI(.body, weight: .medium))
            .foregroundStyle(PiperTheme.paperMuted)
            .padding(Metrics.padding)
            .background(PiperTheme.paper, in: RoundedRectangle(cornerRadius: Metrics.radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Metrics.radius, style: .continuous).strokeBorder(PiperTheme.paperRule, lineWidth: Metrics.border))
    }
}

extension KeyCap {
    enum Metrics {
        static let padding = EdgeInsets(top: 2, leading: 7, bottom: 2, trailing: 7)
        static let radius: CGFloat = 7
        static let border: CGFloat = 1
    }
}
