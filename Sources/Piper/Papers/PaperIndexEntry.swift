import Foundation

/// One row of an index that the keyboard can pick, in the order of the index.
enum IndexEntry: Equatable {
    case scope(PaperScope)
    case lens(TodayLens)

    static func entries(tab: PaperTab, sections: [String], feeds: [String], sessionFolders: [String]) -> [IndexEntry] {
        switch tab {
        case .today:
            return TodayLens.allCases.map(IndexEntry.lens)
                + sections.map { .scope(.today(section: $0)) }
        case .feeds:
            return [.scope(.allUnread)] + feeds.map { .scope(.feed($0)) } + [.scope(.sources)]
        case .agents:
            return sessionFolders.map { .scope(.sessions($0)) }
        case .folder:
            return []
        }
    }

    static func current(scope: PaperScope, lens: TodayLens) -> IndexEntry {
        scope == .today(section: nil) ? .lens(lens) : .scope(scope)
    }

    static func cycle(_ current: IndexEntry, by delta: Int, in entries: [IndexEntry]) -> IndexEntry? {
        guard !entries.isEmpty else { return nil }
        guard let index = entries.firstIndex(of: current) else { return entries.first }
        return entries[(index + delta + entries.count) % entries.count]
    }
}
