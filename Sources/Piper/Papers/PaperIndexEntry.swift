import Foundation
import Stream

/// One row of an index that the keyboard can pick, in the order of the index.
enum IndexEntry: Equatable {
    /// A row that shows a scope in the list.
    case scope(PaperScope)
    /// A lens row of the Today index: everything, with one lens.
    case lens(UnifiedStream.Lens)

    /// The rows of the index of a tab, from the top.
    ///
    /// - Parameters:
    ///   - sections: The capture sections, for the Today index.
    ///   - feeds: The feed addresses, for the Feeds index.
    ///   - sessionFolders: The folders that have agent sessions.
    static func entries(tab: PaperTab, sections: [String], feeds: [String], sessionFolders: [String]) -> [IndexEntry] {
        switch tab {
        case .today:
            return UnifiedStream.Lens.allCases.map(IndexEntry.lens)
                + sections.map { .scope(.today(section: $0)) }
                + [.scope(.done)]
        case .feeds:
            return [.scope(.allUnread)] + feeds.map { .scope(.feed($0)) } + [.scope(.sources)]
        case .agents:
            return sessionFolders.map { .scope(.sessions($0)) }
        case .folder, .hackerNews:
            return []
        }
    }

    /// The row of the list that the paper shows, for the cursor when the index opens.
    static func current(scope: PaperScope, lens: UnifiedStream.Lens) -> IndexEntry {
        scope == .today(section: nil) ? .lens(lens) : .scope(scope)
    }

    /// The row before or after the row of the list, for `[` and `]`. The rows go round.
    static func cycle(_ current: IndexEntry, by delta: Int, in entries: [IndexEntry]) -> IndexEntry? {
        guard !entries.isEmpty else { return nil }
        guard let index = entries.firstIndex(of: current) else { return entries.first }
        return entries[(index + delta + entries.count) % entries.count]
    }
}
