import Agents
import AppKit
import Notes
import PiperCore
import SwiftUI

/// Owns the feed paper, the open reader papers, and the detached session panel.
///
/// `open(_:)` is the one way to open a paper. A model reaches it through
/// `AppModel.papers`, and a view through the `paperDesk` environment value.
/// The desk follows the open file
/// of `FileEditor`, so the "on the desk" mark and the file that the file
/// paper restores at launch name the file that shows.
///
/// A new reader paper opens to the right of the feed paper. Each next paper
/// moves down and to the right by `Metrics.cascade`. An item that
/// opens again brings its paper to the front. Only one file paper exists,
/// because the editor page is shared, so a second file replaces the first.
///
/// A paper that the reader moved or resized opens again in that frame, from
/// `PaperFrames`. The feed paper keeps its frame there too. After a change of
/// the displays, every paper moves back onto a screen.
@MainActor
final class PaperDesk {

    // MARK: - Properties

    let paper: FeedPaperModel
    let browsers = BrowserRegistry()
    let viewers = ViewerRegistry()
    private(set) var readers: [ReaderPaperController] = []
    private let model: AppModel
    private var feed: FeedPaperController?
    private var sessionPanel: SessionPanelController?
    /// The number of papers that opened, which picks the tilt of the next paper.
    private var opened = 0
    private var frames: PaperFrames
    private let defaults: UserDefaults
    private var restoredOpenPapers = false
    private var isRestoring = false
    private var isTerminating = false
    private weak var lastFocusedReader: ReaderPaperController?
    /// Runs the commands of the menus. `CommandRunner` sets it when the app makes the runner.
    weak var commands: CommandRunner?
    private lazy var hints = HintStrip(paper: paper)

    // MARK: - Initialization

    init(model: AppModel, defaults: UserDefaults = .standard) {
        self.model = model
        self.defaults = defaults
        frames = PaperFrames.restore(from: defaults)
        paper = FeedPaperModel(model: model, defaults: defaults)
        // The first scan opens the file that the file paper had open when Piper last quit.
        model.files.initialDocument = paper.state.selectedFile
        model.papers.handler = { [weak self] in self?.open($0) }
        model.files.documentChanged = { [weak self] in self?.fileChanged(to: $0) }
        model.files.showsFileSourceChanged = { [weak self] showsSource in
            self?.syncFileViewer(showsSource: showsSource)
            self?.saveOpenPapers()
        }
        paper.tidy = { [weak self] in self?.tidy() }
        paper.marks.identity = { [weak model] item in model.map { item.identity(in: $0) } ?? item }
        paper.marks.browserURL = { [weak self] id in
            self?.browsers.existingPage(for: .paper(id))?.currentURL
        }
        model.feeds.protectedArticleIDs = { [weak self] in self?.openArticleIDs() ?? [] }
        model.feeds.protectedSessionIDs = { [weak self] in self?.openSessionIDs() ?? [] }
        browsers.urlChanged = { [weak self] id, _ in
            if case .paper = id { self?.saveOpenPapers() }
        }
        viewers.changed = { [weak self] in self?.saveOpenPapers() }
        model.articleTabs.changed = { [weak self] in
            self?.syncArticleViewers()
            self?.saveOpenPapers()
        }
        model.sessionPresentationChanged = { [weak self] presentation in
            if presentation == .detached { self?.showSessionPanel() } else { self?.sessionPanel?.dismiss() }
        }
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                               object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.keepOnScreen() }
        }
    }

    // MARK: - API

    /// The window of the feed paper, once it exists.
    var feedWindow: NSWindow? { feed?.window }

    /// True while the feed paper or a reader paper is on the screen.
    var isVisible: Bool {
        feed?.window?.isVisible == true || readers.contains { $0.window?.isVisible == true }
    }

    /// Shows the feed paper, with the reader papers that are open.
    func show() {
        let firstShow = !restoredOpenPapers
        if feed == nil {
            let frame = Self.feedFrame(saved: frames.feedFrame, screens: NSScreen.screens.map(\.visibleFrame),
                                       main: NSScreen.main?.visibleFrame)
            let feed = FeedPaperController(model: model, paper: paper, desk: self, frame: frame)
            feed.focusChanged = { [weak self] in self?.feedFocusChanged() }
            feed.moved = { [weak self] frame in
                guard let self else { return }
                frames.setFeedFrame(frame)
                frames.save(to: defaults)
            }
            self.feed = feed
        }
        if firstShow {
            restoredOpenPapers = true
            let focused = restoreOpenPapers()
            if let focused {
                paper.marks.feedFocused = false
                feed?.window?.orderFront(nil)
                model.library.start()
                for reader in readers where reader !== focused {
                    reader.showRestored(focused: false)
                }
                lastFocusedReader = focused
                if case .session(let id) = focused.item {
                    model.selectedSession = id
                }
                focused.showRestored(focused: true)
                saveOpenPapers()
                return
            }
            for reader in readers {
                reader.showRestored(focused: false)
            }
            lastFocusedReader = nil
            feed?.show()
            saveOpenPapers()
            return
        }
        for reader in readers { reader.window?.orderFront(nil) }
        feed?.show()
    }

    /// Flushes the open reader papers to `defaults` and freezes further saves while windows tear down.
    func willTerminate() {
        if restoredOpenPapers, !isTerminating {
            saveOpenPapers()
        }
        isTerminating = true
    }

    /// Takes every paper off the screen. The papers stay open.
    func hide() {
        feed?.hide()
        for reader in readers { reader.window?.orderOut(nil) }
        updateHints()
    }

    /// Opens an item as a reader paper, or brings its open paper to the front.
    /// The paper of a link capture shows the target of the item. A session
    /// goes to the detached panel while the reader keeps the session card there.
    func open(_ item: PaperItem) {
        if case .session(let id) = item {
            model.selectedSession = id
            if model.sessionPresentation == .detached { return showSessionPanel() }
        }
        if feed?.window?.isVisible != true { show() }
        let identity = item.identity(in: model)
        if let open = readers.first(where: { $0.item.identity(in: model) == identity }) {
            open.focus()
            saveOpenPapers()
            return
        }
        let kind = Self.kind(of: item, model: model)
        let size = frames.lastSize(of: kind) ?? Self.size(of: kind)
        let screen = feed?.window?.screen ?? NSScreen.main
        let frame = Self.frame(of: identity, saved: frames, screens: NSScreen.screens.map(\.visibleFrame)) ??
            Self.frame(size: size, feed: feedPaperFrame,
                       screen: screen?.visibleFrame ?? NSRect(origin: .zero, size: size),
                       open: readers.map(\.targetPaperFrame))
        if case .article(let id) = item, let article = model.feeds.article(id) {
            if article.state == .unread {
                paper.marks.keptUnread.insert(id)
            }
            if let url = URL(string: article.url) {
                model.articleTabs.keep(for: id, url: url)
            }
        }
        if item == .file {
            paper.marks.openFile = model.files.selectedDocument
        }
        let reader = makeReader(item: item, frame: frame)
        readers.append(reader)
        paper.marks.open.insert(item)
        reader.focus()
        saveOpenPapers()
    }

    /// Puts each reader paper back in its place of the cascade, in the order the papers opened.
    func tidy() {
        let screen = (feed?.window?.screen ?? NSScreen.main)?.visibleFrame
        for (index, reader) in readers.enumerated() {
            guard let screen else { continue }
            let size = reader.paperFrame?.size ?? reader.targetPaperFrame.size
            reader.move(to: Self.frame(index: index, size: size, feed: feedPaperFrame, screen: screen))
        }
        saveOpenPapers()
    }

    /// The reader page of the paper with the keyboard focus, while its Reader tab shows.
    var focusedReaderPage: WebPageBridge? {
        guard let window = PaperWindow.focusedWindow else { return nil }
        if window === feed?.window { return feed?.readerPage }
        return readers.first { $0.window === window }?.readerPage
    }

    /// The live browser page of the paper with the keyboard focus, if it is a browser
    /// paper or an article showing its Web tab.
    var focusedBrowserPage: BrowserPage? {
        guard let window = PaperWindow.focusedWindow,
              let reader = readers.first(where: { $0.window === window }) else { return nil }
        return browserPage(for: reader.item)
    }

    /// The live browser page currently active for `item`, if any.
    func browserPage(for item: PaperItem) -> BrowserPage? {
        switch item {
        case .browser(let id, _):
            return browsers.existingPage(for: .paper(id))
        case .article(let id):
            if viewers.selection(for: item) == .reader { return nil }
            if viewers.selection(for: item) == .web { return browsers.existingPage(for: .article(id)) }
            guard let article = model.feeds.article(id),
                  let url = URL(string: article.url),
                  model.articleTabs.tab(for: id, url: url) == .web else { return nil }
            return browsers.existingPage(for: .article(id))
        case .note(let id):
            guard let note = model.notes.note(id: id), note.isLink else { return nil }
            guard viewers.viewer(for: item, kind: .note(id: id, hasURL: true)) == .web else { return nil }
            return browsers.existingPage(for: .note(id))
        default:
            return nil
        }
    }

    /// Opens a new browser paper, optionally loading `url`.
    func openBrowser(url: URL? = nil) {
        open(.browser(id: UUID(), initialURL: url))
    }

    /// Closes the open reader paper for `item`, if any.
    func close(_ item: PaperItem) {
        let identity = item.identity(in: model)
        guard let open = readers.first(where: { $0.item.identity(in: model) == identity }) else { return }
        open.window?.performClose(nil)
    }

    /// Deletes note `id` with Undo and closes any open reader paper or standalone editor window for it.
    func deleteNote(id: String) {
        guard model.notes.note(id: id) != nil else { return }
        paper.deleteNote(id: id)
        commands?.closeNoteEditor(id: id)
        close(.note(id))
    }

    /// Keeps the open file of `FileEditor` for the "on the desk" mark and for the next launch.
    private func fileChanged(to path: String?) {
        paper.state.selectedFile = path
        paper.marks.openFile = path
        saveOpenPapers()
    }

    /// Puts the cursor in the capture field of Today.
    func newCapture() {
        show()
        paper.newCapture()
    }

    /// Opens the session card of the focused reader paper, or collapses it.
    /// With no reader paper focused, the newest one comes to the front with
    /// its card open. With no reader paper open, or with a detached card,
    /// the detached panel comes to the front.
    func toggleSessionCard() {
        if model.sessionPresentation == .detached { return showSessionPanel() }
        if let reader = readers.first(where: { $0.window?.isKeyWindow == true }) {
            model.sessionPresentation = model.sessionPresentation == .card ? .pill : .card
            reader.showsSessionCard(true)
            return
        }
        guard let reader = readers.last else { return showSessionPanel() }
        if feed?.window?.isVisible != true { show() }
        reader.focus()
        model.sessionPresentation = .card
    }

    /// Shows the detached session panel and gives it the keyboard.
    func showSessionPanel() {
        if sessionPanel == nil { sessionPanel = SessionPanelController(model: model, desk: self) }
        sessionPanel?.present()
    }

    /// Gives the keyboard focus to the next paper: the feed paper, then the
    /// reader papers in the order they opened.
    func cycle() {
        let windows = ([feed?.window] + readers.map(\.window)).compactMap { $0 }.filter(\.isVisible)
        guard !windows.isEmpty else { return show() }
        let current = windows.firstIndex { $0 === PaperWindow.focusedWindow } ?? -1
        windows[(current + 1) % windows.count].makeKeyAndOrderFront(nil)
        QA.activate()
    }

    /// Closes a sheet on the feed paper, so that a modal alert can appear.
    func dismissAttachedSheet() {
        guard let window = feed?.window, let sheet = window.attachedSheet else { return }
        window.endSheet(sheet)
        sheet.orderOut(nil)
    }

    // MARK: - Placement

    /// The frame of the feed paper: its saved frame moved onto a screen, or
    /// else its default size at the left of the main screen.
    nonisolated static func feedFrame(saved: NSRect?, screens: [NSRect], main: NSRect?) -> NSRect {
        let size = FeedPaperController.paperSize
        if let saved { return PaperPlacement.clamp(saved, to: screens, minimum: FeedPaperController.minimumPaperSize) }
        guard let main else { return NSRect(origin: .zero, size: size) }
        return NSRect(x: main.minX + Metrics.screenInset * 2, y: main.midY - size.height / 2,
                      width: size.width, height: size.height)
    }

    /// The frame of a new reader paper, on the screen coordinates of AppKit.
    ///
    /// The paper opens `gap` to the right of the feed paper, with its top at
    /// the top of the feed paper. Each paper that is already open moves the
    /// new paper by `cascade` to the right and down. After `cascadeSteps`
    /// papers, the cascade starts again. The paper stays `screenInset` inside the screen,
    /// and it shrinks to fit a small screen.
    nonisolated static func frame(index: Int, size: NSSize, feed: NSRect?, screen: NSRect) -> NSRect {
        let inset = Metrics.screenInset
        let step = CGFloat(index % Metrics.cascadeSteps) * Metrics.cascade
        let width = min(size.width, screen.width - 2 * inset)
        let height = min(size.height, screen.height - 2 * inset)
        let left = feed.map { $0.maxX + Metrics.gap } ?? screen.midX - width / 2
        let top = feed?.maxY ?? screen.maxY - inset
        var x = min(left + step, screen.maxX - inset - width)
        x = max(x, screen.minX + inset)
        var y = min(top - step, screen.maxY - inset) - height
        y = max(y, screen.minY + inset)
        return NSRect(x: x, y: y, width: width, height: height)
    }

    /// The frame of a new reader paper in the first free place of the cascade.
    ///
    /// A place is free when no open paper has its top left corner there. When
    /// every place is taken, the paper takes the place after the open papers.
    nonisolated static func frame(size: NSSize, feed: NSRect?, screen: NSRect, open: [NSRect]) -> NSRect {
        for index in 0..<Metrics.cascadeSteps {
            let frame = frame(index: index, size: size, feed: feed, screen: screen)
            if !open.contains(where: { $0.minX == frame.minX && $0.maxY == frame.maxY }) { return frame }
        }
        return frame(index: open.count, size: size, feed: feed, screen: screen)
    }

    /// The saved frame of the paper of an item, moved onto a screen, or nil
    /// when the paper has no saved frame. A paper without one takes a place in the cascade.
    nonisolated static func frame(of item: PaperItem, saved: PaperFrames, screens: [NSRect]) -> NSRect? {
        guard let frame = saved.frame(of: item) else { return nil }
        return PaperPlacement.clamp(frame, to: screens, minimum: ReaderPaperController.Metrics.minimumSize)
    }

    /// The kind of a new paper for an item, which sets its size. An article and
    /// a file take the size of the Write paper. A short note and a session take less.
    static func kind(of item: PaperItem, model: AppModel) -> PaperKind {
        switch item {
        case .note(let id):
            return model.notes.note(id: id)?.isLink == true ? .reader : .note
        case .article, .file: return .reader
        case .session, .newSession: return .session
        case .browser: return .browser
        }
    }

    /// The size of a new paper of a kind, before the reader resizes one.
    nonisolated static func size(of kind: PaperKind) -> NSSize {
        switch kind {
        case .reader: return Metrics.readerSize
        case .note: return Metrics.noteSize
        case .session: return Metrics.sessionSize
        case .browser: return Metrics.browserSize
        }
    }

    /// Moves every paper back onto a screen, after a change of the displays.
    private func keepOnScreen() {
        (feed?.window as? PaperWindow)?.keepOnScreen()
        for reader in readers { (reader.window as? PaperWindow)?.keepOnScreen() }
    }

    /// Shows the strip of keys while a paper has the focus. A paper that
    /// loses the focus to another paper hands it over at once, so the strip
    /// waits for the next turn of the run loop.
    private func updateHints() {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            hints.update(on: (PaperWindow.focusedWindow ?? feed?.window)?.screen)
        }
    }

    /// The frame of the paper of the feed paper, without its column of tabs.
    private var feedPaperFrame: NSRect? {
        guard let window = feed?.window as? PaperWindow, window.isVisible else { return nil }
        return bodyFrame(ofFeedWindow: window)
    }

    private func bodyFrame(ofFeedWindow window: PaperWindow) -> NSRect {
        var frame = window.paperFrame
        frame.origin.x += PaperTabs.Metrics.tabVisible
        frame.size.width -= PaperTabs.Metrics.tabVisible
        return frame
    }

    /// What the session card takes as context for an item.
    private func actionTarget(for item: PaperItem) -> SkillTarget {
        switch item {
        case .note(let id):
            return .note(id)
        case .article(let id):
            return .article(id)
        case .file:
            guard let document = model.files.currentDocument else { return .folder }
            return .page(model.library.vault.root.appendingPathComponent(document.relativePath).path)
        case .session, .newSession, .browser:
            return .folder
        }
    }

    // MARK: - Open Paper Persistence

    private func makeReader(item: PaperItem, frame: NSRect) -> ReaderPaperController {
        let tilts = Metrics.tilts
        let reader = ReaderPaperController(item: item, model: model, desk: self, frame: frame,
                                           tilt: tilts[opened % tilts.count])
        opened += 1
        reader.delegate = self
        reader.tidy = { [weak self] in self?.tidy() }
        reader.focusChanged = { [weak self] reader, focused in
            guard let self else { return }
            if focused {
                lastFocusedReader = reader
                if let feedWindow = feed?.window as? PaperWindow,
                   feedWindow.isFocused, NSApp.keyWindow !== feedWindow {
                    feedWindow.resignKey()
                }
                paper.marks.feedFocused = false
                paper.marks.focusedPaper = reader.item
                model.actionTarget = actionTarget(for: reader.item)
                for other in readers {
                    if other !== reader { other.clearInactiveFocus() }
                    other.showsSessionCard(other === reader)
                }
                saveOpenPapers()
            } else if paper.marks.focusedPaper == reader.item {
                paper.marks.focusedPaper = nil
            }
            updateHints()
        }
        return reader
    }

    private func feedFocusChanged() {
        if (feed?.window as? PaperWindow)?.isFocused == true || paper.marks.feedFocused {
            lastFocusedReader = nil
            paper.marks.focusedPaper = nil
            for reader in readers {
                reader.clearInactiveFocus()
                reader.showsSessionCard(false)
            }
            saveOpenPapers()
        }
        updateHints()
    }

    private func openArticleIDs() -> Set<String> {
        guard restoredOpenPapers, !isRestoring else {
            return OpenPapers.restore(from: defaults).articleIDs
        }
        return Set(readers.compactMap { reader in
            if case .article(let id) = reader.item { return id }
            return nil
        })
    }

    private func openSessionIDs() -> Set<String> {
        guard restoredOpenPapers, !isRestoring else {
            return OpenPapers.restore(from: defaults).sessionIDs
        }
        return Set(readers.compactMap { reader in
            if case .session(let id) = reader.item { return id.uuidString }
            return nil
        })
    }

    private func syncArticleViewers() {
        for reader in readers {
            guard case .article(let id) = reader.item,
                  let article = model.feeds.article(id),
                  let url = URL(string: article.url),
                  viewers.selection(for: reader.item) != nil else { continue }
            let viewer: ViewerID = model.articleTabs.tab(for: id, url: url) == .web ? .web : .reader
            viewers.select(viewer, for: reader.item)
        }
    }

    private func syncFileViewer(showsSource: Bool) {
        guard readers.contains(where: { $0.item == .file }),
              let kind = PaperItem.file.fileKind(in: model) else { return }
        let available = viewers.availableViewers(for: kind)
        let target: ViewerID = (showsSource && available.contains(.source))
            ? .source
            : viewers.defaultViewer(for: kind)
        viewers.select(target, for: .file)
    }

    private func saveOpenPapers() {
        guard restoredOpenPapers, !isRestoring, !isTerminating else { return }
        let entries = readers.map { reader in
            OpenPapers.Entry(
                item: serializedItem(for: reader.item),
                frame: NSStringFromRect(reader.targetPaperFrame),
                viewer: savedViewer(for: reader.item),
                keptUnread: isKeptUnread(reader.item)
            )
        }
        let focusedIndex = lastFocusedReader.flatMap { focused in
            readers.firstIndex { $0 === focused }
        }
        OpenPapers(entries: entries, focusedIndex: focusedIndex).save(to: defaults)
    }

    private func serializedItem(for item: PaperItem) -> OpenPapers.Item {
        switch item {
        case .note(let id):
            return .note(id)
        case .article(let id):
            return .article(id)
        case .file:
            return .file(path: model.files.selectedDocument ?? paper.marks.openFile ?? paper.state.selectedFile)
        case .session(let id):
            return .session(id)
        case .newSession(let folder):
            return .newSession(folder)
        case .browser(let id, let initialURL):
            let url = browsers.existingPage(for: .paper(id))?.currentURL ?? initialURL
            return .browser(id: id, url: url)
        }
    }

    private func savedViewer(for item: PaperItem) -> ViewerID? {
        switch item {
        case .article(let id):
            if let selected = viewers.selection(for: item),
               selected == .reader || selected == .web {
                return selected
            }
            guard let article = model.feeds.article(id), let url = URL(string: article.url) else { return nil }
            return model.articleTabs.tab(for: id, url: url) == .web ? .web : .reader
        case .note(let id):
            let hasURL = model.notes.note(id: id)?.isLink == true
            let available = viewers.availableViewers(for: .note(id: id, hasURL: hasURL))
            if let selected = viewers.selection(for: item), available.contains(selected) {
                return selected
            }
            return hasURL ? .reader : .editor
        case .file:
            if let kind = item.fileKind(in: model) {
                let available = viewers.availableViewers(for: kind)
                if let selected = viewers.selection(for: .file), available.contains(selected) {
                    return selected
                }
                if model.files.showsFileSource, available.contains(.source) {
                    return .source
                }
                return viewers.defaultViewer(for: kind)
            }
            return model.files.showsFileSource ? .source : .reader
        case .session, .newSession, .browser:
            return nil
        }
    }

    private func isKeptUnread(_ item: PaperItem) -> Bool {
        guard case .article(let id) = item else { return false }
        return paper.marks.keptUnread.contains(id)
    }

    private func restoreOpenPapers() -> ReaderPaperController? {
        let saved = OpenPapers.restore(from: defaults)
        guard !saved.entries.isEmpty else { return nil }
        isRestoring = true
        defer { isRestoring = false }

        let screens = NSScreen.screens.map(\.visibleFrame)
        let screen = (feed?.window?.screen ?? NSScreen.main)?.visibleFrame
        let feedBody = (feed?.window as? PaperWindow).map(bodyFrame(ofFeedWindow:))
        var seen: Set<PaperItem> = []
        var focusedReader: ReaderPaperController?

        for (index, entry) in saved.entries.enumerated() {
            guard let paperItem = resolveRestoredItem(entry.item) else { continue }
            let identity = paperItem.identity(in: model)
            guard seen.insert(identity).inserted else { continue }

            restoreViewer(entry.viewer, for: paperItem)

            let kind = Self.kind(of: paperItem, model: model)
            let size = frames.lastSize(of: kind) ?? Self.size(of: kind)
            let frame: NSRect
            if let savedFrame = entry.frame.map(NSRectFromString),
               savedFrame.width > 0, savedFrame.height > 0 {
                frame = PaperPlacement.clamp(savedFrame, to: screens, minimum: ReaderPaperController.Metrics.minimumSize)
            } else if let remembered = Self.frame(of: identity, saved: frames, screens: screens) {
                frame = remembered
            } else {
                frame = Self.frame(size: size, feed: feedBody,
                                   screen: screen ?? NSRect(origin: .zero, size: size),
                                   open: readers.map(\.targetPaperFrame))
            }

            let reader = makeReader(item: paperItem, frame: frame)
            readers.append(reader)
            paper.marks.open.insert(paperItem)
            if case .article(let id) = paperItem, entry.keptUnread {
                paper.marks.keptUnread.insert(id)
            }
            if paperItem == .file {
                paper.marks.openFile = model.files.selectedDocument
            }
            if saved.focusedIndex == index {
                focusedReader = reader
            }
        }
        return focusedReader
    }

    private func resolveRestoredItem(_ item: OpenPapers.Item) -> PaperItem? {
        switch item {
        case .note(let id):
            return model.notes.note(id: id) != nil ? .note(id) : nil
        case .article(let id):
            return model.feeds.article(id) != nil ? .article(id) : nil
        case .file(let savedPath):
            guard let path = savedPath ?? paper.state.selectedFile,
                  model.files.restoreFile(path) else { return nil }
            return .file
        case .session(let id):
            return model.agents.runner.session(id) != nil ? .session(id) : nil
        case .newSession(let folder):
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: folder, isDirectory: &isDirectory),
                  isDirectory.boolValue else { return nil }
            return .newSession(folder)
        case .browser(let id, let url):
            let cleanURL = url.flatMap { BrowserAddress.isAllowed($0) ? $0 : nil }
            return .browser(id: id, initialURL: cleanURL)
        }
    }

    private func restoreViewer(_ viewer: ViewerID?, for item: PaperItem) {
        switch item {
        case .article(let id):
            if let viewer, viewer == .reader || viewer == .web {
                viewers.select(viewer, for: item)
                model.articleTabs.restore(viewer == .web ? .web : .reader, for: id)
            } else if let article = model.feeds.article(id), let url = URL(string: article.url) {
                model.articleTabs.keep(for: id, url: url)
            }
        case .note(let id):
            guard let viewer else { return }
            let hasURL = model.notes.note(id: id)?.isLink == true
            if viewers.availableViewers(for: .note(id: id, hasURL: hasURL)).contains(viewer) {
                viewers.select(viewer, for: item)
            }
        case .file:
            guard let viewer else { return }
            model.files.showsFileSource = (viewer == .source)
            if let kind = item.fileKind(in: model),
               viewers.availableViewers(for: kind).contains(viewer) {
                viewers.select(viewer, for: .file)
            }
        case .session, .newSession, .browser:
            break
        }
    }
}

// MARK: - ReaderPaperControllerDelegate

extension PaperDesk {
    enum Metrics {
        static let readerSize = NSSize(width: 712, height: 860)
        static let noteSize = NSSize(width: 440, height: 420)
        static let sessionSize = NSSize(width: 480, height: 680)
        static let browserSize = NSSize(width: 960, height: 760)
        /// The tilts of the reader papers without the keyboard focus, in degrees, in the order the papers open.
        static let tilts: [CGFloat] = [-0.5, 0.45, -0.3, 0.6]
        /// The space between the feed paper and the first reader paper.
        static let gap: CGFloat = 24
        /// The offset of each next reader paper, to the right and down.
        static let cascade: CGFloat = 24
        /// The number of places in the cascade before it starts again.
        static let cascadeSteps = 6
        /// The space that a paper keeps from the edges of the screen.
        static let screenInset: CGFloat = 24
    }
}

extension PaperDesk: ReaderPaperControllerDelegate {

    func readerPaperWillClose(_ controller: ReaderPaperController) {
        let wasFocused = (lastFocusedReader === controller)
        readers.removeAll { $0 === controller }
        if readers.isEmpty {
            lastFocusedReader = nil
        } else if wasFocused {
            lastFocusedReader = readers.last
        }
        if paper.marks.focusedPaper == controller.item { paper.marks.focusedPaper = nil }
        updateHints()
        paper.marks.open.remove(controller.item)
        if case .article(let id) = controller.item {
            paper.marks.keptUnread.remove(id)
            model.articleTabs.forget(id)
        }
        paper.marks.flash = DeskMarks.Flash(item: controller.item)
        // The editor page stays, so the last edit of the file still saves.
        if controller.item == .file { Task { await model.files.flushEditor() } }
        viewers.clear(for: controller.item)
        releaseBrowser(for: controller.item)
        saveOpenPapers()
        guard feed?.window?.isVisible == true else { return }
        (readers.last?.window ?? feed?.window)?.makeKeyAndOrderFront(nil)
    }

    func readerPaper(_ controller: ReaderPaperController, didStart session: UUID) {
        releaseBrowser(for: controller.item)
        model.selectedSession = session
        paper.marks.open.remove(controller.item)
        paper.marks.open.insert(.session(session))
        controller.replace(with: .session(session))
        if lastFocusedReader === controller, paper.marks.focusedPaper != nil {
            paper.marks.focusedPaper = .session(session)
        }
        saveOpenPapers()
    }

    func readerPaperDidMove(_ controller: ReaderPaperController) {
        guard let frame = controller.paperFrame else { return }
        frames.set(frame, of: controller.item.identity(in: model), kind: Self.kind(of: controller.item, model: model))
        frames.save(to: defaults)
        saveOpenPapers()
    }

    private func releaseBrowser(for item: PaperItem) {
        switch item {
        case .browser(let id, _): browsers.release(.paper(id))
        case .article(let id): browsers.release(.article(id))
        case .note(let id): browsers.release(.note(id))
        default: break
        }
    }
}

// MARK: - Equatable

/// One desk equals only itself, so the environment value of the desk changes no view.
extension PaperDesk: Equatable {
    nonisolated static func == (lhs: PaperDesk, rhs: PaperDesk) -> Bool {
        lhs === rhs
    }
}

extension EnvironmentValues {
    /// The desk, for the views of the papers that open a paper.
    @Entry var paperDesk: PaperDesk? = nil
}
