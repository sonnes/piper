import Agents
import AppKit
import Feeds
import Notes
import PiperCore
import SwiftUI
import Vault

/// Unified folder list paper: renders any virtual (`DatabaseSource`) or disk (`DiskSource`) folder
/// with breadcrumbs, adaptive header density, optional quick-capture bar, and uniform row actions.
struct FolderPaperView: View {
    @Bindable var paper: FeedPaperModel
    @Bindable var model: AppModel
    let window: () -> NSWindow?

    @State private var composing = false
    /// The width of the header row, without its padding.
    @State private var headerWidth: CGFloat = 0
    @State private var composerTextHeight: CGFloat = 0
    @State private var completionIndex = 0
    @State private var chosenAction: SkillFolders.Action?
    @Environment(DeskMarks.self) private var marks: DeskMarks?
    @Environment(\.paperDesk) private var desk
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var currentFolder: NodeID { paper.currentFolder }
    private var breadcrumbs: [NodeBreadcrumb] { paper.router.breadcrumbs(of: currentFolder) }
    private var supportsCapture: Bool { paper.router.supportsCapture(in: currentFolder) }
    private var isDiskRoot: Bool {
        if case .disk(_, let relative) = currentFolder { return relative.isEmpty }
        return false
    }
    private var showsFetchStrip: Bool {
        switch currentFolder {
        case .today, .feeds, .feedsUnread: return true
        default: return false
        }
    }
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

    var body: some View {
        // Each source reads the store it lists, so a change in one store leaves the other folders alone.
        let nodes = children()
        let groups = Self.group(nodes, in: currentFolder)
        VStack(alignment: .leading, spacing: 0) {
            header
            if isDiskRoot {
                swatches.padding(Metrics.swatchPadding)
            }
            if supportsCapture {
                composer
            }
            if currentFolder == .feedsRecent, !nodes.isEmpty {
                Text(RecentNotice.summary(scan: model.siteScan, feeds: model.feeds))
                    .font(PiperTheme.paperUI(.body))
                    .foregroundStyle(PiperTheme.paperMuted)
                    .padding(Metrics.summaryPadding)
            }
            if showsFetchStrip {
                FetchStrip(feeds: model.feeds, favicons: model.favicons)
            }
            list(nodes: nodes, groups: groups)
                .overlay(alignment: .bottom) { skillList }
                .overlay(alignment: .bottom) { undoOverlay }
        }
        .background(PiperTheme.paper)
        .onChange(of: model.composerDraft) { _, _ in completionIndex = 0 }
        .onChange(of: paper.composerRequest, initial: true) { _, request in
            guard request != nil else { return }
            paper.selectedNode = nil
            composing = true
        }
        .onChange(of: currentFolder) { _, folder in
            composing = false
            paper.listKeys = keys(for: nodes)
            // The user may have given access since the scan failed.
            if folder == .feedsRecent, case .failed = model.siteScan.state { model.siteScan.scan() }
        }
        .onChange(of: nodes.map(\.id)) { _, _ in
            paper.listKeys = keys(for: nodes)
        }
        .onChange(of: paper.selectedNode) { _, _ in
            paper.listKeys = keys(for: nodes)
        }
        .onAppear {
            paper.listKeys = keys(for: nodes)
        }
    }

    /// The rows of the current folder. A disk folder reads the disk, so it follows `diskRevision`.
    private func children() -> [Node] {
        if case .disk = currentFolder { _ = paper.diskRevision }
        return paper.router.children(of: currentFolder)
    }

    // MARK: - Header

    /// The width of the header picks the tier, so a long title truncates and the buttons stay.
    private var header: some View {
        headerRow(tier: FolderHeaderTier(width: headerWidth))
            .frame(maxWidth: .infinity)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { headerWidth = $0 }
            .padding(Metrics.headerPadding)
            .background(WindowDragArea())
    }

    private func headerRow(tier: FolderHeaderTier) -> some View {
        let crumbs = breadcrumbs
        let atRoot = crumbs.count <= 1
        return HStack(alignment: .center, spacing: Metrics.headerSpacing) {
            if paper.history.canGoBack || paper.history.canGoForward {
                HStack(spacing: Metrics.navSpacing) {
                    navButton(symbol: "chevron.left", title: "Back", enabled: paper.history.canGoBack) {
                        paper.goBack()
                    }
                    if tier != .bare {
                        navButton(symbol: "chevron.right", title: "Forward", enabled: paper.history.canGoForward) {
                            paper.goForward()
                        }
                    }
                }
            }
            if tier != .bare {
                if atRoot || tier == .titleOnly {
                    Text(paper.router.title(of: currentFolder))
                        .font(PiperTheme.paperTitle(atRoot ? .title : .heading))
                        .lineLimit(1)
                        .minimumScaleFactor(Metrics.titleMinimumScale)
                        .truncationMode(.tail)
                        .accessibilityAddTraits(.isHeader)
                } else {
                    breadcrumbBar(crumbs: crumbs, iconsOnlyForAncestors: tier == .iconAncestors)
                }
            }
            Spacer(minLength: Metrics.headerGap)
            if tier == .full, atRoot, currentFolder == .today {
                Text(Date().formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)))
                    .font(PiperTheme.paperUI(.body))
                    .foregroundStyle(PiperTheme.paperFaint)
                    .monospacedDigit()
                    .fixedSize()
            }
            if tier != .bare, currentFolder == .feeds || currentFolder == .feedsRecent {
                RowAction(symbol: "plus", title: Command.addFeed.title, tint: PiperTheme.brand) {
                    desk?.commands?.perform(.addFeed)
                }
            }
            if tier != .bare, paper.showsFeedList {
                ArticleListActions(feeds: model.feeds, error: paper.currentFeedError,
                                   hasUnread: paper.listHasUnread,
                                   compact: tier != .full,
                                   markAllRead: { paper.markAllRead() })
            }
            if tier == .full, currentFolder == .agents {
                RowAction(symbol: "square.and.pencil", title: "New Session", tint: PiperTheme.brand) {
                    desk?.open(.newSession(model.library.agentFolder))
                }
            }
            moreMenu
        }
    }

    private func navButton(symbol: String, title: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: Metrics.navGlyph, weight: .semibold))
                .foregroundStyle(enabled ? PiperTheme.paperMuted : PiperTheme.paperFaint.opacity(Metrics.disabledOpacity))
                .frame(width: Metrics.navButtonSize, height: Metrics.navButtonSize)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .help(title)
        .accessibilityLabel(title)
    }

    private func breadcrumbBar(crumbs: [NodeBreadcrumb], iconsOnlyForAncestors: Bool) -> some View {
        HStack(spacing: Metrics.crumbSpacing) {
            ForEach(Array(crumbs.enumerated()), id: \.element.id) { index, crumb in
                let isLast = index == crumbs.count - 1
                if index > 0 {
                    Text("›")
                        .font(PiperTheme.paperUI(.body, weight: .medium))
                        .foregroundStyle(PiperTheme.paperFaint)
                        .accessibilityHidden(true)
                }
                if isLast {
                    Text(crumb.title)
                        .font(PiperTheme.paperTitle(.heading))
                        .foregroundStyle(PiperTheme.paperInk)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .accessibilityAddTraits(.isHeader)
                } else {
                    Menu {
                        let siblings = crumb.siblings()
                        if siblings.isEmpty {
                            Button(crumb.title) { paper.openFolder(crumb.id) }
                        } else {
                            ForEach(siblings) { sibling in
                                Button {
                                    paper.openFolder(sibling.id)
                                } label: {
                                    if sibling.id == crumb.id {
                                        Label(sibling.title, systemImage: "checkmark")
                                    } else {
                                        Text(sibling.title)
                                    }
                                }
                            }
                        }
                    } label: {
                        if iconsOnlyForAncestors {
                            Image(systemName: "folder")
                                .font(.system(size: Metrics.crumbIconSize))
                                .foregroundStyle(PiperTheme.paperMuted)
                        } else {
                            Text(crumb.title)
                                .font(PiperTheme.paperUI(.body, weight: .medium))
                                .foregroundStyle(PiperTheme.paperMuted)
                                .lineLimit(1)
                        }
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .help(crumb.title)
                    .accessibilityLabel("Navigate from \(crumb.title)")
                }
            }
        }
    }

    private var moreMenu: some View {
        Menu {
            item(.newCapture)
            item(.newNote)
            item(.newFolder)
            Button("Add Folder…") { paper.addFolder() }
            item(.addFeed)
            if currentFolder == .agents {
                Button("New Session") { desk?.open(.newSession(model.library.agentFolder)) }
            }
            if paper.showsFeedList {
                Divider()
                Button("Refresh All Feeds") { model.feeds.refreshAll() }
                Button(Command.markAllAsRead.title) { paper.markAllRead() }
                    .disabled(!paper.listHasUnread)
            }
            if currentFolder == .feedsRecent {
                Divider()
                Button("Scan Again") { model.siteScan.scan() }
                    .disabled(!model.siteScan.usesHistory || model.siteScan.state == .scanning)
            }
            if currentFolder == .feeds {
                Divider()
                item(.importNetNewsWire)
                item(.importOPML)
                item(.exportOPML)
            }
            if let feedID = currentFolder.feedID, let feed = model.feeds.subscription(feedID) {
                Divider()
                Button(feed.mode == .on ? "Hide in Today" : "Show in Today") {
                    paper.today.setFeedInToday(feed.mode != .on, feed: feedID)
                }
                Button("Rename Feed…") { paper.promptRenameFeed(feedID) }
                Button("Refresh Feed") { model.feeds.refresh(id: feedID) }
                if let home = feed.home.flatMap(URL.init(string:)) {
                    Button("Open Site in Browser") { NSWorkspace.shared.open(home) }
                }
                Button("Copy Feed Address") { model.messages.copy(feed.id) }
                Button("Unsubscribe", role: .destructive) { paper.unsubscribe(feed: feedID) }
            }
            if currentFolder.isDisk, let url = paper.router.disk.url(for: currentFolder) {
                Divider()
                Button("Show in Finder") { NSWorkspace.shared.open(url) }
            }
            if case .folder(let path) = paper.state.tab, model.library.canRemoveFolder {
                Button("Remove Folder") { model.library.removeWikiFolder(path) }
            }
            Divider()
            item(.goToFile)
            item(.refresh)
            item(.settings)
        } label: {
            Image(systemName: "ellipsis.circle")
                .font(.system(size: Metrics.moreGlyph))
                .foregroundStyle(PiperTheme.paperMuted)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("More")
        .accessibilityLabel("More")
    }

    private func item(_ command: Command) -> some View {
        Button(command.title) { desk?.commands?.perform(command) }
    }

    // MARK: - Swatches

    private var swatches: some View {
        let current = paper.color(of: paper.state.tab)
        return HStack(spacing: Metrics.swatchSpacing) {
            Text("Tab color").foregroundStyle(PiperTheme.paperFaint)
            ForEach(TabColor.allCases) { color in
                Button {
                    paper.setTabColor(color)
                } label: {
                    Circle()
                        .fill(PaperTabs.Metrics.fill(color))
                        .overlay(Circle().strokeBorder(PiperTheme.paper, lineWidth: Metrics.swatchBorder))
                        .overlay {
                            let line = color == current ? Metrics.selectedSwatchRing : Metrics.swatchRing
                            Circle().inset(by: -line / 2)
                                .stroke(color == current ? PiperTheme.paperInk : PiperTheme.paperRule, lineWidth: line)
                        }
                        .frame(width: Metrics.swatchSize, height: Metrics.swatchSize)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help(color.name)
                .accessibilityLabel(color.name)
            }
        }
        .font(PiperTheme.paperUI(.body))
    }

    // MARK: - Quick Capture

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
        case .link: return "Return saves to Notes"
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

    @ViewBuilder private var undoOverlay: some View {
        if let undo = paper.today.undo {
            UndoToast(offer: undo, run: paper.today.runUndo)
                .padding(.bottom, Metrics.barBottom)
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .animation(motion, value: paper.today.undo?.id)
        }
    }

    private func complete(_ action: SkillFolders.Action, run: Bool) {
        chosenAction = action
        if run && action.skill.argumentHint == nil {
            model.composerDraft = "/" + action.skill.name
            saveCapture(saveLink: false)
        } else {
            model.composerDraft = "/" + action.skill.name + " "
        }
    }

    private func saveCapture(saveLink: Bool) {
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
        let target = paper.captureNoteFolder
        switch CaptureDraft(model.composerDraft) {
        case .source(let url) where !saveLink:
            let address = url.absoluteString
            clearComposer()
            paper.promptAddFeed(address)
        case .link(let url), .source(let url):
            clearComposer()
            Task { @MainActor in
                await model.saveExternalLink(url: url, folder: target)
            }
        case .section(let name):
            guard !name.isEmpty else { return }
            clearComposer()
            paper.createNoteFolder(named: name)
        case .note:
            do {
                try model.notes.add(body: model.composerDraft, folder: target)
            } catch {
                model.messages.report(error)
                return
            }
            clearComposer()
        }
    }

    private func clearComposer() {
        model.composerDraft = ""
        chosenAction = nil
        paper.selectedNode = nil
        composing = true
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
            saveCapture(saveLink: flags.contains(.option))
            return true
        case #selector(NSResponder.cancelOperation(_:)):
            composing = false
            window()?.makeFirstResponder(nil)
            return true
        default:
            return false
        }
    }

    // MARK: - List

    /// The identity of a row. A lazy stack keeps the old content of a row that moves to another section or
    /// folder under the same ID, so a row there is a new row.
    private struct RowID: Hashable {
        let folder: NodeID
        let section: String?
        let node: NodeID
    }

    private struct Row: Identifiable {
        let id: RowID
        let node: Node
    }

    private struct NodeGroup: Identifiable {
        let id: String
        let title: String?
        var rows: [Row]
    }

    private static func group(_ nodes: [Node], in folder: NodeID) -> [NodeGroup] {
        var groups: [NodeGroup] = []
        for node in nodes {
            let row = Row(id: RowID(folder: folder, section: node.section, node: node.id), node: node)
            if let last = groups.last, last.title == node.section {
                groups[groups.count - 1].rows.append(row)
            } else {
                groups.append(NodeGroup(id: "group-\(groups.count)-\(node.section ?? "")", title: node.section, rows: [row]))
            }
        }
        return groups
    }

    private func list(nodes: [Node], groups: [NodeGroup]) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                    ForEach(groups) { group in
                        if let title = group.title {
                            Section {
                                ForEach(group.rows) { row(for: $0.node) }
                            } header: {
                                PaperGroupHeader(title: title)
                            }
                        } else {
                            ForEach(group.rows) { row(for: $0.node) }
                        }
                    }
                }
                .padding(PaperRowMetrics.listPadding)
            }
            .overlay {
                if nodes.isEmpty { emptyState }
            }
            .onChange(of: paper.selectedNode) { _, id in
                if let row = groups.lazy.flatMap(\.rows).first(where: { $0.node.id == id }) { proxy.scrollTo(row.id) }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder private var emptyState: some View {
        if currentFolder.isDisk, let error = model.library.scanError {
            PaperEmpty(symbol: "exclamationmark.triangle", title: "Cannot Read Folder", detail: error)
        } else {
            switch currentFolder {
            case .today:
                PaperEmpty(symbol: "tray", title: "Nothing Today", detail: "Write a note above, or paste a link to save.")
            case .notes:
                PaperEmpty(symbol: "doc.text", title: "No Notes", detail: "Write a note above.")
            case .favorites, .feedsFavorites:
                PaperEmpty(symbol: "star", title: "No Favorites", detail: "Favorite an article to keep it here.")
            case .feeds:
                PaperEmpty(symbol: "dot.radiowaves.up.forward", title: "No Feeds Yet",
                           detail: "Click + above or press Shift-Command-N to subscribe or import OPML.")
            case .feedsRecent:
                let notice = RecentNotice(scan: model.siteScan, feeds: model.feeds)
                PaperEmpty(symbol: notice.symbol, title: notice.title, detail: notice.detail,
                           action: notice.action.map { action in RowOffer(title: action.rawValue) { perform(action) } })
            case .feedsUnread:
                PaperEmpty(symbol: "checkmark.circle", title: "All Caught Up", detail: "No unread articles.")
            case .agents:
                PaperEmpty(symbol: "sparkles", title: "No Sessions", detail: "Start a new session from the header.")
            default:
                PaperEmpty(symbol: "folder", title: "Empty Folder", detail: supportsCapture ? "Write a note above." : nil)
            }
        }
    }

    private func perform(_ action: RecentNotice.Action) {
        switch action {
        case .privacySettings: FeedsSettings.openPrivacySettings()
        case .useHistory: model.siteScan.usesHistory = true
        case .addFeed: desk?.commands?.perform(.addFeed)
        }
    }

    /// Subscribe and Ignore, for a row of a site that Piper suggests.
    private func offers(for node: Node) -> [RowOffer] {
        guard let site = node.site, site.isSuggested, let feed = model.feeds.feed(site.feedID) else { return [] }
        return [
            RowOffer(title: "Subscribe") { paper.subscribe(toSuggested: feed.id) },
            RowOffer(title: "Ignore \(feed.title)") { paper.today.ignore(suggested: feed.id) }
        ]
    }

    private func row(for node: Node) -> some View {
        let selected = paper.selectedNode == node.id
        let item = paperItem(for: node)
        let feed = node.id.feedID.flatMap(model.feeds.feed)
        let isMutedFeed = feed?.mode == .off
        let hasFeedError = feed?.error?.isEmpty == false
        let offers = offers(for: node)
        // Unread of Today always shows Subscribe. A row that is on the desk says so in its place.
        let pinned = currentFolder == .today && item.map { marks?.isOpen($0) == true } != true ? offers.first : nil
        return PaperRow(item: item, selected: selected, actionsOnSelection: marks?.feedFocused == true,
                        hasActions: Self.hasHoverActions(node), pinned: pinned, offers: offers, time: trailingText(for: node), action: {
            composing = false
            window()?.makeFirstResponder(nil)
            paper.open(node)
        }) {
            mark(for: node)
        } content: {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: Metrics.rowTitleSpacing) {
                    PaperRowTitle(
                        text: Text(node.title),
                        bold: node.state == .unread || (node.isFolder && !isMutedFeed),
                        lines: node.isFolder ? 1 : 2
                    )
                    if node.isFolder {
                        Spacer(minLength: PaperRowMetrics.trailingGap)
                        if let count = node.badgeCount, count > 0 {
                            Text("\(count)")
                                .font(PiperTheme.paperUI(.body))
                                .foregroundStyle(PiperTheme.paperMuted)
                                .monospacedDigit()
                        }
                        Image(systemName: "chevron.right")
                            .font(.system(size: Metrics.chevronGlyph, weight: .semibold))
                            .foregroundStyle(PiperTheme.paperFaint)
                    }
                }
                if let subtitle = node.subtitle, !subtitle.isEmpty, (!node.isFolder || feed != nil) {
                    PaperRowMeta {
                        if hasFeedError {
                            Text(subtitle).foregroundStyle(PiperTheme.danger)
                        } else {
                            Text(subtitle)
                        }
                    }
                }
            }
        } actions: {
            if let subscribe = offers.first, let ignore = offers.last {
                offerActions(subscribe: pinned == nil ? subscribe : nil, ignore: ignore)
            } else {
                hoverActions(for: node)
            }
        }
        .contextMenu {
            if !offers.isEmpty {
                ForEach(offers, id: \.title) { offer in Button(offer.title, action: offer.run) }
                Divider()
            }
            contextMenu(for: node)
        }
    }

    @ViewBuilder private func offerActions(subscribe: RowOffer?, ignore: RowOffer) -> some View {
        RowAction(symbol: "eye.slash", title: ignore.title, action: ignore.run)
        if let subscribe { PillButton(title: subscribe.title, quiet: true, action: subscribe.run) }
    }

    private func paperItem(for node: Node) -> PaperItem? {
        guard case .file(let kind) = node.kind else { return nil }
        switch kind {
        case .article(let id): return .article(id)
        case .note(let id, _): return .note(id)
        case .session(let id): return UUID(uuidString: id).map(PaperItem.session)
        case .browser(let id): return .browser(id: id, initialURL: nil)
        case .page(let url): return paper.openPaper(ofPage: url)
        case .disk:
            guard case .disk(let root, let relative) = node.id,
                  model.library.isActive(root),
                  marks?.isOpenFile(relative) == true else { return nil }
            return .file
        }
    }

    private func trailingText(for node: Node) -> String {
        // The group of Recently Read gives the day.
        if node.isFolder || currentFolder == .feedsRecent { return "" }
        guard let date = node.date else { return "" }
        return RowTime.text(date)
    }

    @ViewBuilder private func mark(for node: Node) -> some View {
        switch node.kind {
        case .folder:
            if node.id == .feedsUnread {
                Image(systemName: "tray.full")
                    .font(.system(size: Metrics.symbolGlyph))
                    .foregroundStyle(PiperTheme.brand)
            } else if node.id == .feedsFavorites || node.id == .favorites {
                Image(systemName: "star")
                    .font(.system(size: Metrics.symbolGlyph))
                    .foregroundStyle(PiperTheme.star)
            } else if node.id == .feedsRecent {
                Image(systemName: "clock")
                    .font(.system(size: Metrics.symbolGlyph))
                    .foregroundStyle(PiperTheme.brand)
            } else if let feedID = node.id.feedID, let feed = model.feeds.feed(feedID) {
                SiteIcon(favicons: model.favicons, host: feed.host, title: feed.title)
                    .opacity(feed.mode == .off ? Metrics.mutedFeedOpacity : 1)
                    .overlay {
                        if feed.error?.isEmpty == false {
                            RoundedRectangle(cornerRadius: Metrics.feedErrorRingRadius, style: .continuous)
                                .strokeBorder(PiperTheme.danger, lineWidth: Metrics.feedErrorRingWidth)
                                .padding(-Metrics.feedErrorRingOutset)
                        }
                    }
            } else {
                FolderMark()
            }
        case .file(let kind):
            switch kind {
            case _ where node.site != nil:
                if let feed = node.site.flatMap({ model.feeds.feed($0.feedID) }) {
                    SiteIcon(favicons: model.favicons, host: feed.host, title: feed.title)
                }
            case .article:
                switch node.state ?? .unread {
                case .unread:
                    UnreadDot()
                case .read:
                    Circle()
                        .strokeBorder(Color(nsColor: PiperTheme.paperBarNS), lineWidth: PaperRowMetrics.markLine)
                        .frame(width: PaperRowMetrics.dotSize, height: PaperRowMetrics.dotSize)
                case .fav:
                    Image(systemName: "star.fill")
                        .font(.system(size: Metrics.starGlyph))
                        .foregroundStyle(PiperTheme.star)
                }
            case .note(let id, let hasURL):
                if hasURL, let host = model.notes.note(id: id)?.url.flatMap(URL.init(string:)).flatMap(Site.init)?.key {
                    SiteIcon(favicons: model.favicons, host: host, title: node.title)
                } else if hasURL {
                    Image(systemName: "link")
                        .font(.system(size: Metrics.symbolGlyph))
                        .foregroundStyle(PiperTheme.paperFaint)
                } else {
                    Image(systemName: "doc.text")
                        .font(.system(size: Metrics.symbolGlyph))
                        .foregroundStyle(PiperTheme.paperFaint)
                }
            case .disk:
                SheetMark()
            case .session:
                Image(systemName: "sparkles")
                    .font(.system(size: Metrics.symbolGlyph))
                    .foregroundStyle(node.state == .unread ? PiperTheme.brand : PiperTheme.paperFaint)
            case .browser, .page:
                Image(systemName: "globe")
                    .font(.system(size: Metrics.symbolGlyph))
                    .foregroundStyle(PiperTheme.paperMuted)
            }
        }
    }

    /// True when `hoverActions(for:)` draws at least one button for the row.
    static func hasHoverActions(_ node: Node) -> Bool {
        guard case .file(let kind) = node.kind else { return false }
        switch kind {
        case .article, .note, .disk: return true
        case .page: return node.site?.isSuggested == true
        case .session, .browser: return false
        }
    }

    @ViewBuilder private func hoverActions(for node: Node) -> some View {
        if case .file(let kind) = node.kind {
            switch kind {
            case .article(let id):
                // The row knows the state. The action reads the article only when it runs.
                let read = (node.state ?? .unread) != .unread
                let favorite = node.state == .fav
                RowAction(symbol: read ? "circle.fill" : "circle", title: read ? "Mark as Unread" : "Mark as Read") {
                    guard let article = model.feeds.article(id) else { return }
                    paper.today.toggleRead([.article(article, feed: model.feeds.feed(article.feedID))])
                }
                RowAction(
                    symbol: favorite ? "star.fill" : "star",
                    title: favorite ? "Remove Favorite" : "Favorite",
                    tint: favorite ? PiperTheme.star : PiperTheme.paperMuted
                ) {
                    guard let article = model.feeds.article(id) else { return }
                    paper.today.toggleFavorite([.article(article, feed: model.feeds.feed(article.feedID))])
                }
            case .note(let id, _):
                if let note = model.notes.note(id: id) {
                    RowAction(symbol: "arrow.turn.down.right", title: "Move") {
                        paper.selectedNode = node.id
                        paper.promptMoveTo()
                    }
                    RowAction(symbol: "paperplane", title: "Send to Agent") {
                        paper.today.ask(.note(note))
                    }
                    RowAction(symbol: "trash", title: "Delete") {
                        if let desk { desk.deleteNote(id: id) } else { paper.deleteNote(id: id) }
                    }
                }
            case .disk(let url):
                RowAction(symbol: "paperplane", title: "Send to Agent") {
                    model.agents.openDraft(text: url.path + "\n\n", folder: model.library.agentFolder)
                }
            case .session, .browser, .page:
                EmptyView()
            }
        }
    }

    @ViewBuilder private func contextMenu(for node: Node) -> some View {
        switch node.kind {
        case .folder:
            Button("Open") { paper.openFolder(node.id) }
            if node.id == .feedsUnread || node.id == .feeds {
                Button(Command.markAllAsRead.title) { paper.markAllRead(in: node.id) }
                    .disabled(paper.allUnreadCount == 0)
            } else if let feedID = node.id.feedID {
                Button(Command.markAllAsRead.title) { paper.markAllRead(in: node.id) }
                    .disabled((model.feeds.unreadCounts()[feedID] ?? 0) == 0)
                if let feed = model.feeds.subscription(feedID) {
                    Divider()
                    Button(feed.mode == .on ? "Hide in Today" : "Show in Today") {
                        paper.today.setFeedInToday(feed.mode != .on, feed: feedID)
                    }
                    Button("Rename…") { paper.promptRenameFeed(feedID) }
                    Button("Refresh Feed") { model.feeds.refresh(id: feedID) }
                    Divider()
                    if let home = feed.home.flatMap(URL.init(string:)) {
                        Button("Open Site in Browser") { NSWorkspace.shared.open(home) }
                    }
                    Button("Copy Feed Address") { model.messages.copy(feed.id) }
                    Divider()
                    Button("Unsubscribe", role: .destructive) { paper.unsubscribe(feed: feedID) }
                }
            }
            if node.id.isDisk, let url = paper.router.disk.url(for: node.id) {
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            }
        case .file(let kind):
            switch kind {
            case .article(let id):
                if let article = model.feeds.article(id) {
                    let feed = model.feeds.feed(article.feedID)
                    let todayItem = TodayItem.article(article, feed: feed)
                    Button(article.read ? "Mark as Unread" : "Mark as Read") {
                        paper.today.toggleRead([todayItem])
                    }
                    Button(article.isFavorite ? "Remove Favorite" : "Favorite") {
                        paper.today.toggleFavorite([todayItem])
                    }
                    if let feed, feed.mode == .on {
                        Button("Hide \(feed.title) in Today") {
                            paper.today.hideInToday(feed: feed.id)
                        }
                    }
                    Divider()
                    Button("Move…") {
                        paper.selectedNode = node.id
                        paper.promptMoveTo()
                    }
                    Button("Send to Agent") { paper.today.ask(todayItem) }
                    Divider()
                    Button("Open in Browser") { model.articleActions.openInBrowser(article) }
                    Button("Copy Link") { model.articleActions.copyLink(article) }
                }
            case .note(let id, _):
                if let note = model.notes.note(id: id) {
                    let todayItem = TodayItem.note(note)
                    Button("Open") { desk?.open(.note(id)) }
                    Button("Edit in New Window") { desk?.commands?.editNote(note) }
                    Divider()
                    Button("Move…") {
                        paper.selectedNode = node.id
                        paper.promptMoveTo()
                    }
                    Button("Send to Agent") { paper.today.ask(todayItem) }
                    Button("Copy") { paper.today.copy([todayItem]) }
                    Divider()
                    Button("Delete", role: .destructive) {
                        if let desk { desk.deleteNote(id: id) } else { paper.deleteNote(id: id) }
                    }
                }
            case .disk(let url):
                Button("Open") { paper.open(node) }
                Button("Move…") {
                    paper.selectedNode = node.id
                    paper.promptMoveTo()
                }
                Button("Send to Agent") {
                    model.agents.openDraft(text: url.path + "\n\n", folder: model.library.agentFolder)
                }
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                Divider()
                Button("Delete", role: .destructive) { paper.trashDiskFile(at: url) }
            case .session(let id):
                if let uuid = UUID(uuidString: id), let session = model.agents.runner.session(uuid) {
                    Button("Open") { desk?.open(.session(uuid)) }
                    Divider()
                    Button("Delete Session", role: .destructive) {
                        if model.selectedSession == uuid { model.selectedSession = nil }
                        model.agents.runner.delete(session)
                    }
                }
            case .browser(let id):
                Button("Open Browser") { desk?.open(.browser(id: id, initialURL: nil)) }
            case .page(let url):
                Button("Open") { paper.open(node) }
                Button("Open in Browser") { model.articleActions.openURL(url) }
                Button("Copy Link") { model.messages.copy(url.absoluteString) }
            }
        }
    }

    // MARK: - Keyboard

    private func keys(for nodes: [Node]) -> [PaperKey] {
        let ids = nodes.map(\.id)
        let selected = nodes.first { $0.id == paper.selectedNode }
        let selectedArticleID: String? = {
            if case .file(.article(let id)) = selected?.kind { return id }
            return nil
        }()
        let feeds = model.feeds
        return [
            PaperKey(key: .up, title: "move") {
                if let next = ids.step(from: paper.selectedNode, by: -1) { paper.selectedNode = next }
            },
            PaperKey(key: .down, title: "move") {
                if let next = ids.step(from: paper.selectedNode, by: 1) { paper.selectedNode = next }
            },
            PaperKey(key: .enter, title: "open", isOn: { selected != nil }) {
                if let selected { paper.open(selected) }
            },
            PaperKey(key: .right, title: "open folder", isOn: { selected?.isFolder == true }) {
                if let selected, selected.isFolder { paper.openFolder(selected.id) }
            },
            PaperKey(key: .left, title: "up", isOn: { !paper.isAtTabRoot }) {
                paper.goUp()
            },
            PaperKey(key: .escape, title: "back", isOn: { paper.selectedNode != nil || !paper.isAtTabRoot }) {
                if paper.selectedNode != nil {
                    paper.selectedNode = nil
                } else {
                    paper.goUp()
                }
            },
            PaperKey(key: .space, title: "next unread", isOn: { paper.showsFeedList }) {
                let start = nodes.firstIndex { $0.id == paper.selectedNode }.map { $0 + 1 } ?? 0
                if start < nodes.count, let next = nodes[start...].first(where: { $0.state == .unread }) {
                    paper.open(next)
                }
            },
            PaperKey(key: .delete, title: "delete", isOn: { selected?.id.noteID != nil }) {
                if let noteID = selected?.id.noteID {
                    if let desk { desk.deleteNote(id: noteID) } else { paper.deleteNote(id: noteID) }
                }
            },
            PaperKey(key: .delete, title: "unsubscribe", isOn: { selected?.id.feedID != nil }) {
                if let feedID = selected?.id.feedID {
                    paper.unsubscribe(feed: feedID)
                }
            },
            PaperKey(key: .delete, title: "move to trash", isOn: { selected.map(Self.isDiskFile) == true }) {
                guard let selected, let url = paper.router.disk.url(for: selected.id) else { return }
                let remaining = ids.filter { $0 != selected.id }
                let index = ids.firstIndex(of: selected.id) ?? 0
                paper.trashDiskFile(at: url)
                paper.selectedNode = remaining.indices.contains(index) ? remaining[index] : remaining.last
            },
            .moveTo(isOn: { selected.map(Self.canMove) == true }) {
                paper.promptMoveTo()
            }
        ] + PaperKey.articleKeys(actions: model.articleActions, toggleRead: { article in
            paper.today.toggleRead([.article(article, feed: feeds.feed(article.feedID))])
        }) { selectedArticleID.flatMap(feeds.article) }
    }

    /// True for a row of a file on disk.
    static func isDiskFile(_ node: Node) -> Bool {
        if case .file(.disk) = node.kind { return true }
        return false
    }

    /// True for a row that Move To can move: a note, an article, or a file on disk.
    static func canMove(_ node: Node) -> Bool {
        guard case .file(let kind) = node.kind else { return false }
        switch kind {
        case .note, .article, .disk: return true
        case .session, .browser, .page: return false
        }
    }
}

// MARK: - Helpers

/// The actions of a list of articles, on the header of the feed paper:
/// an error indicator, Refresh All Feeds, and Mark All as Read.
struct ArticleListActions: View {
    let feeds: FeedStore
    var error: String?
    let hasUnread: Bool
    var compact = false
    let markAllRead: () -> Void

    var body: some View {
        HStack(spacing: FolderPaperView.Metrics.actionSpacing) {
            if let error, !compact {
                Image(systemName: "exclamationmark.triangle")
                    .foregroundStyle(PiperTheme.warning)
                    .help(error)
            }
            if feeds.isRefreshing {
                ProgressView().controlSize(.small).frame(width: PaperRowMetrics.rowActionSize)
            } else if !compact {
                RowAction(symbol: "arrow.clockwise", title: "Refresh All Feeds") { feeds.refreshAll() }
            }
            RowAction(
                symbol: "envelope.open",
                title: Command.markAllAsRead.title + " · " + (Command.markAllAsRead.key?.name ?? ""),
                tint: hasUnread ? PiperTheme.brand : PiperTheme.paperFaint,
                action: markAllRead
            )
            .disabled(!hasUnread)
        }
        .font(PiperTheme.paperUI(.body, weight: .medium))
    }
}

/// Floating undo toast shown after deleting or marking items read.
struct UndoToast: View {
    let offer: UndoOffer
    let run: () -> Void

    var body: some View {
        HStack(spacing: FolderPaperView.Metrics.toastSpacing) {
            Text(offer.message).foregroundStyle(PiperTheme.paperInk)
            Button("Undo", action: run)
                .buttonStyle(.plain)
                .fontWeight(.semibold)
                .foregroundStyle(PiperTheme.brand)
                .help("Undo · ⌘Z")
        }
        .font(PiperTheme.paperUI(.body))
        .padding(.horizontal, FolderPaperView.Metrics.toastPadding)
        .frame(height: FolderPaperView.Metrics.barHeight)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(PiperTheme.paperRule, lineWidth: FolderPaperView.Metrics.ruleWidth))
        .shadow(color: PiperTheme.barShadow, radius: FolderPaperView.Metrics.barShadowRadius, y: FolderPaperView.Metrics.barShadowY)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Metrics

extension FolderPaperView {
    enum Metrics {
        static let titleMinimumScale: CGFloat = 0.7
        static let headerPadding = EdgeInsets(top: 24, leading: 28, bottom: 4, trailing: 20)
        static let summaryPadding = EdgeInsets(top: 0, leading: 28, bottom: 6, trailing: 28)
        static let headerSpacing: CGFloat = 10
        static let headerGap: CGFloat = 8
        /// The narrowest header row of each tier. See `FolderHeaderTier`.
        static let fullHeaderWidth: CGFloat = 460
        static let compactActionsHeaderWidth: CGFloat = 380
        static let iconAncestorsHeaderWidth: CGFloat = 300
        static let titleOnlyHeaderWidth: CGFloat = 160
        static let navSpacing: CGFloat = 2
        static let navGlyph: CGFloat = 12
        static let navButtonSize: CGFloat = 24
        static let disabledOpacity = 0.45
        static let crumbSpacing: CGFloat = 6
        static let crumbIconSize: CGFloat = 14
        static let moreGlyph: CGFloat = 16
        static let actionSpacing: CGFloat = 10
        static let rowTitleSpacing: CGFloat = 8
        static let chevronGlyph: CGFloat = 10
        static let symbolGlyph: CGFloat = 14
        static let starGlyph: CGFloat = 13
        static let mutedFeedOpacity = 0.52
        static let feedErrorRingRadius: CGFloat = 7
        static let feedErrorRingWidth: CGFloat = 1.5
        static let feedErrorRingOutset: CGFloat = 2.5
        static let composerHeight: CGFloat = 48
        static let composerPadding = EdgeInsets(top: 12, leading: 20, bottom: 4, trailing: 20)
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
        static let fieldInset: CGFloat = 14
        static let completionMargin: CGFloat = 14
        static let completionBottom: CGFloat = 4
        static let swatchPadding = EdgeInsets(top: 4, leading: 28, bottom: 4, trailing: 28)
        static let swatchSize: CGFloat = 22
        static let swatchBorder: CGFloat = 2
        static let swatchSpacing: CGFloat = 10
        static let swatchRing: CGFloat = 1
        static let selectedSwatchRing: CGFloat = 2
        static let barHeight: CGFloat = 44
        static let barBottom: CGFloat = 16
        static let barShadowRadius: CGFloat = 8
        static let barShadowY: CGFloat = 2
        static let toastSpacing: CGFloat = 12
        static let toastPadding: CGFloat = 16
        static let ruleWidth: CGFloat = 1
        static let motionDuration: Double = 0.2
    }
}

/// How much of its header a folder paper shows at the width of the header row.
enum FolderHeaderTier: Equatable {
    case full
    case compactActions
    case iconAncestors
    case titleOnly
    case bare

    /// A width of zero is a header that has not laid out yet. It shows the full header.
    init(width: CGFloat) {
        typealias Metrics = FolderPaperView.Metrics
        switch width {
        case ...0, Metrics.fullHeaderWidth...: self = .full
        case Metrics.compactActionsHeaderWidth...: self = .compactActions
        case Metrics.iconAncestorsHeaderWidth...: self = .iconAncestors
        case Metrics.titleOnlyHeaderWidth...: self = .titleOnly
        default: self = .bare
        }
    }
}
