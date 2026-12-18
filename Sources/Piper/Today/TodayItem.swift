import Feeds
import Foundation
import Notes
import PiperCore

/// One row of Today: either a note (including saved links) or an article.
struct TodayItem: Identifiable, Equatable {

    enum Kind: Equatable, Sendable {
        case note
        case article
    }

    enum Ref: Hashable, Sendable {
        case note(String)
        case article(String)
    }

    let id: Ref
    let kind: Kind
    let title: String
    let source: String?
    let url: URL?
    let date: Date
    let note: Note?
    let article: Article?

    var isUnread: Bool { article?.state == .unread }
    var isRead: Bool { article?.read == true }
    var isFavorite: Bool { article?.state == .fav }

    static func note(_ note: Note) -> TodayItem {
        let url = note.url.flatMap(URL.init(string:))
        let source = note.isLink ? (url.flatMap(Site.init)?.key ?? note.source ?? note.folder) : note.folder
        return TodayItem(id: .note(note.id), kind: .note, title: note.displayTitle,
                         source: source, url: url, date: note.modifiedAt, note: note, article: nil)
    }

    static func article(_ article: Article, feed: Feed?) -> TodayItem {
        let url = URL(string: article.url)
        return TodayItem(id: .article(article.id), kind: .article, title: article.title,
                         source: feed?.title, url: url, date: article.date, note: nil, article: article)
    }
}
