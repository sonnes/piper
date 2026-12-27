import AppKit
import Foundation

/// The reader papers that were open on the desk when Piper closed, in the order
/// they opened, with their frames, viewer choices, and keyboard focus.
struct OpenPapers: Codable, Equatable {

    // MARK: - Types

    enum Item: Codable, Equatable {
        case note(String)
        case article(String)
        case file(path: String?)
        case session(UUID)
        case newSession(String)
        case browser(id: UUID, url: URL?)
    }

    struct Entry: Codable, Equatable {
        var item: Item
        var frame: String?
        var viewer: ViewerID?
        var keptUnread: Bool = false

        init(item: Item, frame: String? = nil, viewer: ViewerID? = nil, keptUnread: Bool = false) {
            self.item = item
            self.frame = frame
            self.viewer = viewer
            self.keptUnread = keptUnread
        }

        private enum CodingKeys: String, CodingKey {
            case item, frame, viewer, keptUnread
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            item = try container.decode(Item.self, forKey: .item)
            frame = try container.decodeIfPresent(String.self, forKey: .frame)
            viewer = try? container.decodeIfPresent(ViewerID.self, forKey: .viewer)
            keptUnread = (try? container.decodeIfPresent(Bool.self, forKey: .keptUnread)) ?? false
        }
    }

    // MARK: - Properties

    var entries: [Entry] = []
    var focusedIndex: Int? = nil

    // MARK: - IDs

    var articleIDs: Set<String> {
        Set(entries.compactMap { entry in
            if case .article(let id) = entry.item { return id }
            return nil
        })
    }

    var sessionIDs: Set<String> {
        Set(entries.compactMap { entry in
            if case .session(let id) = entry.item { return id.uuidString }
            return nil
        })
    }

    // MARK: - Persistence

    static func restore(from defaults: UserDefaults = .standard) -> OpenPapers {
        guard let data = defaults.data(forKey: AppDefaults.Key.openPapers),
              let open = try? JSONDecoder().decode(OpenPapers.self, from: data) else {
            return OpenPapers()
        }
        return open
    }

    func save(to defaults: UserDefaults = .standard) {
        guard let data = try? JSONEncoder().encode(self) else { return }
        defaults.set(data, forKey: AppDefaults.Key.openPapers)
    }
}

// MARK: - Decodable

extension OpenPapers {
    private enum CodingKeys: String, CodingKey {
        case entries, focusedIndex
    }

    private struct LossyEntry: Decodable {
        let entry: Entry?

        init(from decoder: Decoder) throws {
            entry = try? Entry(from: decoder)
        }
    }

    /// Reads the saved entries one by one so an unrecognized or corrupt entry
    /// is skipped while valid sibling entries keep their order and focus.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let rawEntries = (try? container.decodeIfPresent([LossyEntry].self, forKey: .entries)) ?? []
        let rawFocused = try? container.decodeIfPresent(Int.self, forKey: .focusedIndex)
        var kept: [Entry] = []
        var remappedFocus: Int?
        for (index, item) in rawEntries.enumerated() {
            guard let entry = item.entry else { continue }
            if rawFocused == index {
                remappedFocus = kept.count
            }
            kept.append(entry)
        }
        entries = kept
        focusedIndex = remappedFocus
    }
}
