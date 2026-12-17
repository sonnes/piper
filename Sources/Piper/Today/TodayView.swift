import Agents
import AppKit
import Feeds
import Notes
import PiperCore
import SwiftUI

/// What the capture field holds: a note, a web link to save to `saved`,
/// the address of a feed or site, or `# Name` to switch to a note folder.
enum CaptureDraft: Equatable {
    case note
    case link(URL)
    case source(URL)
    case section(String)

    init(_ text: String) {
        if text.hasPrefix("# "), !text.contains("\n") {
            self = .section(String(text.dropFirst(2)).trimmingCharacters(in: .whitespaces))
            return
        }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.contains(where: \.isWhitespace), let url = CaptureLinks(trimmed).standaloneURL,
              url.isWeb else {
            self = .note
            return
        }
        self = Self.isSource(url) ? .source(url) : .link(url)
    }

    /// True for the address of a site, with no path, or of a feed.
    static func isSource(_ url: URL) -> Bool {
        let path = url.path.lowercased()
        if path.isEmpty || path == "/" { return url.query == nil }
        let name = (path as NSString).lastPathComponent
        return ["xml", "rss", "atom", "rdf"].contains((name as NSString).pathExtension)
            || ["feed", "rss", "atom", "feed.json", "index.xml"].contains(name)
    }
}

/// Today on the feed paper: the capture field and the combined list of notes and articles.
struct TodayView: View {
    @Bindable var today: TodayModel
    @Bindable var paper: FeedPaperModel
    @Bindable var model: AppModel
    let window: () -> NSWindow?

    @State private var showingSearch = false
    @FocusState private var searching: Bool
    @State private var composing = false
    @State private var composerTextHeight: CGFloat = 0
    @State private var completionIndex = 0
    @State private var chosenAction: SkillFolders.Action?
    @State private var editing: NoteEditSession?
    @Environment(\.paperDesk) private var desk
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var notes: NotesStore { model.notes }
    private var scope: PaperScope { paper.state.scope }
    private var folder: String? {
        if case .today(let folder) = scope { return folder }
        return nil
    }
    private var searchMode: Bool { showingSearch || !today.query.isEmpty }
    private var motion: Animation? { reduceMotion ? nil : .easeInOut(duration: Metrics.motionDuration) }
    private var canSave: Bool { !model.composerDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    private var completions: [SkillFolders.Action] {
        guard composing, let partial = SlashCommand.partialName(model.composerDraft) else { return [] }
        return Array(model.skills.completions(for: partial).prefix(SkillFolders.completionLimit))
    }

    private var composedAction: SkillFolders.Action? {
        guard let command = SlashCommand(model.composerDraft) else { return nil }
        return model.skills.action(for: command, chosen: chosenAction)
    }

    private var shown: TodayList { today.list(lens: paper.state.lens, scope: scope) }

    var body: some View {
        let shown = shown
        VStack(spacing: 0) {
            if searchMode { searchField(matches: shown.groups.flatMap(\.items).count) }
            composer
            FetchStrip(feeds: model.feeds, favicons: model.favicons)
            list(shown)
                .overlay(alignment: .bottom) { skillList }
                .overlay(alignment: .bottom) { floating(shown) }
        }
        .background(PiperTheme.paper)
        .sheet(item: $editing) { session in
            NoteEditor(model: model, session: session) {
                if model.saveNoteEdit(session) { editing = nil }
            }
        }
        .sheet(isPresented: Binding(get: { !today.filing.isEmpty }, set: { if !$0 { today.filing = [] } })) {
            FilePicker(today: today, items: today.filing)
        }
        .onChange(of: shown.order) { _, order in today.keepSelection(in: order) }
        .onChange(of: today.query) { _, _ in today.clearSelection() }
        .onChange(of: scope) { _, scope in
            today.clearSelection()
            today.resetKeeping()
            if scope.showsCaptures { paper.listKeys = keys }
        }
        .onChange(of: model.composerDraft) { _, _ in completionIndex = 0 }
        .onChange(of: paper.composerRequest, initial: true) { _, request in
            guard request != nil else { return }
            today.clearSelection()
            endSearch()
        }
        .onAppear {
            today.resetKeeping()
            paper.listKeys = keys
        }
    }

    // MARK: - Search

    private func searchField(matches: Int) -> some View {
        HStack(spacing: Metrics.searchSpacing) {
            Image(systemName: "magnifyingglass").font(.system(size: Metrics.searchIconSize)).foregroundStyle(PiperTheme.paperFaint)
            TextField("Search", text: $today.query)
                .textFieldStyle(.plain).focused($searching)
                .font(PiperTheme.paperUI(.row))
                .accessibilityLabel("Search Today")
                .onExitCommand { _ = escape() }
                .onAppear { if showingSearch { DispatchQueue.main.async { searching = true } } }
            Text(matches == 1 ? "1 match" : "\(matches) matches")
                .font(PiperTheme.paperUI(.body)).foregroundStyle(PiperTheme.paperFaint).lineLimit(1).fixedSize()
            if !today.query.isEmpty {
                Button { today.query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(PiperTheme.paperFaint) }
                    .buttonStyle(.plain).accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, Metrics.fieldInset)
        .frame(height: Metrics.composerHeight)
        .background(PiperTheme.paperTint, in: RoundedRectangle(cornerRadius: PaperRowMetrics.rowRadius))
        .padding(.horizontal, Metrics.composerPadding.leading)
        .padding(.top, Metrics.composerPadding.top)
    }

    // MARK: - Composer

    private var composer: some View {
        let metrics = CaptureEditor.Metrics.self
        let field = Metrics.self
        let inset = (field.composerInset.height + metrics.regionInset) * 2
        let height = min(max(composerTextHeight, field.composerHeight),
                         metrics.lineHeight * CGFloat(field.maxLines) + inset)
        let hint = composerHint
        return HStack(alignment: .top, spacing: 0) {
            Text("+")
                .font(Font(field.plusFont as CTFont))
                .foregroundStyle(PiperTheme.paperFaint)
                .frame(width: field.composerTextInset)
                .alignmentGuide(.top) { $0[.firstTextBaseline] - field.plusBaseline }
                .accessibilityHidden(true)
            CaptureEditor(text: $model.composerDraft, focused: $composing,
                          placeholder: "Write a note, or paste a link to save",
                          command: composerCommand, contentHeight: { composerTextHeight = $0 },
                          textInset: field.composerInset)
                .frame(height: height)
            if let hint {
                Text(hint)
                    .font(PiperTheme.paperUI(.body)).foregroundStyle(PiperTheme.paperFaint)
                    .lineLimit(1).help(hint)
                    .padding(.trailing, field.fieldInset)
                    .frame(height: field.composerHeight)
                    .allowsHitTesting(false)
            }
        }
        .background(PiperTheme.paperTint, in: RoundedRectangle(cornerRadius: PaperRowMetrics.rowRadius, style: .continuous))
        .background {
            RoundedRectangle(cornerRadius: PaperRowMetrics.rowRadius + field.focusRingWidth, style: .continuous)
                .fill(composing ? PiperTheme.brand : .clear)
                .padding(-field.focusRingWidth)
        }
        .padding(field.composerPadding)
    }

    private var composerHint: String? {
        guard composing else { return nil }
        if let action = composedAction { return "Return runs /\(action.skill.name) in \(action.folder.name)" }
        if !completions.isEmpty { return "Tab completes · ↑↓ choose" }
        switch CaptureDraft(model.composerDraft) {
        case .note, .section: return nil
        case .link: return "Return saves to Saved"
        case .source: return "Return subscribes · ⌥Return saves link"
        }
    }

    @ViewBuilder private var skillList: some View {
        if !completions.isEmpty {
            SkillCompletions(actions: completions, selected: min(completionIndex, completions.count - 1)) {
                complete($0, run: false)
            }
            .padding(.horizontal, Metrics.completionMargin)
            .padding(.bottom, Metrics.completionBottom)
        }
    }

    // MARK: - List

    private func list(_ shown: TodayList) -> some View {
        let groups = shown.groups
        let order = shown.order
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                    ForEach(groups, id: \.title) { group in
                        Section {
                            ForEach(group.items) { item in
                                row(item, order: order).id(item.id)
                            }
                        } header: {
                            PaperGroupHeader(title: group.title)
                        }
                    }
                    if showsOlderNote && !groups.isEmpty { olderNote }
                }
                .padding(PaperRowMetrics.listPadding)
                .padding(.bottom, today.multiple ? Metrics.barHeight + Metrics.barBottom : 0)
            }
            .overlay { if groups.isEmpty { empty } }
            .animation(motion, value: model.feeds.revision)
            .onChange(of: today.anchor) { _, ref in
                if let ref { withAnimation(motion) { proxy.scrollTo(ref) } }
            }
        }
        .frame(maxHeight: .infinity)
    }

    private var showsOlderNote: Bool {
        scope == .today(section: nil) && paper.state.lens == .all && today.query.isEmpty && today.hasOlderUnread()
    }

    private var olderNote: some View {
        Text("Older unread articles are in Feeds › All Unread.")
            .font(PiperTheme.paperUI(.body))
            .foregroundStyle(PiperTheme.paperFaint)
            .padding(Metrics.olderNotePadding)
    }

    @ViewBuilder private var empty: some View {
        if !today.query.isEmpty {
            PaperEmpty(symbol: "magnifyingglass", title: "No Results", detail: "Try another word.")
        } else {
            switch paper.state.lens {
            case .saved:
                PaperEmpty(symbol: "bookmark", title: "Nothing Saved", detail: "Paste a link above, or press Shift twice on a web page.")
            case .favorites:
                PaperEmpty(symbol: "star", title: "No Favorites", detail: "Press \(TodayVerb.keep.glyph) on an article to star it.")
            case .notes, .all:
                if let folder {
                    PaperEmpty(symbol: "tray", title: "Nothing in \(folder)", detail: "Write a note above.")
                } else {
                    VStack(spacing: 0) {
                        PaperEmpty(symbol: "tray", title: "Nothing Today", detail: "Write a note above, or paste a link to save.")
                        if showsOlderNote { olderNote }
                    }
                }
            }
        }
    }

    private func row(_ item: TodayItem, order: [TodayItem.Ref]) -> some View {
        TodayRow(item: item, selected: today.selection.contains(item.id), model: model,
                 verbs: verbs(for: item),
                 folder: folder == nil && item.note?.folder != Note.defaultFolder ? item.note?.folder : nil) {
            click(item, order: order)
        }
    }

    // MARK: - Floating Bar And Undo

    @ViewBuilder private func floating(_ shown: TodayList) -> some View {
        VStack(spacing: Metrics.floatingSpacing) {
            if let undo = today.undo {
                UndoToast(offer: undo, run: today.runUndo)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
            if today.multiple, !today.selection.isEmpty {
                let selected = shown.rows(today.selection)
                SelectionBar(count: today.selection.count, model: model, verbs: verbs(for: selected),
                             cancel: today.clearSelection)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .padding(.bottom, Metrics.barBottom)
        .animation(motion, value: today.undo?.id)
        .animation(motion, value: today.multiple)
    }

    // MARK: - Actions

    private func verbs(for item: TodayItem) -> RowVerbs {
        let context = context(targets(item), first: item)
        let article = item.article
        let feed = article.flatMap { $0.isSaved ? nil : model.feeds.feed($0.feedID) }
        return RowVerbs(
            context: context,
            run: { run($0, context) },
            send: { today.send(targets(item), action: $0) },
            ask: { today.ask(item) },
            open: { open(item) },
            openFeed: feed.map { feed in { paper.pick(.feed(feed.id)) } },
            hideFeed: feed.map { feed in (feed.title, { today.hideInToday(feed: feed.id) }) }
        )
    }

    private func verbs(for items: [TodayItem]) -> RowVerbs {
        let context = context(items, first: items.first)
        return RowVerbs(context: context, run: { run($0, context) }, send: { today.send(items, action: $0) },
                        ask: { if let first = items.first { today.ask(first) } })
    }

    private func context(_ items: [TodayItem], first: TodayItem?) -> TodayVerb.Context {
        TodayVerb.Context(today: today, items: items, first: first, open: { open($0) },
                          edit: { editing = model.editNote($0) },
                          editInWindow: { desk?.commands?.editNote($0) })
    }

    private func run(_ verb: TodayVerb, _ context: TodayVerb.Context) {
        withAnimation(verb.animates ? motion : nil) { verb.run(context) }
    }

    private func targets(_ item: TodayItem) -> [TodayItem] {
        guard today.multiple, today.selection.contains(item.id), today.selection.count > 1 else { return [item] }
        return chosen()
    }

    private func chosen() -> [TodayItem] {
        shown.rows(today.selection)
    }

    private func click(_ item: TodayItem, order: [TodayItem.Ref]) {
        let flags = NSApp.currentEvent?.modifierFlags ?? NSEvent.modifierFlags
        composing = false
        searching = false
        window()?.makeFirstResponder(nil)
        if !flags.intersection([.command, .shift]).isEmpty {
            today.extend(to: item.id, range: flags.contains(.shift), in: order)
            return
        }
        if today.selection == [item.id] {
            open(item)
        } else {
            today.select(item.id)
            open(item)
        }
    }

    private func open(_ item: TodayItem) {
        switch item.id {
        case .note(let id): desk?.open(.note(id))
        case .article(let id):
            today.open(article: id)
            if let article = item.article { model.articleActions.openAsPaper(article) }
        }
    }

    // MARK: - Composer Actions

    private func complete(_ action: SkillFolders.Action, run: Bool) {
        chosenAction = action
        if run && action.skill.argumentHint == nil {
            model.composerDraft = "/" + action.skill.name
            save(saveLink: false)
        } else {
            model.composerDraft = "/" + action.skill.name + " "
        }
    }

    private func save(saveLink: Bool) {
        guard canSave else { return }
        if let command = SlashCommand(model.composerDraft), let action = composedAction {
            do {
                guard let session = try model.send.run(command, action: action) else { return }
                model.messages.show("Running /\(command.name) in \(session.folderName)")
                clearComposer()
            } catch {
                model.messages.report(error)
            }
            return
        }
        let target = folder ?? Note.defaultFolder
        switch CaptureDraft(model.composerDraft) {
        case .source(let url) where !saveLink:
            paper.showSources(address: url.absoluteString)
            clearComposer()
        case .link(let url), .source(let url):
            model.feeds.saveLink(url: url.absoluteString, uniqueID: CaptureLinks.canonical(url))
            clearComposer()
        case .section(let name):
            guard !name.isEmpty else { return }
            clearComposer()
            paper.pick(.today(section: name))
        case .note:
            do { try notes.add(body: model.composerDraft, folder: target) } catch { return model.messages.report(error) }
            clearComposer()
        }
    }

    private func clearComposer() {
        model.composerDraft = ""
        chosenAction = nil
        today.query = ""
        showingSearch = false
        today.clearSelection()
        composing = true
    }

    private func beginSearch() {
        composing = false
        showingSearch = true
        searching = true
    }

    private func endSearch() {
        today.query = ""
        showingSearch = false
        searching = false
        composing = true
    }

    // MARK: - Keys

    private var keys: [PaperKey] {
        let today = today
        let selected = { !today.selection.isEmpty }
        let lenses = TodayLens.allCases.enumerated().map { offset, lens in
            PaperKey(key: CommandKey(String(offset + 1), []), title: "view") { paper.pickLens(lens) }
        }
        let verbs = TodayVerb.keys(context: { context(chosen(), first: chosen().first) }, run: run)
        let keys = [
            PaperKey(key: .up, title: "move") { today.move(-1, extending: false, in: shown.order) },
            PaperKey(key: .down, title: "move") { today.move(1, extending: false, in: shown.order) },
            PaperKey(key: CommandKey.up.shifted, title: "add to the selection") { today.move(-1, extending: true, in: shown.order) },
            PaperKey(key: CommandKey.down.shifted, title: "add to the selection") { today.move(1, extending: true, in: shown.order) }
        ] + verbs.plain + lenses + [
            PaperKey(key: .escape, title: "clear the selection", isOn: selected) { clearSelection() },
            PaperKey(key: .escape, title: "end the search", isOn: { searchMode }) { endSearch() },
            PaperKey(key: CommandKey("f"), title: "search", inText: true) { beginSearch() },
            PaperKey(key: CommandKey("a"), title: "select all") {
                let order = shown.order
                today.selection = Set(order)
                today.multiple = !order.isEmpty
            }
        ] + verbs.command
        let paper = paper
        return keys.map { $0.only(when: { paper.state.scope.showsCaptures }) }
    }

    private func clearSelection() {
        today.clearSelection()
        composing = true
    }

    private func escape() -> Bool {
        if !today.selection.isEmpty { clearSelection() }
        else if searchMode { endSearch() }
        else if !paper.state.isAtBase { paper.showBase() }
        else { return false }
        return true
    }

    private func composerCommand(_ selector: Selector) -> Bool {
        let flags = (NSApp.currentEvent?.modifierFlags ?? []).intersection([.shift, .control, .option, .command])
        if flags.isEmpty, !completions.isEmpty {
            let current = min(completionIndex, completions.count - 1)
            switch selector {
            case #selector(NSResponder.moveDown(_:)): completionIndex = min(current + 1, completions.count - 1)
            case #selector(NSResponder.moveUp(_:)): completionIndex = max(current - 1, 0)
            case #selector(NSResponder.insertTab(_:)): complete(completions[current], run: false)
            case #selector(NSResponder.insertNewline(_:)): complete(completions[current], run: true)
            case #selector(NSResponder.cancelOperation(_:)): model.composerDraft = ""
            default: return false
            }
            return true
        }
        switch selector {
        case #selector(NSResponder.insertNewline(_:)), #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)):
            guard flags.isDisjoint(with: [.shift, .control, .command]) else { return false }
            self.save(saveLink: flags.contains(.option))
            return true
        case #selector(NSResponder.cancelOperation(_:)):
            return escape()
        default:
            return false
        }
    }
}

// MARK: - Metrics

extension TodayView {
    enum Metrics {
        static let composerHeight: CGFloat = 48
        static let composerPadding = EdgeInsets(top: 16, leading: 20, bottom: 4, trailing: 20)
        static let composerTextInset: CGFloat = 40
        static let plusFont = PiperTheme.paperUINS(.reading)
        static let composerInset = CaptureEditor.Metrics.centeredInset(fieldHeight: composerHeight)
        static let plusBaseline: CGFloat = {
            var character = UniChar(("+" as Character).asciiValue ?? 0)
            var glyph = CGGlyph(0)
            CTFontGetGlyphsForCharacters(plusFont as CTFont, &character, &glyph, 1)
            let bounds = plusFont.boundingRect(forCGGlyph: glyph)
            return CaptureEditor.Metrics.firstLineMiddle(textInset: composerInset) + bounds.midY
        }()
        static let focusRingWidth: CGFloat = 3
        static let maxLines = 5
        static let completionMargin: CGFloat = 14
        static let olderNotePadding = EdgeInsets(top: 14, leading: 12, bottom: 4, trailing: 12)
        static let barHeight: CGFloat = 44
        static let barBottom: CGFloat = 16
        static let barSpacing: CGFloat = 4
        static let barPadding: CGFloat = 8
        static let barShadowRadius: CGFloat = 8
        static let barShadowY: CGFloat = 2
        static let floatingSpacing: CGFloat = 8
        static let barCountPadding: CGFloat = 8
        static let barCloseSize: CGFloat = 24
        static let barKeySpacing: CGFloat = 5
        static let barLabelPadding: CGFloat = 8
        static let barLabelCompactPadding: CGFloat = 6
        static let toastSpacing: CGFloat = 12
        static let toastPadding: CGFloat = 16
        static let ruleWidth: CGFloat = 1
        static let fieldInset: CGFloat = 14
        static let searchSpacing: CGFloat = 6
        static let searchIconSize: CGFloat = 12
        static let completionBottom: CGFloat = 4
        static let motionDuration: Double = 0.2
    }
}

struct UndoToast: View {
    let offer: UndoOffer
    let run: () -> Void

    var body: some View {
        HStack(spacing: TodayView.Metrics.toastSpacing) {
            Text(offer.message).foregroundStyle(PiperTheme.paperInk)
            Button("Undo", action: run)
                .buttonStyle(.plain).fontWeight(.semibold).foregroundStyle(PiperTheme.brand)
                .help("Undo · ⌘Z")
        }
        .font(PiperTheme.paperUI(.body))
        .padding(.horizontal, TodayView.Metrics.toastPadding)
        .frame(height: TodayView.Metrics.barHeight)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(PiperTheme.paperRule, lineWidth: TodayView.Metrics.ruleWidth))
        .shadow(color: PiperTheme.barShadow, radius: TodayView.Metrics.barShadowRadius, y: TodayView.Metrics.barShadowY)
        .accessibilityElement(children: .combine)
    }
}

struct SelectionBar: View {
    let count: Int
    let model: AppModel
    let verbs: RowVerbs
    let cancel: () -> Void

    var body: some View {
        ViewThatFits(in: .horizontal) {
            items(keys: true)
            items(keys: false)
        }
        .font(PiperTheme.paperUI(.body, weight: .medium))
        .padding(.horizontal, TodayView.Metrics.barPadding)
        .frame(height: TodayView.Metrics.barHeight)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(PiperTheme.paperRule, lineWidth: TodayView.Metrics.ruleWidth))
        .shadow(color: PiperTheme.barShadow, radius: TodayView.Metrics.barShadowRadius, y: TodayView.Metrics.barShadowY)
    }

    private func items(keys: Bool) -> some View {
        HStack(spacing: TodayView.Metrics.barSpacing) {
            Text("\(count) selected").foregroundStyle(PiperTheme.paperMuted).padding(.horizontal, TodayView.Metrics.barCountPadding).fixedSize()
            ForEach(TodayVerb.bar) { verb in
                if verb.listsSkills {
                    Menu { SendItems(model: model, verbs: verbs) } label: { label(verb.name, key: verb.glyph, keys: keys) }
                        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                        .help(verb.help())
                        .accessibilityLabel(verb.name)
                } else {
                    bar(verb.name, key: verb.glyph, keys: keys) { verbs.run(verb) }
                        .disabled(!verbs.isAvailable(verb))
                }
            }
            Button(action: cancel) { Image(systemName: "xmark").foregroundStyle(PiperTheme.paperMuted).frame(width: TodayView.Metrics.barCloseSize, height: TodayView.Metrics.barCloseSize) }
                .buttonStyle(.plain).help("Clear the selection · Escape").accessibilityLabel("Clear the selection")
        }
    }

    private func bar(_ title: String, key: String, keys: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) { label(title, key: key, keys: keys) }
            .buttonStyle(.plain)
            .help("\(title) · \(key)")
            .accessibilityLabel(title)
    }

    private func label(_ title: String, key: String, keys: Bool) -> some View {
        HStack(spacing: TodayView.Metrics.barKeySpacing) {
            Text(title).foregroundStyle(PiperTheme.paperInk)
            if keys { Text(key).font(PiperTheme.paperUI(.body)).foregroundStyle(PiperTheme.paperFaint) }
        }
        .fixedSize()
        .padding(.horizontal, keys ? TodayView.Metrics.barLabelPadding : TodayView.Metrics.barLabelCompactPadding)
        .frame(height: TodayRow.Metrics.verbButton)
        .contentShape(Capsule())
    }
}
