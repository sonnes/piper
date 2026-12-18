import Agents
import AppKit
import Feeds
import Notes
import PiperCore
import SwiftUI
import Vault

/// Runs the commands of the `Command` table, and owns the windows that a
/// command opens: Settings, the command palette, and the note editors.
///
/// The main menu, the menu bar item, the command palette, and the More menu
/// of the feed paper run each command through `perform(_:)`. A view reaches
/// the runner through `PaperDesk.commands`.
@MainActor
final class CommandRunner: NSObject {

    // MARK: - Properties

    private let model: AppModel
    private let desk: PaperDesk
    private let capture: CaptureService
    private var settingsWindowController: SettingsWindowController?
    private var palette: CommandPaletteController?
    private var editors: [String: NSWindow] = [:]
    private var editorSessions: [ObjectIdentifier: NoteEditSession] = [:]

    // MARK: - Initialization

    init(model: AppModel, desk: PaperDesk, capture: CaptureService) {
        self.model = model
        self.desk = desk
        self.capture = capture
        super.init()
        desk.commands = self
        desk.paper.promptMoveTo = { [weak self] in
            self?.presentPrompt(.moveTo)
        }
        desk.paper.promptAddFeed = { [weak self] address in
            self?.presentPrompt(.addFeed, initialQuery: address ?? "")
        }
        desk.paper.promptRenameFeed = { [weak self] feedID in
            let current = self?.model.feeds.feed(feedID)?.title ?? ""
            self?.presentPrompt(.renameFeed(id: feedID), initialQuery: current)
        }
    }

    // MARK: - Commands

    /// The state of the app that enables a command.
    var context: Command.Context {
        let window = model.files.loadedEditorPage?.webView.window
        let browser = desk.focusedBrowserPage
        return Command.Context(
            editorHasFocus: window != nil && window === PaperWindow.focusedWindow,
            showsFeedList: desk.paper.showsFeedList,
            browserHasFocus: browser != nil,
            browserHasURL: browser?.hasURL == true,
            browserIsLoading: browser?.isLoading == true,
            hasFocusedNote: focusedNoteID != nil
        )
    }

    /// The ID of the note in the active standalone editor window, focused reader paper, or selected list row.
    var focusedNoteID: String? {
        if let keyWindow = NSApp.keyWindow,
           let session = editorSessions[ObjectIdentifier(keyWindow)],
           model.notes.note(id: session.note.id) != nil {
            return session.note.id
        }
        return desk.paper.focusedTodayItem()?.note?.id
    }

    func perform(_ command: Command) {
        switch command {
        case .about, .quit, .undo, .redo, .cut, .copy, .paste, .selectAll, .closeWindow:
            if let action = command.standardAction { NSApp.sendAction(action, to: nil, from: nil) }
        case .settings: showSettings()
        case .find:
            if let browser = desk.focusedBrowserPage {
                browser.presentFind()
            } else {
                model.files.find()
            }
        case .newCapture: desk.newCapture()
        case .today:
            desk.show()
            desk.paper.choose(.today)
        case .notes:
            desk.show()
            desk.paper.choose(.notes)
        case .newNote: presentPrompt(.newNote)
        case .newFolder: presentPrompt(.newFolder)
        case .moveTo: presentPrompt(.moveTo)
        case .deleteNote:
            if let id = focusedNoteID {
                desk.deleteNote(id: id)
            }
        case .newBrowser: desk.openBrowser()
        case .openLocation:
            if let browser = desk.focusedBrowserPage {
                browser.beginEditingAddress()
            } else {
                desk.openBrowser()
            }
        case .addFeed: presentPrompt(.addFeed)
        case .subscribeSite:
            let initial = desk.focusedBrowserPage?.currentURL?.absoluteString ?? ""
            presentPrompt(.addFeed, initialQuery: initial)
        case .importNetNewsWire:
            model.importNetNewsWire()
        case .importOPML:
            model.chooseAndImportOPML()
        case .exportOPML:
            model.chooseAndExportOPML()
        // The editor also saves by itself 120 ms after an edit.
        case .save:
            if let browser = desk.focusedBrowserPage, browser.hasURL, !context.editorHasFocus {
                Task { @MainActor in await saveBrowserPage(browser) }
            } else {
                Task { @MainActor in await model.files.save() }
            }
        case .savePage:
            if let browser = desk.focusedBrowserPage {
                Task { @MainActor in await saveBrowserPage(browser) }
            }
        case .refresh:
            model.library.reload()
            model.skills.reload()
        case .reloadPage: desk.focusedBrowserPage?.reload()
        case .stopLoading: desk.focusedBrowserPage?.stopLoading()
        case .openInDefaultBrowser:
            if let url = desk.focusedBrowserPage?.currentURL { NSWorkspace.shared.open(url) }
        case .copyLink:
            if let url = desk.focusedBrowserPage?.currentURL { model.messages.copy(url.absoluteString) }
        case .zoomIn: desk.focusedBrowserPage?.zoomIn()
        case .zoomOut: desk.focusedBrowserPage?.zoomOut()
        case .actualSize: desk.focusedBrowserPage?.resetZoom()
        case .back:
            if let browser = desk.focusedBrowserPage {
                browser.goBack()
            } else if PaperWindow.focusedWindow === desk.feedWindow {
                desk.paper.goBack()
            } else {
                model.files.navigate(-1)
            }
        case .forward:
            if let browser = desk.focusedBrowserPage {
                browser.goForward()
            } else if PaperWindow.focusedWindow === desk.feedWindow {
                desk.paper.goForward()
            } else {
                model.files.navigate(1)
            }
        case .goToFile: showPalette(initialPrompt: palettePrompt(for: .goToFile))
        case .commandPalette: showPalette()
        case .feeds:
            desk.show()
            desk.paper.choose(.feeds)
        case .feedPaper: desk.show()
        case .nextPaper: desk.cycle()
        case .sessionCard: desk.toggleSessionCard()
        case .sendClipboard: sendClipboard()
        case .toggleFileSource: model.files.showsFileSource.toggle()
        case .markAllAsRead:
            desk.paper.markAllRead()
        }
    }

    /// Saves the current web page of `page` into `notes` and caches its text.
    func saveBrowserPage(_ page: BrowserPage) async {
        guard let url = page.currentURL, url.isWeb else {
            model.messages.report(PiperError("Only web pages can be saved."))
            return
        }
        let metadata = await page.extractPageMetadata()
        await model.saveExternalLink(url: url, title: metadata.title, text: metadata.text)
    }

    /// Shows the draft of a session, with a button that opens the session.
    func showDraft(_ session: AgentSession) {
        let id = session.id
        model.messages.show("Draft in \(session.folderName)", action: Message.Action(title: "Show") { [weak self] in
            self?.desk.open(.session(id))
        })
    }

    // MARK: - Note Editors

    /// Edits a capture in a window of its own.
    func editNote(_ note: Note) {
        if let existing = editors[note.id], existing.isVisible { existing.makeKeyAndOrderFront(nil); return }
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: NoteEditor.Metrics.windowSize),
                              styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.title = "Edit Note"
        window.isReleasedWhenClosed = false
        window.delegate = self
        let session = model.editNote(note)
        editorSessions[ObjectIdentifier(window)] = session
        window.contentView = NSHostingView(rootView: NoteEditor(
            model: model,
            session: session,
            cancel: { [weak window] in window?.close() },
            delete: { [weak self] in self?.desk.deleteNote(id: note.id) }
        ) { [weak self, weak window] in
            if self?.model.saveNoteEdit(session) == true { window?.close() }
        })
        window.center()
        window.makeKeyAndOrderFront(nil)
        editors[note.id] = window
    }

    /// Closes any standalone editor window for note `id` without prompting to save.
    func closeNoteEditor(id: String) {
        guard let window = editors.removeValue(forKey: id) else { return }
        if let session = editorSessions.removeValue(forKey: ObjectIdentifier(window)) {
            model.noteEdits.removeValue(forKey: session.id)
        }
        window.close()
    }

    /// Asks about each capture edit with changes before Piper quits.
    ///
    /// - Returns: False when the reader cancels.
    func resolveNoteEdits() -> Bool {
        Array(model.noteEdits.values).allSatisfy(resolveNoteEdit)
    }

    private func resolveNoteEdit(_ session: NoteEditSession) -> Bool {
        guard session.hasChanges else { return true }
        let alert = NSAlert()
        alert.messageText = "Save changes to this note?"
        alert.informativeText = String(session.text.prefix(160))
        alert.addButton(withTitle: "Save")
        alert.buttons[0].isEnabled = !session.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        alert.addButton(withTitle: "Discard")
        alert.addButton(withTitle: "Cancel")
        switch alert.runModal() {
        case .alertFirstButtonReturn: return model.saveNoteEdit(session)
        case .alertSecondButtonReturn: session.text = session.note.body; return true
        default: return false
        }
    }
}

// MARK: - NSWindowDelegate

extension CommandRunner: NSWindowDelegate {
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if let session = editorSessions[ObjectIdentifier(sender)] { return resolveNoteEdit(session) }
        return true
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow,
              let session = editorSessions.removeValue(forKey: ObjectIdentifier(window)) else { return }
        model.noteEdits.removeValue(forKey: session.id)
        editors.removeValue(forKey: session.note.id)
    }
}

// MARK: - Private

private extension CommandRunner {
    /// Opens the command palette over the paper with the keyboard focus, or over the feed paper.
    func showPalette(initialPrompt: PalettePrompt? = nil, initialQuery: String = "", forcePresent: Bool = false) {
        if !(NSApp.keyWindow is PaperWindow) { desk.show() }
        guard let window = NSApp.keyWindow ?? desk.feedWindow else { return }
        if palette == nil {
            palette = CommandPaletteController(
                database: model.database,
                library: model.library,
                files: model.files,
                favicons: model.favicons
            )
        }
        let actions = makePaletteActions()
        if forcePresent {
            palette?.present(over: window, initialPrompt: initialPrompt, initialQuery: initialQuery,
                             commands: paletteCommands, actions: actions)
        } else {
            palette?.toggle(over: window, initialPrompt: initialPrompt, initialQuery: initialQuery,
                            commands: paletteCommands, actions: actions)
        }
    }

    func presentPrompt(_ kind: PalettePromptKind, initialQuery: String = "") {
        showPalette(initialPrompt: palettePrompt(for: kind), initialQuery: initialQuery, forcePresent: true)
    }

    func makePaletteActions() -> PaletteActions {
        PaletteActions(
            openDiskFile: { [weak self] path in self?.model.files.openFile(path) },
            openSearchHit: { [weak self] hit in
                switch hit.kind {
                case .note: self?.desk.open(.note(hit.refID))
                case .article:
                    if let article = self?.model.feeds.article(hit.refID) {
                        self?.model.articleActions.openAsPaper(article)
                    } else {
                        self?.desk.open(.article(hit.refID))
                    }
                }
            },
            openNode: { [weak self] node in
                self?.desk.show()
                self?.desk.paper.open(node)
            },
            openNewBrowser: { [weak self] in self?.desk.openBrowser() },
            folderNodes: { [weak self] in self?.desk.paper.allFolderNodes() ?? [] },
            moveTargets: { [weak self] query in self?.desk.paper.today.fileTargets(query: query) ?? [] },
            feedSuggestions: { [weak self] in
                guard let self else { return [] }
                return Suggestion.sites(model.feeds.suggestions, feeds: model.feeds.feeds)
            },
            isSubscribedFeed: { [weak self] url in
                self?.model.feeds.feed(url) != nil
            },
            scanHistoryIfStale: { [weak self] in
                self?.model.siteScan.scanIfStale()
            },
            ignoreSuggestion: { [weak self] site in
                self?.model.feeds.ignore(site)
            },
            subscribeFeed: { [weak self] url, title, home in
                guard let self else { return }
                model.feeds.subscribe(url: url, title: title, home: home)
                let label = title?.trimmingCharacters(in: .whitespacesAndNewlines)
                let fallback = URL(string: url)?.host ?? url
                model.messages.show("Subscribed to \((label?.isEmpty == false ? label : nil) ?? fallback)")
            },
            importFeeds: { [weak self] action in
                switch action {
                case .netNewsWire: self?.model.importNetNewsWire()
                case .opmlFile: self?.model.chooseAndImportOPML()
                }
            },
            discoverFeeds: { address in
                try await FeedDiscovery.find(address)
            },
            historyStatus: { [weak self] in
                switch self?.model.siteScan.state {
                case .scanning: return "Reading your browser history for sites with feeds…"
                case .failed(let reason): return reason
                case .idle, nil: return nil
                }
            },
            submitPrompt: { [weak self] kind, query, selected in
                self?.submitPrompt(kind: kind, query: query, selected: selected)
            }
        )
    }

    func prompt(for command: Command) -> PalettePrompt? {
        switch command {
        case .goToFile: return palettePrompt(for: .goToFile)
        case .newNote: return palettePrompt(for: .newNote)
        case .newFolder: return palettePrompt(for: .newFolder)
        case .addFeed: return palettePrompt(for: .addFeed)
        case .moveTo: return palettePrompt(for: .moveTo)
        default: return nil
        }
    }

    func palettePrompt(for kind: PalettePromptKind) -> PalettePrompt {
        switch kind {
        case .goToFile:
            return PalettePrompt(kind: .goToFile, title: "Go to File", placeholder: "Search notes, articles, files, or folders")
        case .newNote:
            return PalettePrompt(
                kind: .newNote,
                title: "New Note",
                placeholder: "Note title or first line",
                note: "Saves in \(desk.paper.captureNoteFolder)."
            )
        case .newFolder:
            let location = desk.paper.currentFolder.isDisk
                ? desk.paper.router.title(of: desk.paper.currentFolder)
                : desk.paper.captureNoteFolder
            return PalettePrompt(
                kind: .newFolder,
                title: "New Folder",
                placeholder: "Folder name",
                note: "Creates inside \(location)."
            )
        case .addFeed:
            return PalettePrompt(
                kind: .addFeed,
                title: "Add Feed",
                placeholder: "Paste a site domain, blog URL, or feed URL",
                note: "Finds RSS, Atom, and JSON feeds automatically."
            )
        case .renameFeed(let id):
            let name = model.feeds.feed(id)?.title ?? "feed"
            return PalettePrompt(
                kind: .renameFeed(id: id),
                title: "Rename Feed",
                placeholder: "Feed title",
                note: "Renaming \(name). Custom titles persist across refreshes."
            )
        case .moveTo:
            return PalettePrompt(
                kind: .moveTo,
                title: "Move To",
                placeholder: "Filter destination folders or files"
            )
        }
    }

    func submitPrompt(kind: PalettePromptKind, query: String, selected: PaletteResults.Row?) -> String? {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        switch kind {
        case .goToFile, .addFeed:
            return nil
        case .newNote:
            guard !trimmed.isEmpty else { return "Enter a note title or text." }
            do {
                let note = try model.notes.add(title: nil, body: trimmed, folder: desk.paper.captureNoteFolder)
                desk.open(.note(note.id))
                return nil
            } catch {
                return error.localizedDescription
            }
        case .newFolder:
            guard !trimmed.isEmpty else { return "Enter a folder name." }
            guard !trimmed.contains("/") else { return "Enter a folder name without slashes." }
            if desk.paper.currentFolder.isDisk {
                do {
                    try desk.paper.createDiskFolder(named: trimmed)
                    return nil
                } catch {
                    return error.localizedDescription
                }
            }
            desk.paper.createNoteFolder(named: trimmed)
            return nil
        case .renameFeed(let feedID):
            guard !trimmed.isEmpty else { return "Enter a feed title." }
            guard model.feeds.feed(feedID) != nil else { return "This feed was removed." }
            desk.paper.today.renameFeed(trimmed, feed: feedID)
            return nil
        case .moveTo:
            guard case .target(let target) = selected else {
                return "Choose a destination folder or file."
            }
            if let item = desk.paper.focusedTodayItem() {
                if desk.paper.today.file([item], to: target) {
                    return nil
                }
                return "Could not move the selected item."
            }
            if let sourceURL = desk.paper.focusedDiskURL() {
                guard case .folder(let root, let folder) = target else {
                    return "Disk files can only move to a disk folder."
                }
                if model.library.isActive(root), let path = model.library.vault.relativePath(for: sourceURL) {
                    // The open folder: the file paper saves the edits and follows the file.
                    let title = target.title
                    Task { @MainActor [model, desk] in
                        do {
                            try await model.files.moveFile(path, toFolder: folder)
                            desk.paper.diskRevision += 1
                            model.messages.show("Moved to \(title)")
                        } catch {
                            model.messages.report(error)
                        }
                    }
                    return nil
                }
                do {
                    let name = sourceURL.lastPathComponent
                    let destinationURL = try Vault(path: root).containedURL(folder.isEmpty ? name : folder + "/" + name)
                    guard !FileManager.default.fileExists(atPath: destinationURL.path) else {
                        return "“\(name)” is already in that folder."
                    }
                    try FileManager.default.moveItem(at: sourceURL, to: destinationURL)
                    desk.paper.diskRevision += 1
                    model.library.reload()
                    model.messages.show("Moved to \(target.title)")
                    return nil
                } catch {
                    return error.localizedDescription
                }
            }
            return "Select a note, article, or file to move."
        }
    }

    var paletteCommands: [PaletteCommand] {
        Command.palette(in: context).map { command in
            let title = command == .toggleFileSource && model.files.showsFileSource ? "Show Preview" : command.title
            return PaletteCommand(title: title, shortcut: command.key?.glyph ?? "", prompt: prompt(for: command)) { [weak self] in
                self?.perform(command)
            }
        }
    }

    /// The reader can take the Accessibility access away while Piper runs,
    /// so Settings checks it again. QA mode never starts the capture service.
    func showSettings() {
        if settingsWindowController == nil { settingsWindowController = SettingsWindowController(model: model, capture: capture) }
        if !QA.isOn { capture.start() }
        settingsWindowController?.show()
    }

    /// Saves the clipboard to Inbox and opens a draft in the default folder.
    func sendClipboard() {
        do {
            showDraft(try model.send.pasteboard())
        } catch {
            model.messages.report(error)
        }
    }
}
