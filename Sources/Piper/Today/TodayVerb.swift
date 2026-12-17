import Notes
import SwiftUI

/// A verb of the rows of Today, such as Favorite, Mark as Read, File, or Send.
@MainActor
struct TodayVerb: Identifiable {

    struct Mark {
        var favorite = false
        var read = false

        init(favorite: Bool = false, read: Bool = false) {
            self.favorite = favorite
            self.read = read
        }

        init(_ item: TodayItem) {
            favorite = item.isFavorite
            read = item.isRead
        }
    }

    struct Context {
        let today: TodayModel
        let items: [TodayItem]
        let first: TodayItem?
        let open: (TodayItem) -> Void
        let edit: (Note) -> Void
        let editInWindow: (Note) -> Void
    }

    enum Place {
        case row
        case bar
    }

    let id: String
    let name: String
    let title: (Mark) -> String
    var keys: [CommandKey] = []
    var symbol: (Mark) -> String = { _ in "" }
    var highlights: (Mark) -> Bool = { _ in false }
    var markHelp: (Mark) -> String? = { _ in nil }
    var hint: String?
    var places: Set<Place> = []
    var listsSkills = false
    var animates = false
    var isDestructive = false
    var isAvailable: @MainActor (Context) -> Bool = { !$0.items.isEmpty }
    let run: @MainActor (Context) -> Void

    var glyph: String { keys.first?.glyph ?? "" }

    func help(_ mark: Mark = Mark()) -> String {
        markHelp(mark) ?? name + " · " + glyph
    }
}

// MARK: - Table

extension TodayVerb {
    static let open = TodayVerb(id: "open as a paper", name: "Open", title: { _ in "Open" }, keys: [.enter]) {
        if let first = $0.first { $0.open(first) }
    }

    static let keep = TodayVerb(
        id: "favorite", name: "Favorite", title: { $0.favorite ? "Remove Favorite" : "Favorite" },
        keys: [CommandKey("k", [])],
        symbol: { $0.favorite ? "star.fill" : "star" }, highlights: { $0.favorite },
        markHelp: { $0.favorite ? "Favorited · K removes the star" : "Favorite · K" }, hint: "favorites",
        places: [.row, .bar], animates: true,
        isAvailable: { $0.items.contains { $0.article != nil } }
    ) { $0.today.toggleFavorite($0.items) }

    static let toggleRead = TodayVerb(
        id: "mark as read", name: "Read", title: { $0.read ? "Mark as Unread" : "Mark as Read" },
        keys: [CommandKey("e", []), .space],
        symbol: { $0.read ? "circle.fill" : "checkmark" },
        markHelp: { $0.read ? "Mark as Unread · E" : "Mark as Read · E" }, hint: "marks as read",
        places: [.row, .bar], animates: true,
        isAvailable: { $0.items.contains { $0.article != nil } }
    ) { $0.today.toggleRead($0.items) }

    static let file = TodayVerb(
        id: "file", name: "File", title: { _ in "File…" }, keys: [CommandKey("f", [])],
        symbol: { _ in "arrow.turn.down.right" }, hint: "files", places: [.row, .bar]
    ) { $0.today.filing = $0.items }

    static let send = TodayVerb(
        id: "send", name: "Send", title: { _ in "Send" }, keys: [CommandKey("s", []), CommandKey("\r", [.shift, .command])],
        symbol: { _ in "paperplane" }, hint: "sends it", places: [.row, .bar], listsSkills: true
    ) { $0.today.send($0.items, action: nil) }

    static let edit = TodayVerb(id: "edit here", name: "Edit", title: { _ in "Edit" },
                                isAvailable: { $0.first?.note != nil }) {
        if let note = $0.first?.note { $0.edit(note) }
    }

    static let editInWindow = TodayVerb(id: "edit", name: "Edit", title: { _ in "Edit in New Window" },
                                        keys: [CommandKey("\r")],
                                        isAvailable: { $0.first?.note != nil }) {
        if let note = $0.first?.note { $0.editInWindow(note) }
    }

    static let copy = TodayVerb(id: "copy", name: "Copy", title: { _ in "Copy" }, keys: [CommandKey("c")],
                                places: [.bar]) { $0.today.copy($0.items) }

    static let copyAsList = TodayVerb(id: "copy as a list", name: "Copy as a List", title: { _ in "Copy as a List" },
                                      keys: [CommandKey("c", [.shift, .command])]) { $0.today.copy($0.items, asList: true) }

    static let delete = TodayVerb(id: "delete", name: "Delete", title: { _ in "Delete" }, keys: [.delete],
                                  animates: true, isDestructive: true,
                                  isAvailable: { $0.items.contains(where: TodayModel.canDelete) }) { $0.today.delete($0.items) }

    static let all: [TodayVerb] = [open, keep, toggleRead, file, send, delete, copy, copyAsList, editInWindow, edit]

    static let menu: [[TodayVerb]] = [[open], [keep, toggleRead, file, send], [edit, editInWindow, copy], [delete]]

    static var row: [TodayVerb] { all.filter { $0.places.contains(.row) } }

    static var bar: [TodayVerb] { all.filter { $0.places.contains(.bar) } }

    static var rowHint: String {
        let phrases = row.compactMap { verb in verb.hint.map { (verb.keys.first?.glyph ?? "") + " " + $0 } }
        let list = phrases.count > 1 ? phrases.dropLast().joined(separator: ", ") + ", and " + (phrases.last ?? "") : phrases.joined()
        return "Click to select. Return opens it. " + list + "."
    }

    static func keys(context: @escaping () -> Context, run: @escaping (TodayVerb, Context) -> Void) -> (plain: [PaperKey], command: [PaperKey]) {
        let keys = all.flatMap { verb in
            verb.keys.map { key in
                PaperKey(key: key, title: verb.id, isOn: { verb.isAvailable(context()) }) { run(verb, context()) }
            }
        }
        return (keys.filter { !$0.key.modifiers.contains(.command) }, keys.filter { $0.key.modifiers.contains(.command) })
    }
}

extension TodayVerb: Equatable {
    nonisolated static func == (lhs: TodayVerb, rhs: TodayVerb) -> Bool { lhs.id == rhs.id }
}
