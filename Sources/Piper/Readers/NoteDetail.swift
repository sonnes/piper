import AppKit
import Notes
import PiperCore
import SwiftUI

/// A note in a reader paper: plain notes show the editor; link notes switch
/// between Reader, Web, and Editor via `ViewerRegistry` and `TabIsland`.
struct NoteDetail: View {

    // MARK: Properties

    @Bindable var model: AppModel
    let note: Note

    var body: some View {
        if let url = note.url.flatMap(URL.init(string:)) {
            LinkNoteDetail(model: model, note: note, url: url)
        } else {
            PlainNoteEditor(model: model, note: note)
        }
    }
}

private struct LinkNoteDetail: View {
    @Bindable var model: AppModel
    let note: Note
    let url: URL

    @State private var loader = ArticleLoader()
    @Environment(\.paperDesk) private var desk

    private var item: PaperItem { .note(note.id) }
    private var kind: FileKind { .note(id: note.id, hasURL: true) }

    private var activeViewer: ViewerID {
        desk?.viewers.viewer(for: item, kind: kind) ?? .reader
    }

    var body: some View {
        let viewer = activeViewer
        Group {
            switch viewer {
            case .web:
                if let page = desk?.browsers.page(for: .note(note.id), initialURL: url) {
                    BrowserView(page: page).id(note.id)
                } else {
                    EmptyPane(title: "Browser Unavailable")
                }
            case .editor:
                PlainNoteEditor(model: model, note: note, bottomClearance: TabIslandMetrics.clearance)
            default:
                ReaderTabPage(model: model, state: loader.state, url: url, title: note.displayTitle,
                              perform: perform, showWebPage: { select(.web) })
                    .onAppear { load(url) }
                    .onChange(of: url) { _, next in load(next) }
                    .onDisappear { loader.cancel() }
            }
        }
        .background(PiperTheme.paper)
        .overlay(alignment: .bottom) {
            TabIsland(viewers: [.reader, .web, .editor], selection: Binding(
                get: { activeViewer },
                set: { select($0) }
            ), cardPresented: model.sessionPresentation == .card)
        }
        .onChange(of: viewer) { oldViewer, newViewer in
            if oldViewer == .web, newViewer != .web {
                desk?.browsers.release(.note(note.id))
            }
        }
    }

    private func select(_ viewer: ViewerID) {
        desk?.viewers.select(viewer, for: item)
        if viewer != .web {
            desk?.browsers.release(.note(note.id))
        }
    }

    private func load(_ url: URL) {
        let fallback = note.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : note.body
        let cached: String?
        do {
            cached = try model.notes.pageText(for: url) ?? fallback
        } catch {
            model.messages.report(error)
            cached = fallback
        }
        loader.load(url, title: note.displayTitle, pageText: cached)
    }

    private func perform(_ action: ReaderAction) {
        if case .capture(let text) = action {
            do {
                let captured = try model.notes.add(body: text)
                model.messages.showCapture("Saved to \(captured.folder)")
            } catch {
                model.messages.report(error)
            }
        }
    }
}

private struct PlainNoteEditor: View {

    // MARK: Properties

    @Bindable var model: AppModel
    let note: Note
    /// The space under the text for the tabs that float over the bottom of a link note.
    var bottomClearance: CGFloat = 0
    @State private var session: NoteEditSession?
    @State private var pendingSave: Task<Void, Never>?

    var body: some View {
        page
            .background(PiperTheme.paper)
            .onAppear {
                session = model.editNote(note)
            }
            .onDisappear(perform: finish)
            .onChange(of: note.body) { _, body in
                guard let session, !session.hasChanges, session.note.body != body else { return }
                session.note = note
                session.text = body
            }
    }

    // MARK: Parts

    private var page: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let session {
                NoteTextEditor(text: Binding(get: { session.text }, set: { text in
                    session.text = text
                    scheduleSave()
                }), font: CaptureText.looksLikeCode(note.body)
                    ? PiperTheme.manuscript(size: NoteDetail.Metrics.codeFontSize)
                    : PiperTheme.paperUINS(.reading))
                .padding(.horizontal, NoteDetail.Metrics.editorInsetOffset)
                .accessibilityLabel("Note text")
            }
        }
        .padding(NoteDetail.Metrics.bodyPadding)
        .padding(.bottom, bottomClearance)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    // MARK: Saving

    /// Saves shortly after the reader stops typing.
    private func scheduleSave() {
        pendingSave?.cancel()
        pendingSave = Task { @MainActor in
            try? await Task.sleep(for: ReaderMetrics.saveDelay)
            guard !Task.isCancelled, let session else { return }
            model.saveNoteEdit(session)
        }
    }

    private func finish() {
        pendingSave?.cancel()
        guard let session else { return }
        if session.hasChanges,
           model.notes.note(id: note.id) != nil,
           (note.isLink || !session.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) {
            model.saveNoteEdit(session)
        }
        model.noteEdits.removeValue(forKey: session.id)
    }
}

extension NoteDetail {
    enum Metrics {
        static let bodyPadding = EdgeInsets(top: 4, leading: 28, bottom: 24, trailing: 28)
        /// The extra space between the lines of a note, for a line height of 1.6 at 18 points.
        static let lineSpacing: CGFloat = 4.5
        static let codeFontSize: CGFloat = 13
        /// Cancels the inset of the text view, so that the text lines up with the margin.
        static let editorInsetOffset: CGFloat = -5
    }
}

/// The editable text of a note.
///
/// SwiftUI's `TextEditor` follows the system setting for smart quotes and
/// dashes, and that setting changes code. This view turns the substitutions off.
struct NoteTextEditor: NSViewRepresentable {
    @Binding var text: String
    let font: NSFont

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        scroll.drawsBackground = false
        scroll.hasHorizontalScroller = false
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        guard let editor = scroll.documentView as? NSTextView else { return scroll }
        editor.isRichText = false
        editor.importsGraphics = false
        editor.drawsBackground = false
        editor.allowsUndo = true
        editor.usesFindBar = true
        editor.isAutomaticQuoteSubstitutionEnabled = false
        editor.isAutomaticDashSubstitutionEnabled = false
        editor.isAutomaticTextReplacementEnabled = false
        editor.isAutomaticSpellingCorrectionEnabled = false
        editor.textColor = PiperTheme.paperInkNS
        editor.insertionPointColor = PiperTheme.brandNS
        editor.selectedTextAttributes = [.backgroundColor: PiperTheme.paperSelectionNS,
                                         .foregroundColor: PiperTheme.paperInkNS]
        editor.defaultParagraphStyle = {
            let style = NSMutableParagraphStyle()
            style.lineSpacing = NoteDetail.Metrics.lineSpacing
            return style
        }()
        editor.typingAttributes[.paragraphStyle] = editor.defaultParagraphStyle
        editor.font = font
        editor.string = text
        editor.delegate = context.coordinator
        editor.setAccessibilityLabel("Note text")
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let editor = scroll.documentView as? NSTextView else { return }
        if editor.string != text {
            editor.string = text
            editor.undoManager?.removeAllActions()
        }
        if editor.font != font {
            editor.font = font
            editor.typingAttributes[.font] = font
        }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: NoteTextEditor
        init(_ parent: NoteTextEditor) { self.parent = parent }
        /// The typing undo of the note. The undo stack of the app stays apart.
        private let undoManager = UndoManager()

        func undoManager(for view: NSTextView) -> UndoManager? { undoManager }

        func textDidChange(_ notification: Notification) {
            guard let editor = notification.object as? NSTextView else { return }
            parent.text = editor.string
        }
    }
}
