import Agents
import AppKit
import Feeds
import Notes
import PiperCore
import SwiftUI
import Vault

/// The content of a reader paper: a header with the actions of the item,
/// and the item under it.
struct ReaderPaper: View {
    @Bindable var model: AppModel
    let item: PaperItem
    /// Called with the session that the first message of a new session started.
    let started: (AgentSession) -> Void
    let close: () -> Void

    @Environment(PaperLayout.self) private var layout
    @Environment(\.paperDesk) private var desk

    var body: some View {
        VStack(spacing: 0) {
            header
                .padding(headerPadding)
                .frame(minHeight: Metrics.readerHeaderHeight)
                .background(WindowDragArea())
            if showsBrowserBar { Rule() }
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .opacity(layout.focused ? 1 : Metrics.restOpacity)
            if shortNote != nil { noteFoot }
            subscribeBar
        }
        .background(PiperTheme.paper)
        // The title bar is hidden, so the header starts at the top edge.
        .ignoresSafeArea(.container, edges: .top)
    }

    private var showsBrowserBar: Bool {
        switch item {
        case .browser:
            return true
        case .article(let id):
            guard let article = model.feeds.article(id), let url = URL(string: article.url) else { return false }
            return model.articleTabs.tab(for: id, url: url) == .web
        case .note(let id):
            guard let note = model.notes.note(id: id), note.isLink,
                  let registry = desk?.viewers else { return false }
            return activeViewer(for: .note(id: id, hasURL: true), registry: registry) == .web
        default:
            return false
        }
    }

    /// The header starts at the left margin of the content under it.
    private var headerPadding: EdgeInsets {
        if showsBrowserBar { return Metrics.browserHeaderPadding }
        switch item {
        case .session, .newSession:
            return Metrics.sessionHeaderPadding
        case .note(let id):
            guard let note = model.notes.note(id: id), note.isLink, let registry = desk?.viewers else {
                return Metrics.noteHeaderPadding
            }
            return activeViewer(for: .note(id: id, hasURL: true), registry: registry) == .editor
                ? Metrics.noteHeaderPadding : Metrics.readerHeaderPadding
        default:
            return Metrics.readerHeaderPadding
        }
    }

    private var shortNote: Note? {
        guard case .note = item, let note = item.note(in: model), !note.isLink else { return nil }
        return note
    }

    private var noteFoot: some View {
        HStack(spacing: Metrics.footSpacing) {
            Label("Saved as you type", systemImage: "checkmark.icloud")
                .labelStyle(.titleAndIcon)
                .foregroundStyle(PiperTheme.paperFaint)
            Spacer(minLength: Metrics.footSpacing)
        }
        .font(PiperTheme.paperUI(.body))
        .padding(Metrics.noteFootPadding)
        .background(WindowDragArea())
        .overlay(alignment: .top) {
            PiperTheme.paperRule.frame(height: PaperRowMetrics.separatorHeight)
                .padding(.horizontal, Metrics.noteFootPadding.leading)
        }
    }

    /// Offers the feed of an open article of a site that Piper suggests.
    @ViewBuilder private var subscribeBar: some View {
        if case .article(let id) = item, let feedID = model.feeds.article(id)?.feedID,
           model.feeds.activeSuggestions[feedID] != nil, let feed = model.feeds.feed(feedID) {
            HStack(spacing: Metrics.subscribeSpacing) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(Self.readLine(count: model.feeds.readPages().count { $0.feedID == feedID }, title: feed.title))
                        .font(PiperTheme.paperUI(.body, weight: .semibold))
                        .foregroundStyle(PiperTheme.paperInk)
                    Text(FeedStats.rate(FeedStats.compute(feeds: [feed], counts: model.feeds.articleCounts(days: FeedStats.days))[feedID]))
                        .font(PiperTheme.paperUI(.body))
                        .foregroundStyle(PiperTheme.paperMuted)
                }
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
                PillButton(title: "Subscribe") { desk?.paper.subscribe(toSuggested: feedID) }
            }
            .padding(Metrics.subscribePadding)
            .background(PiperTheme.paperTint, in: RoundedRectangle(cornerRadius: PaperRowMetrics.rowRadius, style: .continuous))
            .padding(Metrics.subscribeMargin)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { layout.footHeight = $0 }
            .onDisappear { layout.footHeight = 0 }
        }
    }

    /// The first line of the Subscribe bar. A site can have visits and no page with a path.
    static func readLine(count: Int, title: String) -> String {
        count == 0 ? "You visited \(title) this week" : "You read \(count) from \(title) this week"
    }

    // MARK: - Header

    /// The header: what the paper shows at the left, and a floating toolbar
    /// of symbols at the right, as in the Apple apps. The width of the paper
    /// picks the tier, so a long title truncates and the buttons stay.
    private var header: some View {
        let tier = HeaderTier(width: layout.width)
        return headerContent(compact: tier != .full, bare: tier == .bare)
            .font(PiperTheme.paperUI(.body, weight: .medium))
    }

    private func headerContent(compact: Bool, bare: Bool) -> some View {
        HStack(spacing: Metrics.headerSpacing) {
            switch item {
            case .note(let id): noteHeader(model.notes.note(id: id), compact: compact, bare: bare)
            case .article(let id): articleHeader(model.feeds.article(id), compact: compact, bare: bare)
            case .file: fileHeader(compact: compact, bare: bare)
            case .session(let id): sessionHeader(model.agents.runner.session(id), bare: bare)
            case .newSession(let folder):
                if !bare { label("New Session in " + URL(fileURLWithPath: folder).lastPathComponent) }
                else { Spacer(minLength: 0) }
                PaperToolbar { closeButton }
            case .browser(let id, let initialURL):
                browserHeader(id: id, initialURL: initialURL, compact: compact)
            }
        }
    }

    @ViewBuilder private var showAsMenu: some View {
        if let kind = item.fileKind(in: model), let registry = desk?.viewers {
            let available = registry.availableViewers(for: kind)
            if available.count > 1 {
                let current = activeViewer(for: kind, registry: registry)
                Menu {
                    ForEach(available, id: \.self) { viewer in
                        Button {
                            selectViewer(viewer, kind: kind, registry: registry)
                        } label: {
                            if viewer == current {
                                Label(viewer.title, systemImage: "checkmark")
                            } else {
                                Text(viewer.title)
                            }
                        }
                    }
                } label: {
                    Image(systemName: current.symbol)
                        .font(.system(size: Metrics.toolbarGlyph, weight: .medium))
                        .frame(width: Metrics.toolbarButton, height: Metrics.toolbarButton)
                        .foregroundStyle(PiperTheme.paperInk)
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("Show As")
                .accessibilityLabel("Show As")
            }
        }
    }

    private func activeViewer(for kind: FileKind, registry: ViewerRegistry) -> ViewerID {
        if let override = registry.selection(for: item), registry.availableViewers(for: kind).contains(override) {
            return override
        }
        switch kind {
        case .article(let id):
            if let article = model.feeds.article(id), let url = URL(string: article.url) {
                return model.articleTabs.tab(for: id, url: url) == .web ? .web : .reader
            }
        case .disk:
            if model.files.showsFileSource, registry.availableViewers(for: kind).contains(.source) {
                return .source
            }
        default:
            break
        }
        return registry.viewer(for: item, kind: kind)
    }

    private func selectViewer(_ viewer: ViewerID, kind: FileKind, registry: ViewerRegistry) {
        registry.select(viewer, for: item)
        switch kind {
        case .article(let id):
            if let article = model.feeds.article(id), let url = URL(string: article.url) {
                let tab: ArticleTab = viewer == .web ? .web : .reader
                model.articleTabs.choose(tab, for: id, url: url)
                if tab != .web { desk?.browsers.release(.article(id)) }
            }
        case .note(let id, let hasURL) where hasURL:
            if viewer != .web { desk?.browsers.release(.note(id)) }
        case .disk:
            model.files.showsFileSource = viewer == .source
        default:
            break
        }
    }

    /// Marks the article read or unread, with the Undo of Today.
    private func toggleRead(_ article: Article) {
        if let today = desk?.paper.today {
            today.toggleRead([.article(article, feed: model.feeds.feed(article.feedID))])
        } else {
            model.articleActions.setRead(!article.read, ids: [article.id], undoable: true)
        }
    }

    private var closeButton: some View {
        PaperButton(title: "Put Back", symbol: "xmark", help: "Put the paper back · Escape", action: close)
    }

    private func deleteNoteButton(_ id: String) -> some View {
        PaperButton(title: "Delete Note", symbol: "trash", help: "Delete Note") {
            if let desk {
                desk.deleteNote(id: id)
            } else {
                close()
            }
        }
    }

    @ViewBuilder private func noteHeader(_ note: Note?, compact: Bool, bare: Bool) -> some View {
        if let note, note.isLink, let url = note.url.flatMap(URL.init(string:)) {
            if showsBrowserBar, let page = desk?.browsers.page(for: .note(note.id), initialURL: url) {
                if !compact {
                    browserNavButtons(page: page)
                }
                if !bare {
                    BrowserAddressField(page: page)
                } else {
                    Spacer(minLength: 0)
                }
                PaperToolbar {
                    if !bare {
                        showAsMenu
                        if !compact {
                            PaperButton(title: "Open in Default Browser", symbol: "safari", help: "Open in Default Browser") {
                                if let current = page.currentURL { NSWorkspace.shared.open(current) }
                            }
                            .disabled(!page.hasURL)
                        }
                        deleteNoteButton(note.id)
                    }
                    closeButton
                }
            } else {
                if !bare {
                    let host = Site(url)?.key
                    if let host {
                        SiteIcon(favicons: model.favicons, host: host, title: note.displayTitle)
                    }
                    let subtitle = host ?? note.source ?? note.folder
                    let text = compact ? subtitle : [subtitle, RowTime.text(note.modifiedAt)].joined(separator: " · ")
                    label(text)
                } else {
                    Spacer(minLength: 0)
                }
                PaperToolbar {
                    if !bare {
                        showAsMenu
                        deleteNoteButton(note.id)
                    }
                    closeButton
                }
            }
        } else {
            if !bare, let note {
                label([note.folder, RowTime.text(note.modifiedAt)].joined(separator: " · "))
            } else {
                Spacer(minLength: 0)
            }
            PaperToolbar {
                if !bare, let note {
                    deleteNoteButton(note.id)
                }
                closeButton
            }
        }
    }

    @ViewBuilder private func articleHeader(_ article: Article?, compact: Bool, bare: Bool) -> some View {
        if let article {
            let feed = model.feeds.feed(article.feedID)
            let favorite = article.isFavorite
            let read = article.read
            if let url = URL(string: article.url),
               model.articleTabs.tab(for: article.id, url: url) == .web,
               let page = desk?.browsers.page(for: .article(article.id), initialURL: url) {
                if !compact {
                    browserNavButtons(page: page)
                }
                if !bare {
                    BrowserAddressField(page: page)
                } else {
                    Spacer(minLength: 0)
                }
                PaperToolbar {
                    if !bare {
                        showAsMenu
                        PaperButton(title: read ? "Mark as Unread" : "Mark as Read",
                                    symbol: read ? "circle.fill" : "circle", active: !read,
                                    help: read ? "Mark as Unread · E" : "Mark as Read · E") {
                            toggleRead(article)
                        }
                        PaperButton(title: favorite ? "Remove Favorite" : "Favorite",
                                    symbol: favorite ? "star.fill" : "star", active: favorite, tint: PiperTheme.star,
                                    help: favorite ? "Remove Favorite · K" : "Favorite · K") {
                            model.articleActions.toggleFavorite(article)
                        }
                        if !compact {
                            PaperButton(title: "Open in Default Browser", symbol: "safari", help: "Open in Default Browser") {
                                if let current = page.currentURL { NSWorkspace.shared.open(current) }
                            }
                            .disabled(!page.hasURL)
                        }
                    }
                    closeButton
                }
            } else {
                if !bare {
                    if let feed {
                        SiteIcon(favicons: model.favicons, host: feed.host, title: feed.title)
                    }
                    let text = compact
                        ? (model.articleActions.source(of: article) ?? article.title)
                        : [model.articleActions.source(of: article), RowTime.text(article.date)].compactMap { $0 }.joined(separator: " · ")
                    label(text)
                } else {
                    Spacer(minLength: 0)
                }
                PaperToolbar {
                    if !bare {
                        showAsMenu
                        PaperButton(title: read ? "Mark as Unread" : "Mark as Read",
                                    symbol: read ? "circle.fill" : "circle", active: !read,
                                    help: read ? "Mark as Unread · E" : "Mark as Read · E") {
                            toggleRead(article)
                        }
                        PaperButton(title: favorite ? "Remove Favorite" : "Favorite",
                                    symbol: favorite ? "star.fill" : "star", active: favorite, tint: PiperTheme.star,
                                    help: favorite ? "Remove Favorite · K" : "Favorite · K") {
                            model.articleActions.toggleFavorite(article)
                        }
                    }
                    closeButton
                }
            }
        } else {
            Spacer(minLength: 0)
            PaperToolbar { closeButton }
        }
    }

    @ViewBuilder private func fileHeader(compact: Bool, bare: Bool) -> some View {
        if !bare, let document = model.files.currentDocument {
            SheetMark()
            let text = compact
                ? document.name
                : ([model.library.vault.root.lastPathComponent] + document.folder.split(separator: "/").map(String.init) + [document.name])
                    .joined(separator: " › ")
            label(text)
        } else {
            Spacer(minLength: 0)
        }
        let workspace = model.files.workspace
        PaperToolbar {
            if !bare {
                showAsMenu
                PaperButton(title: "Back", symbol: "chevron.left", help: "Back · Command-[") { model.files.navigate(-1) }
                    .disabled(!workspace.history.indices.contains(workspace.position - 1))
                PaperButton(title: "Forward", symbol: "chevron.right", help: "Forward · Command-]") { model.files.navigate(1) }
                    .disabled(!workspace.history.indices.contains(workspace.position + 1))
            }
            closeButton
        }
    }

    @ViewBuilder private func sessionHeader(_ session: AgentSession?, bare: Bool) -> some View {
        if !bare {
            label(session?.title ?? "Session")
            if let session { SessionStateChip(session: session) }
        } else {
            Spacer(minLength: 0)
        }
        PaperToolbar { closeButton }
    }

    private func browserNavButtons(page: BrowserPage) -> some View {
        HStack(spacing: Metrics.navSpacing) {
            PaperButton(title: "Back", symbol: "chevron.left", help: "Back · Command-[") { page.goBack() }
                .disabled(!page.canGoBack)
            PaperButton(title: "Forward", symbol: "chevron.right", help: "Forward · Command-]") { page.goForward() }
                .disabled(!page.canGoForward)
        }
    }

    @ViewBuilder private func browserHeader(id: UUID, initialURL: URL?, compact: Bool) -> some View {
        if let page = desk?.browsers.page(for: .paper(id), initialURL: initialURL) {
            let subscribed = page.currentURL.flatMap(Site.init).map { site in
                model.feeds.feeds.contains { $0.host == site.key }
            } ?? false
            if !compact {
                browserNavButtons(page: page)
            }
            BrowserAddressField(page: page)
            PaperToolbar {
                PaperButton(
                    title: subscribed ? "Subscribed" : "Subscribe to Site",
                    symbol: subscribed ? "checkmark.circle" : "dot.radiowaves.up.forward",
                    active: subscribed,
                    help: subscribed ? "Subscribed" : "Subscribe to Site"
                ) {
                    desk?.commands?.perform(.subscribeSite)
                }
                .disabled(!page.hasURL || subscribed)
                PaperButton(title: "Save Page", symbol: "bookmark", help: "Save Page · Shift-Command-S") {
                    Task { @MainActor in await desk?.commands?.saveBrowserPage(page) }
                }
                .disabled(!page.hasURL)
                if !compact {
                    PaperButton(title: "Open in Default Browser", symbol: "safari", help: "Open in Default Browser") {
                        if let url = page.currentURL { NSWorkspace.shared.open(url) }
                    }
                    .disabled(!page.hasURL)
                }
                closeButton
            }
        } else {
            Spacer(minLength: 0)
            PaperToolbar { closeButton }
        }
    }

    private func label(_ text: String) -> some View {
        Text(text)
            .foregroundStyle(PiperTheme.paperMuted)
            .lineLimit(1).truncationMode(.middle)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - Content

    @ViewBuilder private var content: some View {
        switch item {
        case .note(let id):
            if let note = model.notes.note(id: id) {
                NoteDetail(model: model, note: note).id(note.id)
            } else {
                EmptyPane(title: "Note Deleted", detail: "This note was deleted.")
            }
        case .article(let id):
            if let article = model.feeds.article(id) {
                FeedArticleDetail(model: model, article: article).id(article.id)
            } else {
                EmptyPane(title: "Article Removed", detail: "This article is no longer in its feed.")
            }
        case .file:
            FilePaperContent(files: model.files, cardPresented: model.sessionPresentation == .card)
        case .session(let id):
            if let session = model.agents.runner.session(id) {
                SessionPane(model: model, session: session, folder: session.folder, started: started)
            } else {
                EmptyPane(title: "Session Deleted")
            }
        case .newSession(let folder):
            SessionPane(model: model, session: nil, folder: folder, started: started)
        case .browser(let id, let initialURL):
            if let page = desk?.browsers.page(for: .paper(id), initialURL: initialURL) {
                BrowserView(page: page).id(id)
            } else {
                EmptyPane(title: "Browser Unavailable")
            }
        }
    }
}

/// How much of its header a reader paper shows at its width.
enum HeaderTier: Equatable {
    case full, compact, bare

    /// A width of zero is a paper that has not laid out yet. It shows the full header.
    init(width: CGFloat, compactBelow: CGFloat = ReaderPaper.Metrics.compactHeaderWidth,
         bareBelow: CGFloat = ReaderPaper.Metrics.bareHeaderWidth) {
        if width <= 0 || width >= compactBelow { self = .full }
        else if width >= bareBelow { self = .compact }
        else { self = .bare }
    }
}

/// The trailing header actions of a reader paper, laid directly on the paper without an extra card.
struct PaperToolbar<Content: View>: View {
    @ViewBuilder let content: () -> Content

    private typealias Metrics = ReaderPaper.Metrics

    var body: some View {
        HStack(spacing: Metrics.navSpacing) { content() }
            .fixedSize()
    }
}

/// A button of a toolbar: a symbol in a circle that fills under the pointer.
/// A button without a symbol shows its title. The title is the accessibility
/// label, and the help names the key.
struct PaperButton: View {
    let title: String
    var symbol: String?
    var active = false
    /// The color of the symbol while the button is active.
    var tint = PiperTheme.brand
    let help: String
    let action: () -> Void

    @State private var hovered = false
    @Environment(\.isEnabled) private var enabled
    private typealias Metrics = ReaderPaper.Metrics

    var body: some View {
        Button(action: action) {
            Group {
                if let symbol {
                    Image(systemName: symbol)
                        .font(.system(size: Metrics.toolbarGlyph, weight: .medium))
                        .frame(width: Metrics.toolbarButton, height: Metrics.toolbarButton)
                } else {
                    Text(title).lineLimit(1).fixedSize()
                        .padding(.horizontal, Metrics.titleButtonPadding).frame(height: Metrics.toolbarButton)
                }
            }
            .foregroundStyle(!enabled ? Metrics.disabledInk
                             : active ? tint : PiperTheme.paperInk)
            .background(hovered && enabled ? PiperTheme.rowHover : .clear, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(PressStyle())
        .onHover { hovered = $0 }
        .help(help)
        .accessibilityLabel(title.isEmpty ? help : title)
    }
}

/// A press that dims the control and shrinks it a little, as on macOS.
struct PressStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? ReaderPaper.Metrics.pressedOpacity : 1)
            .scaleEffect(configuration.isPressed && !reduceMotion ? ReaderPaper.Metrics.pressedScale : 1)
            .animation(reduceMotion ? nil : .spring(duration: ReaderPaper.Metrics.spring), value: configuration.isPressed)
    }
}

/// The open file, in the editor, a text view, or Quick Look. It holds the
/// reading preferences, which belong to the view.
struct FilePaperContent: View {
    @Bindable var files: FileEditor
    /// True while the session card shows over the paper.
    let cardPresented: Bool

    private var reading = ReadingSettings()
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Group {
            if let document = files.currentDocument {
                if FilePresentation(document) == .markdown, let session = files.editor {
                    VStack(spacing: 0) {
                        EditorBanner(files: files, session: session)
                        EditorPane(page: files.editorPage,
                                   request: EditorPane.request(for: session, files: files, source: files.showsFileSource),
                                   session: session, theme: theme,
                                   anchor: files.requestedAnchor, anchorRequest: files.anchorRequest)
                    }
                    .background(paper)
                } else if files.showsFileSource, let source = FilePresentation.sourceText(for: document) {
                    PlainTextPreview(text: source)
                        .padding(.bottom, TabIslandMetrics.clearance)
                } else {
                    FilePreview(library: files.library, document: document)
                }
            } else {
                EmptyPane(title: "No File")
            }
        }
        .overlay(alignment: .bottom) {
            if let document = files.currentDocument, FilePresentation.sourceText(for: document) != nil {
                TabIsland(showsSource: $files.showsFileSource, cardPresented: cardPresented)
            }
        }
    }

    private var theme: EditorTheme {
        EditorTheme(theme: reading.theme, font: reading.font, size: reading.size, appearance: reading.appearance)
    }

    private var paper: Color {
        Color(nsColor: reading.theme.background(dark: (reading.appearance.colorScheme ?? colorScheme) == .dark))
    }
}

// MARK: - Metrics

/// The sizes of a reader paper come from the Write paper of September: a text
/// column of 600 points with 56-point margins at the sides.
extension ReaderPaper {
    enum Metrics {
        /// The opacity of the content of a reader paper without the keyboard focus.
        static let restOpacity = 0.72
        /// The spring of a pressed button and of the tabs.
        static let spring: Double = 0.25
        /// A pressed button dims and shrinks a little.
        static let pressedOpacity = 0.7
        static let pressedScale: CGFloat = 0.96
        static let readerHeaderHeight: CGFloat = 48
        /// Below this paper width the header drops its secondary buttons and the time.
        static let compactHeaderWidth: CGFloat = 520
        /// Below this paper width the header shows only the Put Back button.
        static let bareHeaderWidth: CGFloat = 240
        /// The grip of a reader paper. Its text starts at the side margin of the article.
        static let readerHeaderPadding = EdgeInsets(top: 14, leading: 56, bottom: 0, trailing: 16)
        /// The grip of a note paper, which has narrower margins.
        static let noteHeaderPadding = EdgeInsets(top: 14, leading: 28, bottom: 0, trailing: 16)
        /// The grip of a session paper, at the margin of the transcript.
        static let sessionHeaderPadding = EdgeInsets(top: 14, leading: 14, bottom: 0, trailing: 16)
        /// The header of a browser paper, balanced for the inline address field.
        static let browserHeaderPadding = EdgeInsets(top: 10, leading: 16, bottom: 10, trailing: 16)
        static let noteFootPadding = EdgeInsets(top: 10, leading: 28, bottom: 14, trailing: 20)
        static let footSpacing: CGFloat = 8
        /// The Subscribe bar under the text of an article.
        static let subscribeSpacing: CGFloat = 12
        static let subscribePadding = EdgeInsets(top: 12, leading: 14, bottom: 12, trailing: 14)
        static let subscribeMargin = EdgeInsets(top: 8, leading: 20, bottom: 16, trailing: 20)
        static let headerSpacing: CGFloat = 8
        static let navSpacing: CGFloat = 2
        static let toolbarButton: CGFloat = 30
        static let toolbarGlyph: CGFloat = 14
        /// The side padding of a toolbar button that shows its title.
        static let titleButtonPadding: CGFloat = 12
        /// The symbol of a disabled toolbar button.
        static let disabledInk = PiperTheme.paperFaint.opacity(0.6)
    }
}
