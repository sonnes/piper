import AppKit
import Feeds
import SwiftUI

/// What a reader paper reports to the desk.
@MainActor
protocol ReaderPaperControllerDelegate: AnyObject {
    func readerPaperWillClose(_ controller: ReaderPaperController)
    /// The first message of a new session started the session.
    func readerPaper(_ controller: ReaderPaperController, didStart session: UUID)
    /// The paper moved or changed its size.
    func readerPaperDidMove(_ controller: ReaderPaperController)
}

/// Owns one reader paper: a frameless window with round corners for one item.
///
/// The paper with the keyboard focus lies straight and has the deep shadow.
/// Another paper tilts by less than one degree, and its content fades. The
/// session card floats over the bottom right corner of the paper while the
/// paper has the keyboard focus.
@MainActor
final class ReaderPaperController: NSWindowController, NSWindowDelegate {

    // MARK: - Properties

    weak var delegate: ReaderPaperControllerDelegate?
    /// Puts the reader papers back in their cascade, after T. `PaperDesk` sets it.
    var tidy: () -> Void = {}
    /// Called when the paper takes the keyboard focus or loses it.
    var focusChanged: (ReaderPaperController, Bool) -> Void = { _, _ in }
    private(set) var item: PaperItem
    private(set) var targetPaperFrame: NSRect
    private let model: AppModel
    private weak var desk: PaperDesk?
    /// The reader page of the paper, while its Reader tab shows.
    var readerPage: WebPageBridge? {
        guard let page = attachedPage, page.view?.window === window else { return nil }
        return page
    }
    private weak var attachedPage: WebPageBridge? {
        didSet { desk?.paper.marks.keysRevision += 1 }
    }
    private let viewController: ReaderPaperViewController
    private var shown = false
    private var closing = false
    private var moving = false
    private var risingTarget: NSRect?

    private var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    // MARK: - Initialization

    /// Makes a paper with `frame` as the frame of its paper. `tilt` is the
    /// angle in degrees while the paper has no focus.
    init(item: PaperItem, model: AppModel, desk: PaperDesk, frame: NSRect, tilt: CGFloat) {
        self.item = item
        self.targetPaperFrame = frame
        self.model = model
        self.desk = desk
        viewController = ReaderPaperViewController(tilt: tilt)
        let window = PaperWindow(paperSize: frame.size, minimumPaperSize: Metrics.minimumSize)
        window.title = "Paper"
        super.init(window: window)
        window.delegate = self
        window.keys = { [weak self] in self?.keys ?? [] }
        window.contentViewController = viewController
        window.setPaperFrame(frame, display: false)
        window.focusChanged = { [weak self, weak viewController] focused in
            viewController?.setFocused(focused)
            guard let self else { return }
            self.focusChanged(self, focused)
        }
        refresh()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    // MARK: - API

    /// The frame of the paper, without the margin of its shadow.
    var paperFrame: NSRect? { (window as? PaperWindow)?.paperFrame }

    /// Shows the paper and gives it the keyboard. The first time, the paper
    /// fades in and rises into its place.
    func focus() {
        guard let window = window as? PaperWindow else { return }
        if !shown {
            shown = true
            if !reduceMotion {
                let target = window.frame
                risingTarget = target
                window.alphaValue = 0
                window.setFrameOrigin(NSPoint(x: target.minX, y: target.minY - Metrics.rise))
                window.makeKeyAndOrderFront(nil)
                if !window.isFocused {
                    viewController.setFocused(true)
                    focusChanged(self, true)
                }
                NSAnimationContext.runAnimationGroup({ context in
                    context.duration = PaperWindow.Metrics.fade
                    context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                    window.animator().alphaValue = 1
                    window.animator().setFrame(target, display: true)
                }, completionHandler: { [weak self] in
                    MainActor.assumeIsolated { self?.risingTarget = nil }
                })
                QA.activate()
                return
            }
        }
        window.makeKeyAndOrderFront(nil)
        if !window.isFocused {
            viewController.setFocused(true)
            focusChanged(self, true)
        }
        QA.activate()
    }

    /// Shows a restored paper at `targetPaperFrame` with no rise animation.
    func showRestored(focused: Bool) {
        guard let window = window as? PaperWindow else { return }
        risingTarget = nil
        shown = true
        window.alphaValue = 1
        if window.paperFrame != targetPaperFrame {
            window.setPaperFrame(targetPaperFrame, display: false)
        }
        if focused {
            window.makeKeyAndOrderFront(nil)
            if !window.isFocused {
                viewController.setFocused(true)
                focusChanged(self, true)
            }
            QA.activate()
        } else {
            viewController.setFocused(false)
            window.orderFront(nil)
        }
    }

    /// Clears focus appearance when another paper takes focus while the app is inactive.
    func clearInactiveFocus() {
        if let paper = window as? PaperWindow, paper.isFocused, NSApp.keyWindow !== paper {
            paper.resignKey()
        } else {
            viewController.setFocused(false)
        }
    }

    /// Moves the paper to a place, as Tidy does.
    func move(to frame: NSRect) {
        risingTarget = nil
        targetPaperFrame = frame
        moving = true
        (window as? PaperWindow)?.setPaperFrame(frame, display: true, animate: !reduceMotion)
        moving = false
        if shown, !closing {
            delegate?.readerPaperDidMove(self)
        }
    }

    /// Shows another item in the same paper.
    func replace(with item: PaperItem) {
        self.item = item
        refresh()
    }

    /// Shows or hides the session card, which floats only over the paper with the keyboard focus.
    func showsSessionCard(_ shown: Bool) {
        let sessions: Bool
        switch item {
        case .session, .newSession: sessions = true
        default: sessions = false
        }
        viewController.setOverlay(shown && !sessions ? AnyView(SessionOverlay(model: model)) : AnyView(EmptyView()))
        viewController.layout.pillPresented = shown && !sessions && model.sessionPresentation == .pill
    }

    // MARK: - Keyboard

    /// The keys of the paper. The arrows and Page Up and Page Down scroll the
    /// Reader tab, or the scroll view of a paper without a reader page.
    /// An article takes K and B as its row on the list does. While the reader
    /// page has the focus, the page reads its own keys and sends back the
    /// letters that it does not use.
    var keys: [PaperKey] {
        let reader = { [weak self] in self?.readerPage }
        let page = { reader() != nil }
        let step = ArticleReader.Metrics.arrowScrollStep
        let scrollView = { [weak self] in self?.window?.contentView.flatMap(PaperScroll.scrollView(in:)) }
        let native = { reader() == nil && scrollView() != nil }
        let reduceMotion = reduceMotion
        return [
            PaperKey(key: .up, title: "scroll", isOn: page) { reader()?.call("scroll", -step) },
            PaperKey(key: .down, title: "scroll", isOn: page) { reader()?.call("scroll", step) },
            PaperKey(key: .pageUp, title: "page up", isOn: page) { reader()?.call("page", -1) },
            PaperKey(key: .pageDown, title: "page down", isOn: page) { reader()?.call("page", 1) },
            PaperKey(key: .up, title: "scroll", isOn: native) { scrollView().map { PaperScroll.scroll($0, by: -step, animate: !reduceMotion) } },
            PaperKey(key: .down, title: "scroll", isOn: native) { scrollView().map { PaperScroll.scroll($0, by: step, animate: !reduceMotion) } },
            PaperKey(key: .pageUp, title: "page up", isOn: native) { scrollView().map { PaperScroll.page($0, by: -1, animate: !reduceMotion) } },
            PaperKey(key: .pageDown, title: "page down", isOn: native) { scrollView().map { PaperScroll.page($0, by: 1, animate: !reduceMotion) } }
        ] + PaperKey.articleKeys(actions: model.articleActions, toggleRead: { [weak self] in self?.toggleRead($0) }) { [weak self] in
            self?.article
        } + [
            .moveTo(isOn: { [weak self] in self?.canMove == true }) { [weak self] in self?.desk?.commands?.perform(.moveTo) },
            PaperKey(key: .escape, title: "put back") { [weak self] in
                guard let self else { return }
                if let browser = desk?.browserPage(for: item), browser.isEditingAddress {
                    browser.cancelEditingAddress()
                    return
                }
                window?.performClose(nil)
            },
            .tidy { [weak self] in self?.tidy() }
        ]
    }

    private var article: Article? {
        guard case .article(let id) = item else { return nil }
        return model.feeds.article(id)
    }

    /// True for a paper whose item Move To can move: a note, an article, or the open file.
    private var canMove: Bool {
        switch item {
        case .note, .article, .file: return true
        default: return false
        }
    }

    /// Marks the article read or unread, with the Undo of Today.
    private func toggleRead(_ article: Article) {
        let item = TodayItem.article(article, feed: model.feeds.feed(article.feedID))
        if let today = desk?.paper.today {
            today.toggleRead([item])
        } else {
            model.articleActions.setRead(!article.read, ids: [article.id], undoable: true)
        }
    }

    // MARK: - NSWindowDelegate

    /// The paper fades out before it closes.
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard !closing, !reduceMotion else { return true }
        closing = true
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = PaperWindow.Metrics.fade
            sender.animator().alphaValue = 0
        }, completionHandler: { sender.close() })
        return false
    }

    /// Edit > Undo on a paper goes to the undo stack of the app. A text view
    /// with its own undo manager handles Undo before the window does. The file
    /// paper keeps the undo manager of its window, because WebKit can record
    /// the edits of the editor page there.
    func windowWillReturnUndoManager(_ window: NSWindow) -> UndoManager? {
        if case .browser = item { return nil }
        return item == .file ? nil : model.undoManager
    }

    func windowDidMove(_ notification: Notification) { frameChanged() }
    func windowDidResize(_ notification: Notification) { frameChanged() }
    func windowDidEndLiveResize(_ notification: Notification) { frameChanged() }

    /// Reports a new frame once the paper is in its place. The rise of a new
    /// paper and its fade on close do not count.
    private func frameChanged() {
        guard shown, !closing, !moving, window?.inLiveResize != true else { return }
        if let risingTarget, let frame = window?.frame,
           frame.origin.x == risingTarget.origin.x,
           frame.size == risingTarget.size,
           frame.origin.y >= risingTarget.origin.y - Metrics.rise - 1,
           frame.origin.y <= risingTarget.origin.y + 1 {
            return
        }
        risingTarget = nil
        if let paperFrame { targetPaperFrame = paperFrame }
        delegate?.readerPaperDidMove(self)
    }

    func windowWillClose(_ notification: Notification) {
        delegate?.readerPaperWillClose(self)
    }

    // MARK: - Private

    private func refresh() {
        viewController.setContent(ReaderPaper(
            model: model, item: item,
            started: { [weak self] session in
                guard let self else { return }
                delegate?.readerPaper(self, didStart: session.id)
            },
            close: { [weak self] in self?.window?.performClose(nil) }
        )
        .environment(\.paperDesk, desk)
        .environment(\.attachReaderPage, ReaderPageAttacher(owner: ObjectIdentifier(self)) { [weak self] in self?.attachedPage = $0 }))
    }
}

extension ReaderPaperController {
    enum Metrics {
        static let minimumSize = NSSize(width: 420, height: 320)
        /// A paper rises by this distance as it fades in.
        static let rise: CGFloat = 14
    }
}

/// The view of a reader paper: the shadow, the sheet with the content, and
/// the session card in a hosting view of its own over the bottom right
/// corner. That view takes the size of the pill or the card, so a click
/// anywhere else reaches the content.
@MainActor
final class ReaderPaperViewController: NSViewController {

    // MARK: - Properties

    private var hostingView: NSHostingView<AnyView>?
    private var overlayView: NSHostingView<AnyView>?
    private var paperView: PaperContainerView?
    let layout = PaperLayout()
    private let tilt: CGFloat

    init(tilt: CGFloat) {
        self.tilt = tilt
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    // MARK: - NSViewController

    override func loadView() {
        let paper = PaperContainerView(tilt: tilt)
        let container = paper.sheet
        let hosting = NSHostingView(rootView: AnyView(Color.clear))
        hosting.translatesAutoresizingMaskIntoConstraints = false
        // The window sets its own size. The SwiftUI size would pin it to its content.
        hosting.sizingOptions = []
        let overlay = NSHostingView(rootView: AnyView(EmptyView()))
        overlay.translatesAutoresizingMaskIntoConstraints = false
        overlay.sizingOptions = [.intrinsicContentSize]
        container.addSubview(hosting)
        container.addSubview(overlay)
        NSLayoutConstraint.activate([
            hosting.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            hosting.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            hosting.topAnchor.constraint(equalTo: container.topAnchor),
            hosting.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            overlay.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            overlay.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            overlay.leadingAnchor.constraint(greaterThanOrEqualTo: container.leadingAnchor),
            overlay.heightAnchor.constraint(lessThanOrEqualTo: container.heightAnchor, multiplier: SessionCard.Metrics.paneFraction)
        ])
        hostingView = hosting
        overlayView = overlay
        paperView = paper
        view = paper
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        let width = paperView?.sheet.bounds.width ?? 0
        if layout.width != width { layout.width = width }
    }

    /// Straightens the paper and gives it the deep shadow, or tilts it and fades its content.
    func setFocused(_ focused: Bool) {
        layout.focused = focused
        paperView?.focused = focused
    }

    // MARK: - API

    func setContent(_ content: some View) {
        loadViewIfNeeded()
        hostingView?.rootView = AnyView(content.environment(layout))
    }

    func setOverlay(_ content: some View) {
        loadViewIfNeeded()
        overlayView?.rootView = AnyView(content.environment(layout))
    }
}

/// The paper of a reader paper window: a shadow and a sheet with round
/// corners, inside the margin of the shadow. The sheet tilts while the paper
/// has no focus.
final class PaperContainerView: NSView {

    let sheet = NSView()
    var focused = false {
        didSet {
            guard focused != oldValue else { return }
            shadowView.focused = focused
            needsLayout = true
        }
    }

    private let card = NSView()
    private let shadowView = PaperShadowView()
    private let tilt: CGFloat

    init(tilt: CGFloat) {
        self.tilt = tilt
        super.init(frame: .zero)
        wantsLayer = true
        card.wantsLayer = true
        sheet.wantsLayer = true
        sheet.layer?.cornerRadius = PaperWindow.Metrics.cornerRadius
        sheet.layer?.cornerCurve = .continuous
        sheet.layer?.masksToBounds = true
        for view in [shadowView, sheet] {
            view.autoresizingMask = [.width, .height]
            card.addSubview(view)
        }
        addSubview(card)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func layout() {
        super.layout()
        let margin = PaperWindow.Metrics.shadowMargin
        card.frameCenterRotation = 0
        card.frame = NSRect(x: margin.left, y: margin.bottom,
                            width: max(0, bounds.width - margin.left - margin.right),
                            height: max(0, bounds.height - margin.top - margin.bottom))
        shadowView.frame = card.bounds
        sheet.frame = card.bounds
        card.frameCenterRotation = focused || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : tilt
    }
}

/// The width of a reader paper, which the session card and the tabs share,
/// and whether the paper has the keyboard focus.
@MainActor @Observable
final class PaperLayout {
    var width: CGFloat = 0
    var focused = true

    var cardWidth: CGFloat {
        min(SessionCard.Metrics.width, max(0, width - 2 * SessionCard.Metrics.margin))
    }

    var stacksControls: Bool {
        width < SessionCard.Metrics.width + 2 * SessionCard.Metrics.margin + SessionCard.Metrics.tabsMinimumWidth
    }

    var cardBottomInset: CGFloat { stacksControls ? TabIslandMetrics.clearance : 0 }
    var tabsTrailingInset: CGFloat { stacksControls ? 0 : SessionCard.Metrics.width + SessionCard.Metrics.margin }

    /// The height of the Subscribe bar under the content. The session pill and the card stay over it.
    var footHeight: CGFloat = 0

    /// True while the session pill shows in the bottom right corner of the paper.
    var pillPresented = false

    /// The room of the pill and its margin at the right of the bottom edge.
    private var pillRoom: CGFloat { SessionCard.Metrics.pillMaximumWidth + SessionCard.Metrics.margin }

    /// True when the centered tabs would run under the pill.
    private var tabsMeetPill: Bool {
        pillPresented && width > 0 && width < 2 * pillRoom + SessionCard.Metrics.tabsMinimumWidth
    }

    /// The space that the tabs leave at the right for the pill, on a paper with room for both side by side.
    var pillTrailingInset: CGFloat {
        tabsMeetPill && width - pillRoom >= SessionCard.Metrics.tabsMinimumWidth ? pillRoom : 0
    }

    /// The rise of the tabs over the pill, on a paper too narrow for both side by side.
    var pillBottomInset: CGFloat {
        tabsMeetPill && width - pillRoom < SessionCard.Metrics.tabsMinimumWidth
            ? SessionCard.Metrics.pillHeight + SessionCard.Metrics.margin : 0
    }
}
