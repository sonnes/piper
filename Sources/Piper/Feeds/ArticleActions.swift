import AppKit
import Feeds
import Foundation
import PiperCore
import Vault

/// The actions of an article: read/unread/fav state changes, open in the browser,
/// copy link, open as a paper, and export to a folder file.
@MainActor
final class ArticleActions {

    // MARK: - Properties

    /// Opens a web link in the browser. A test replaces it, so that no browser opens.
    var openURL: (URL) -> Void = { NSWorkspace.shared.open($0) }

    private let feeds: FeedStore
    private let undoManager: UndoManager
    private let messages: Messages
    private let library: Library
    private let open: (PaperItem) -> Void

    init(feeds: FeedStore, undoManager: UndoManager, messages: Messages, library: Library, open: @escaping (PaperItem) -> Void) {
        self.feeds = feeds
        self.undoManager = undoManager
        self.messages = messages
        self.library = library
        self.open = open
    }

    // MARK: - State

    /// Sets the state of the given articles, optionally recording an undo step
    /// that restores each article's previous state.
    func setState(_ state: ArticleState, ids: [String], undoable: Bool) {
        guard !ids.isEmpty else { return }
        let previous: [(String, ArticleState)] = undoable
            ? ids.compactMap { id in feeds.article(id).map { (id, $0.state) } }
            : []
        feeds.setArticleState(state, ids: ids)
        guard undoable, !previous.isEmpty else { return }
        undoManager.beginUndoGrouping()
        undoManager.registerUndo(withTarget: self) { actions in
            actions.restoreStates(previous)
        }
        undoManager.endUndoGrouping()
    }

    private func restoreStates(_ states: [(String, ArticleState)]) {
        let current: [(String, ArticleState)] = states.compactMap { id, _ in feeds.article(id).map { (id, $0.state) } }
        let grouped = Dictionary(grouping: states, by: \.1)
        for (state, entries) in grouped {
            feeds.setArticleState(state, ids: entries.map(\.0))
        }
        guard !current.isEmpty else { return }
        undoManager.beginUndoGrouping()
        undoManager.registerUndo(withTarget: self) { actions in
            actions.restoreStates(current)
        }
        undoManager.endUndoGrouping()
    }

    /// Marks the articles as read or unread.
    func setRead(_ read: Bool, ids: [String], undoable: Bool) {
        setState(read ? .read : .unread, ids: ids, undoable: undoable)
    }

    /// Toggles an article between `fav` and `read`, with undo.
    func toggleFavorite(_ article: Article) {
        let next: ArticleState = article.state == .fav ? .read : .fav
        setState(next, ids: [article.id], undoable: true)
    }

    /// Toggles favorite state for multiple articles: if all are `fav`, marks them `read`;
    /// otherwise marks them all `fav`.
    func toggleFavorite(_ articles: [Article]) {
        guard !articles.isEmpty else { return }
        let next: ArticleState = articles.allSatisfy { $0.state == .fav } ? .read : .fav
        setState(next, ids: articles.map(\.id), undoable: true)
    }

    /// Marks every unread article of the feed as read, with an undo step. Returns the count it marked.
    @discardableResult func markAllRead(feed: String) -> Int {
        let ids = feeds.articles(.feed(feed)).filter { !$0.read }.map(\.id)
        setRead(true, ids: ids, undoable: true)
        return ids.count
    }

    /// Marks every unread article of All Unread as read, with one undo step. Returns the count it marked.
    @discardableResult func markAllUnreadRead() -> Int {
        let shown = Set(feeds.feeds.filter { $0.mode != .off }.map(\.id))
        let ids = feeds.articles(.allUnread).filter { !$0.read && shown.contains($0.feedID) }.map(\.id)
        setRead(true, ids: ids, undoable: true)
        return ids.count
    }

    /// Deletes the given articles with undo.
    func delete(_ articles: [Article]) {
        guard !articles.isEmpty else { return }
        feeds.deleteArticles(ids: articles.map(\.id))
        undoManager.beginUndoGrouping()
        undoManager.registerUndo(withTarget: self) { actions in
            actions.feeds.restoreArticles(articles)
        }
        undoManager.endUndoGrouping()
    }

    // MARK: - Metadata

    /// The source label of the article: the feed title.
    func source(of article: Article) -> String? {
        feeds.feed(article.feedID)?.title
    }

    // MARK: - Open

    /// Opens the article in the browser, and marks it as read.
    func openInBrowser(_ article: Article) {
        guard let url = URL(string: article.url) else { return }
        openURL(url)
        markRead([article])
    }

    /// Opens the article on a reader paper, and marks it as read.
    func openAsPaper(_ article: Article) {
        open(.article(article.id))
        markRead([article])
    }

    func copyLink(_ article: Article) {
        messages.copy(article.url)
    }

    // MARK: - Save as File

    /// Writes the text as a new file in a folder of a root. Returns the path of the new file.
    @discardableResult
    func saveAsFile(_ text: String, named name: String, root: String, folder: String) throws -> String {
        let vault = Vault(path: root)
        let path = vault.freeName((name as NSString).deletingPathExtension, ext: (name as NSString).pathExtension, in: folder)
        try vault.write(text, to: path)
        library.reload()
        return vault.root.appendingPathComponent(path).path
    }

    /// Adds the text to the end of the file at a full path.
    func append(_ text: String, toFile file: String) throws {
        try Vault(path: (file as NSString).deletingLastPathComponent).append(text, to: (file as NSString).lastPathComponent)
        library.reload()
    }

    private func markRead(_ articles: [Article]) {
        setRead(true, ids: articles.filter { !$0.read }.map(\.id), undoable: false)
    }
}
