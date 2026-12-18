import AppKit
import Feeds

/// A key of a paper: the key, what it does, when it works, and its action.
///
/// `FeedPaperController` and `ReaderPaperController` each give a table of
/// these keys to their `PaperWindow`. The window runs the first key of the
/// table that matches and is on. The hint strip shows the keys that are on.
struct PaperKey {
    let key: CommandKey
    /// What the key does, as the hint strip shows it.
    let title: String
    /// True for a key that also works while a text, a page, or a sheet has the focus.
    var inText = false
    var isOn: () -> Bool = { true }
    let run: () -> Void

    /// T puts each reader paper back in its place of the cascade, on every paper.
    static func tidy(_ run: @escaping () -> Void) -> PaperKey {
        PaperKey(key: CommandKey("t", []), title: "tidy", run: run)
    }

    /// K favorites an article, E marks it read or unread with Undo, and B
    /// opens it in the browser, on its row of a feed and on its paper.
    @MainActor static func articleKeys(actions: ArticleActions, toggleRead: @escaping (Article) -> Void,
                                       article: @escaping () -> Article?) -> [PaperKey] {
        [
            PaperKey(key: .favorite, title: "favorite", isOn: { article() != nil }) {
                if let article = article() { actions.toggleFavorite(article) }
            },
            PaperKey(key: .toggleRead, title: "mark as read", isOn: { article() != nil }) {
                if let article = article() { toggleRead(article) }
            },
            PaperKey(key: CommandKey("b", []), title: "open in browser", isOn: { article() != nil }) {
                if let article = article() { actions.openInBrowser(article) }
            }
        ]
    }

    /// F opens Move To for the selected or open note, article, or file.
    static func moveTo(isOn: @escaping () -> Bool, _ run: @escaping () -> Void) -> PaperKey {
        PaperKey(key: .moveTo, title: "move to", isOn: isOn, run: run)
    }

    /// The same key, on only while `condition` is also true.
    func only(when condition: @escaping () -> Bool) -> PaperKey {
        var key = self
        let isOn = self.isOn
        key.isOn = { condition() && isOn() }
        return key
    }
}

extension CommandKey {
    static let up = CommandKey("\u{F700}", [])
    static let down = CommandKey("\u{F701}", [])
    static let left = CommandKey("\u{F702}", [])
    static let right = CommandKey("\u{F703}", [])
    static let enter = CommandKey("\r", [])
    static let escape = CommandKey("\u{1B}", [])
    static let delete = CommandKey("\u{7F}", [])
    static let space = CommandKey(" ", [])
    static let pageUp = CommandKey("\u{F72C}", [])
    static let pageDown = CommandKey("\u{F72D}", [])
    static let favorite = CommandKey("k", [])
    static let toggleRead = CommandKey("e", [])
    static let moveTo = CommandKey("f", [])

    var shifted: CommandKey { CommandKey(character, modifiers.union(.shift)) }
}

extension Array where Element: Equatable {
    /// The element that an arrow key moves to from `current`, by `delta`
    /// rows. The move stops at the first and the last element. With no
    /// current element, Down gives the first element and Up the last.
    func step(from current: Element?, by delta: Int) -> Element? {
        guard !isEmpty else { return nil }
        guard let current, let index = firstIndex(of: current) else { return delta > 0 ? first : last }
        return self[Swift.max(0, Swift.min(count - 1, index + delta))]
    }
}
