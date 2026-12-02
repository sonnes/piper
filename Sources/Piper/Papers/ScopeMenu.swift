import AppKit
import Stream
import SwiftUI

/// One entry of the scope menu: a row of the index of the tab, with its group, title, and count.
struct ScopeMenuItem: Equatable {
    let entry: IndexEntry
    /// The header of the group of the entry, or nil for a group with no header.
    let group: String?
    let title: String
    let count: Int
}

/// The title of the list on Today and Feeds. A click opens a menu with the
/// rows of the index of the tab. A pick shows the list of that row.
struct ScopeMenu: View {
    @Bindable var paper: FeedPaperModel
    /// Opens the sheet that names a new section. Only Today has the action.
    let newSection: () -> Void

    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let title = paper.state.title { paper.model.feeds.feed($0)?.title }
        Menu {
            ForEach(Self.groups(of: paper.menuItems), id: \.first?.entry.id) { items in
                if let header = items.first?.group {
                    Section(header) { entries(items) }
                } else {
                    Section { entries(items) }
                }
            }
            if paper.state.tab == .today {
                Section { Button("New Section…", action: newSection) }
            }
        } label: {
            label(title)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize(horizontal: false, vertical: true)
        .onHover { hovered = $0 }
        .help(paper.state.tab == .feeds ? "Show All Unread, a feed, or Sources" : "Show a view, a section, or Done")
        .accessibilityLabel(title.text)
    }

    private func label(_ title: ScopeTitle) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Metrics.spacing) {
            Text(title.tab)
                .font(PiperTheme.paperTitle(.title))
                .foregroundStyle(PiperTheme.paperInk)
                .layoutPriority(1)
            if let scope = title.scope {
                Text("· " + scope)
                    .font(PiperTheme.paperUI(.heading, weight: .semibold))
                    .foregroundStyle(PiperTheme.brand)
            }
            Image(systemName: "chevron.down")
                .font(PiperTheme.paperUI(.body, weight: .semibold))
                .foregroundStyle(PiperTheme.paperFaint)
                .accessibilityHidden(true)
        }
        .lineLimit(1).minimumScaleFactor(FeedPaperView.Metrics.titleMinimumScale).truncationMode(.tail)
        .padding(Metrics.padding)
        .background(hovered ? PiperTheme.rowHover : .clear,
                    in: RoundedRectangle(cornerRadius: PaperRowMetrics.rowRadius, style: .continuous))
        .padding(.leading, -Metrics.padding.leading)
        .contentShape(Rectangle())
        .animation(reduceMotion ? nil : .easeOut(duration: PaperRowMetrics.hoverFade), value: hovered)
    }

    /// The entries of one group. The current entry has a check mark, and each count shows as a badge.
    private func entries(_ items: [ScopeMenuItem]) -> some View {
        ForEach(items, id: \.entry.id) { item in
            Toggle(isOn: Binding(get: { paper.currentEntry == item.entry }, set: { _ in paper.pick(item.entry) })) {
                Text(item.title)
            }
            .badge(item.count)
        }
    }

    /// The items in runs of the same group, in the order of the index.
    static func groups(of items: [ScopeMenuItem]) -> [[ScopeMenuItem]] {
        var groups: [[ScopeMenuItem]] = []
        for item in items {
            if let last = groups.last?.last, last.group == item.group {
                groups[groups.count - 1].append(item)
            } else {
                groups.append([item])
            }
        }
        return groups
    }
}

extension ScopeMenu {
    enum Metrics {
        /// The space between the tab, the scope, and the chevron of the title.
        static let spacing: CGFloat = 8
        /// The padding of the hover fill of the title. The title keeps its place on the paper.
        static let padding = EdgeInsets(top: 2, leading: 8, bottom: 2, trailing: 8)
    }
}

// MARK: - Items

extension IndexEntry {
    /// A stable identity of the entry, for the lists of the menu.
    var id: String {
        switch self {
        case .lens(let lens): return "lens:" + lens.rawValue
        case .scope(let scope): return "scope:" + String(describing: scope)
        }
    }
}

@MainActor
extension FeedPaperModel {
    /// The entries of the scope menu: the rows of the index of the active
    /// tab, with the counts of the index.
    var menuItems: [ScopeMenuItem] {
        let counts = state.tab == .today ? today.counts() : nil
        let unread = state.tab == .feeds ? model.feeds.unreadCounts() : [:]
        return indexEntries.map { entry in
            switch entry {
            case .lens(let lens):
                return ScopeMenuItem(entry: entry, group: "Views", title: lens.title, count: counts?.lenses[lens] ?? 0)
            case .scope(.today(let section?)):
                return ScopeMenuItem(entry: entry, group: "Sections", title: section, count: counts?.sections[section] ?? 0)
            case .scope(.done):
                return ScopeMenuItem(entry: entry, group: "Finished", title: "Done", count: counts?.done ?? 0)
            case .scope(.allUnread):
                return ScopeMenuItem(entry: entry, group: nil, title: PaperScope.allUnreadTitle, count: allUnreadCount)
            case .scope(.feed(let id)):
                return ScopeMenuItem(entry: entry, group: "Feeds", title: model.feeds.feed(id)?.title ?? id, count: unread[id] ?? 0)
            case .scope(let scope):
                return ScopeMenuItem(entry: entry, group: nil,
                                     title: PaperDeskState(tab: state.tab, scope: scope).title { _ in nil }.scope ?? "", count: 0)
            }
        }
    }
}
