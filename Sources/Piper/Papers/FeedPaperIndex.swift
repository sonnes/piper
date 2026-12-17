import AppKit
import Feeds
import Notes
import SwiftUI

/// The index of the active tab, in place of the list of the feed paper.
struct FeedPaperIndex: View {
    @Bindable var paper: FeedPaperModel
    @Bindable var model: AppModel

    @State private var namingSection = false

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: Metrics.rowGap) {
                switch paper.state.tab {
                case .today: todayRows
                case .feeds: feedRows
                case .agents: agentRows
                case .folder: EmptyView()
                }
            }
            .padding(FeedPaperIndex.Metrics.indexPadding)
        }
        .sheet(isPresented: $namingSection) {
            NewSectionSheet(sections: model.notes.folders()) { name in
                namingSection = false
                paper.pick(.today(section: name))
            }
        }
    }

    // MARK: - Today

    @ViewBuilder private var todayRows: some View {
        let counts = paper.today.counts()
        ForEach(TodayLens.allCases, id: \.self) { lens in
            row(.lens(lens), title: lens.title, count: counts.lenses[lens] ?? 0)
        }
        IndexHeader(title: "Folders")
        ForEach(model.notes.folders(), id: \.self) { folder in
            row(.scope(.today(section: folder)), title: folder, count: counts.folders[folder] ?? 0)
        }
        IndexAction(title: "New Folder…") { namingSection = true }
    }

    /// A row that the keyboard can pick. It is current while the list shows its scope.
    private func row(_ entry: IndexEntry, title: String, leading: AnyView? = nil, count: Int) -> IndexRow {
        IndexRow(title: title, leading: leading, count: count, current: paper.currentEntry == entry,
                 cursor: paper.indexCursor == entry) { paper.pick(entry) }
    }

    // MARK: - Feeds

    /// All Unread first, then each feed with its unread count, then Sources, where the reader adds a feed.
    @ViewBuilder private var feedRows: some View {
        let feeds = model.feeds
        let unread = feeds.unreadCounts()
        row(.scope(.allUnread), title: PaperScope.allUnreadTitle, leading: AnyView(Image(systemName: "tray.full")
            .foregroundStyle(PiperTheme.paperFaint).accessibilityHidden(true)), count: paper.allUnreadCount)
            .help("The unread articles of every feed")
        if !feeds.feeds.isEmpty {
            IndexHeader(title: "Feeds")
            ForEach(feeds.feeds) { feed in
                row(.scope(.feed(feed.id)), title: feed.title,
                    leading: AnyView(SiteIcon(favicons: model.favicons, host: feed.host, title: feed.title)),
                    count: unread[feed.id] ?? 0)
                    .help(feed.id)
            }
        }
        row(.scope(.sources), title: "Sources", leading: AnyView(Image(systemName: "plus.circle")
            .foregroundStyle(PiperTheme.paperFaint).accessibilityHidden(true)), count: 0)
            .help("Add a feed and manage feeds")
    }

    // MARK: - Agents

    @ViewBuilder private var agentRows: some View {
        ForEach(model.agents.runner.folders(), id: \.self) { folder in
            row(.scope(.sessions(folder)), title: URL(fileURLWithPath: folder).lastPathComponent,
                leading: AnyView(FolderMark()), count: paper.waitingSessions(in: folder))
                .help(folder)
        }
    }
}

// MARK: - Rows

struct IndexHeader: View {
    let title: String

    var body: some View {
        Text(title)
            .font(PiperTheme.paperUI(.body, weight: .semibold))
            .foregroundStyle(PiperTheme.paperMuted)
            .padding(FeedPaperIndex.Metrics.indexHeaderPadding)
            .accessibilityAddTraits(.isHeader)
    }
}

/// An action at the end of an index, such as New Section.
struct IndexAction: View {
    let title: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title).font(PiperTheme.paperUI(.body, weight: .medium)).foregroundStyle(PiperTheme.brand)
                .padding(.horizontal, PaperRowMetrics.rowPadding).padding(.vertical, FeedPaperIndex.Metrics.actionVerticalPadding)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.top, FeedPaperIndex.Metrics.actionTopMargin)
    }
}

/// One row of an index: a leading mark, a title, and a count.
struct IndexRow: View {
    let title: String
    var leading: AnyView?
    let count: Int
    let current: Bool
    /// True for the row that Return picks.
    var cursor = false
    let action: () -> Void

    @Environment(DeskMarks.self) private var marks: DeskMarks?
    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private typealias Metrics = FeedPaperIndex.Metrics

    var body: some View {
        HStack(spacing: PaperRowMetrics.rowSpacing) {
            if let leading { leading }
            Text(title).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: PaperRowMetrics.trailingGap)
            if count > 0 {
                Text("\(count)").monospacedDigit().fontWeight(.regular)
                    .foregroundStyle(PiperTheme.paperMuted)
            }
        }
        .font(PiperTheme.paperUI(.row, weight: .medium))
        .foregroundStyle(PiperTheme.paperInk)
        .padding(.horizontal, PaperRowMetrics.rowPadding)
        .frame(minHeight: Metrics.rowHeight)
        .background(background, in: RoundedRectangle(cornerRadius: PaperRowMetrics.rowRadius, style: .continuous))
        .overlay {
            // The keyboard cursor is a focus ring, as in the Apple apps.
            if keyed {
                RoundedRectangle(cornerRadius: PaperRowMetrics.rowRadius, style: .continuous)
                    .strokeBorder(PiperTheme.brand, lineWidth: Metrics.cursorRing)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: PaperRowMetrics.rowRadius, style: .continuous))
        .animation(reduceMotion ? nil : .easeOut(duration: PaperRowMetrics.hoverFade), value: hovered)
        .contentShape(Rectangle())
        .onTapGesture(perform: action)
        .onHover { hovered = $0 }
        // The row is one element. A press picks the row.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(count > 0 ? "\(title), \(count)" : title)
        .accessibilityAddTraits(current ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction(.default, action)
    }
}

extension IndexRow {
    /// True when the row shows the keyboard cursor: the cursor is on the row and the feed paper has the focus.
    fileprivate var keyed: Bool { cursor && marks?.feedFocused == true }

    fileprivate var background: Color {
        if current { return PiperTheme.rowSelection }
        return hovered ? PiperTheme.rowHover : .clear
    }
}

/// The folder of a row: a folder outline in the color of the faint text.
struct FolderMark: View {
    var color = PiperTheme.paperFaint

    var body: some View {
        let metrics = FeedPaperIndex.Metrics.self
        RoundedRectangle(cornerRadius: metrics.folderMarkRadius)
            .strokeBorder(color, lineWidth: PaperRowMetrics.markLine)
            .frame(width: metrics.folderMark.width, height: metrics.folderMark.height)
            .overlay(alignment: .topLeading) {
                UnevenRoundedRectangle(topLeadingRadius: metrics.folderMarkRadius, topTrailingRadius: metrics.folderMarkRadius)
                    .stroke(color, lineWidth: PaperRowMetrics.markLine)
                    .frame(width: metrics.folderMarkTab.width, height: metrics.folderMarkTab.height)
                    .offset(x: 0, y: -metrics.folderMarkTab.height)
            }
            .padding(.top, metrics.folderMarkTab.height)
            .accessibilityHidden(true)
    }
}

// MARK: - Metrics

extension FeedPaperIndex {
    enum Metrics {
        static let indexPadding = EdgeInsets(top: 16, leading: 20, bottom: 20, trailing: 20)
        /// A group header of an index, such as Sections.
        static let indexHeaderPadding = EdgeInsets(top: 12, leading: 12, bottom: 4, trailing: 12)
        /// The folder outline of a row of an index and of the folder tree.
        static let folderMark = CGSize(width: 16, height: 12)
        static let folderMarkRadius: CGFloat = 2
        /// The tab on top of the folder outline. The mark keeps room for it above the outline.
        static let folderMarkTab = CGSize(width: 7, height: 3)
        /// The space between two rows of an index.
        static let rowGap: CGFloat = 2
        /// An action at the end of an index, such as New Section.
        static let actionVerticalPadding: CGFloat = 10
        static let actionTopMargin: CGFloat = 8
        static let rowHeight: CGFloat = 48
        /// The ring of the keyboard cursor on a row of an index.
        static let cursorRing: CGFloat = 2
    }
}
