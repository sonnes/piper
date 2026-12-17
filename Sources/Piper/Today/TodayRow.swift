import AppKit
import Feeds
import Notes
import PiperCore
import SwiftUI

/// The verbs of `TodayVerb` for one row or for the selection bar.
@MainActor
struct RowVerbs {
    let context: TodayVerb.Context
    let run: (TodayVerb) -> Void
    let send: (SkillFolders.Action?) -> Void
    let ask: () -> Void
    var open: () -> Void = {}
    var openFeed: (() -> Void)?
    var hideFeed: (title: String, run: () -> Void)?

    func isAvailable(_ verb: TodayVerb) -> Bool {
        verb.isAvailable(context)
    }
}

/// One row of Today: a note or an article.
struct TodayRow: View {
    let item: TodayItem
    let selected: Bool
    let model: AppModel
    let verbs: RowVerbs
    /// The folder of a note when showing all folders.
    var folder: String?
    let click: () -> Void

    var body: some View {
        PaperRow(item: paperItem, selected: selected, actionsOnSelection: true,
                 time: RowTime.text(item.date), action: click) {
            mark
        } content: {
            VStack(alignment: .leading, spacing: 0) {
                title
                meta
            }
        } actions: {
            VerbButtons(item: item, model: model, verbs: verbs)
        }
        .accessibilityHint(TodayVerb.rowHint)
        .contextMenu { TodayMenu(item: item, model: model, verbs: verbs) }
    }

    private var paperItem: PaperItem {
        switch item.id {
        case .note(let id): return .note(id)
        case .article(let id): return .article(id)
        }
    }

    @ViewBuilder private var mark: some View {
        switch item.kind {
        case .note:
            Image(systemName: "note.text")
                .font(.system(size: Metrics.noteGlyph))
                .foregroundStyle(PiperTheme.paperFaint)
                .accessibilityHidden(true)
        case .article:
            ZStack(alignment: .topTrailing) {
                SiteIcon(favicons: model.favicons, host: host, title: item.source ?? host)
                if item.isUnread {
                    UnreadDot().offset(Metrics.unreadDotOffset)
                }
            }
        }
    }

    private var host: String {
        item.url.flatMap(Site.init)?.key ?? item.source ?? ""
    }

    @ViewBuilder private var title: some View {
        switch item.kind {
        case .note where CaptureText.looksLikeCode(item.note?.body ?? item.title):
            Text(CaptureText.firstLine(item.title))
                .font(Font(PiperTheme.manuscript(size: Metrics.codeFontSize)))
                .foregroundStyle(PiperTheme.paperInk)
                .lineLimit(1)
                .frame(minHeight: PaperRowMetrics.rowLineHeight, alignment: .leading)
        case .note:
            PaperRowTitle(text: Text((try? AttributedString(markdown: item.title, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
                                     ?? AttributedString(item.title)))
        case .article:
            PaperRowTitle(text: Text(CaptureText.firstLine(item.title)), bold: item.isUnread)
        }
    }

    @ViewBuilder private var meta: some View {
        let parts = metaParts
        if !parts.isEmpty || item.isFavorite {
            PaperRowMeta {
                if item.isFavorite {
                    Image(systemName: "star.fill").foregroundStyle(PiperTheme.brand).accessibilityLabel("Favorite")
                }
                Text(parts.joined(separator: " · ")).monospacedDigit()
            }
        }
    }

    private var metaParts: [String] {
        switch item.kind {
        case .note:
            return ["Note", folder].compactMap { $0 }
        case .article:
            var parts = [item.source ?? host]
            if item.article?.isSaved == true { parts.append("Saved") }
            return parts.filter { !$0.isEmpty }
        }
    }
}

extension TodayRow {
    enum Metrics {
        static let verbButton: CGFloat = 30
        static let verbGlyph: CGFloat = 14
        static let verbSpacing: CGFloat = 2
        static let codeFontSize: CGFloat = 14
        static let noteGlyph: CGFloat = 14
        static let unreadDotOffset = CGSize(width: 3, height: -3)
    }
}

/// The round buttons of the verbs of a row, then the More menu.
struct VerbButtons: View {
    let item: TodayItem
    let model: AppModel
    let verbs: RowVerbs

    var body: some View {
        let mark = TodayVerb.Mark(item)
        HStack(spacing: TodayRow.Metrics.verbSpacing) {
            ForEach(TodayVerb.row.filter(verbs.isAvailable)) { verb in
                let tint = verb.highlights(mark) ? PiperTheme.brand : PiperTheme.paperMuted
                if verb.listsSkills {
                    Menu {
                        SendItems(model: model, verbs: verbs)
                    } label: {
                        VerbGlyph(symbol: verb.symbol(mark), tint: tint)
                    }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    .help(verb.help(mark)).accessibilityLabel(verb.name)
                } else {
                    VerbButton(symbol: verb.symbol(mark), title: verb.help(mark), tint: tint) { verbs.run(verb) }
                }
            }
            Menu {
                TodayMenu(item: item, model: model, verbs: verbs)
            } label: {
                VerbGlyph(symbol: "ellipsis", tint: PiperTheme.paperMuted)
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .help("More").accessibilityLabel("More")
        }
    }
}

struct VerbButton: View {
    let symbol: String
    let title: String
    var tint: Color = PiperTheme.paperMuted
    let action: () -> Void

    var body: some View {
        Button(action: action) { VerbGlyph(symbol: symbol, tint: tint) }
            .buttonStyle(.plain)
            .help(title)
            .accessibilityLabel(title)
    }
}

struct VerbGlyph: View {
    let symbol: String
    let tint: Color

    @State private var hovered = false

    var body: some View {
        let metrics = TodayRow.Metrics.self
        Image(systemName: symbol)
            .font(.system(size: metrics.verbGlyph, weight: .medium))
            .foregroundStyle(tint)
            .frame(width: metrics.verbButton, height: metrics.verbButton)
            .background(hovered ? PiperTheme.rowHover : .clear, in: Circle())
            .contentShape(Circle())
            .onHover { hovered = $0 }
    }
}

struct SendItems: View {
    let model: AppModel
    let verbs: RowVerbs

    var body: some View {
        if !model.skills.folders.isEmpty {
            Button("Send with the Default Skill") { verbs.send(nil) }.keyboardShortcut(TodayVerb.send.keys[0].keyboardShortcut)
            Divider()
            SendMenuItems(skills: model.skills) { verbs.send($0) }
            Divider()
        }
        Button("Ask…", action: verbs.ask)
    }
}

struct TodayMenu: View {
    let item: TodayItem
    let model: AppModel
    let verbs: RowVerbs

    var body: some View {
        let mark = TodayVerb.Mark(item)
        let groups = TodayVerb.menu
        ForEach(groups.indices, id: \.self) { index in
            let shown = groups[index].filter(verbs.isAvailable)
            if index == groups.count - 1 { rowItems }
            if index > 0, !shown.isEmpty { Divider() }
            ForEach(shown) { verb in
                if verb.listsSkills {
                    Menu(verb.title(mark)) { SendItems(model: model, verbs: verbs) }
                } else {
                    Button(verb.title(mark), role: verb.isDestructive ? .destructive : nil) { verbs.run(verb) }
                }
            }
        }
    }

    @ViewBuilder private var rowItems: some View {
        if let article = item.article {
            Button("Copy Link") { model.articleActions.copyLink(article) }
            Button("Open in Browser") { model.articleActions.openInBrowser(article) }
        }
        if let openFeed = verbs.openFeed {
            Divider()
            Button("Show the Feed", action: openFeed)
            if let hide = verbs.hideFeed { Button("Hide \(hide.title) in Today", action: hide.run) }
        }
    }
}
