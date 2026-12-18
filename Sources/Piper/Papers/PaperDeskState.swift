import AppKit
import Foundation

/// The color of a tab on the edge of the feed paper. `PiperTheme` holds the
/// fill and the edge of each color.
enum TabColor: String, Codable, CaseIterable, Identifiable {
    case indigo, zinc, sky, emerald, plum, teal, rose, clay

    var id: String { rawValue }

    /// The name of the color, for its swatch.
    var name: String { rawValue.capitalized }

    /// The colors of the folder tabs, in the order that new folders take
    /// them. The fixed tabs use none of these colors.
    static let folderOrder: [TabColor] = [.teal, .rose, .clay, .zinc]
}

/// One tab on the left edge of the feed paper.
///
/// Today, Notes, Feeds, and Agents (when sessions exist) come first,
/// followed by each mounted disk folder in the order added.
enum PaperTab: Codable, Hashable {
    case today
    case notes
    case feeds
    case agents
    case folder(String)

    /// The fixed tabs, in the order of the column.
    static let fixed: [PaperTab] = [.today, .notes, .feeds, .agents]

    var title: String {
        switch self {
        case .today: return "Today"
        case .notes: return "Notes"
        case .feeds: return "Feeds"
        case .agents: return "Agents"
        case .folder(let path): return URL(fileURLWithPath: path).lastPathComponent
        }
    }

    /// True for the tab of a mounted external folder on disk.
    var isFolder: Bool {
        if case .folder = self { return true }
        return false
    }

    /// The color of the tab. A mounted folder uses the saved color, or rose.
    func color(folders: [String: TabColor]) -> TabColor {
        switch self {
        case .today: return .indigo
        case .notes: return .emerald
        case .feeds: return .sky
        case .agents: return .plum
        case .folder(let path): return folders[path] ?? .rose
        }
    }

    /// The root folder `NodeID` for this tab.
    var rootNode: NodeID {
        switch self {
        case .today: return .today
        case .notes: return .notes
        case .feeds: return .feeds
        case .agents: return .agents
        case .folder(let path): return .disk(root: path, relative: "")
        }
    }

    /// The tabs of the column: the fixed tabs, then one tab for each folder.
    /// Agents shows only while a session exists.
    static func column(folders: [String], showsAgents: Bool) -> [PaperTab] {
        fixed.filter { $0 != .agents || showsAgents } + folders.map(PaperTab.folder)
    }

    /// The number of the tab in a column, from 1, for Command and a number key.
    static func number(of tab: PaperTab, in column: [PaperTab]) -> Int? {
        column.firstIndex(of: tab).map { $0 + 1 }
    }
}

/// What the feed paper restores when it opens again.
///
/// Covers the active tab, current folder node, color and file count of each
/// mounted folder tab, and the last open file of the file paper.
struct PaperDeskState: Codable, Equatable {

    // MARK: - Properties

    /// The active tab. The paper opens on Today.
    var tab = PaperTab.today
    /// The active folder shown in the feed paper.
    var currentFolder = NodeID.today
    /// The tab color of each folder, by its path in the folder list.
    var folderColors: [String: TabColor] = [:]
    /// The number of files in each folder at its last scan, by its path in the folder list.
    var folderCounts: [String: Int] = [:]
    /// The file of the file paper, as a path from the root of the active folder.
    var selectedFile: String?

    // MARK: - API

    /// Gives each folder of the list a color, and forgets the colors and the
    /// counts of the folders that left the list.
    mutating func assignColors(to folders: [String]) {
        folderColors = folderColors.filter { folders.contains($0.key) }
        folderCounts = folderCounts.filter { folders.contains($0.key) }
        let order = TabColor.folderOrder
        for (index, folder) in folders.enumerated() where folderColors[folder] == nil {
            let used = Set(folderColors.values)
            folderColors[folder] = order.first { !used.contains($0) } ?? order[index % order.count]
        }
    }

    // MARK: - Persistence

    static func restore(from defaults: UserDefaults = .standard) -> PaperDeskState {
        guard let data = defaults.data(forKey: AppDefaults.Key.paperDeskState),
              let state = try? JSONDecoder().decode(PaperDeskState.self, from: data) else {
            return PaperDeskState()
        }
        return state
    }

    func save(to defaults: UserDefaults = .standard) {
        guard let data = try? JSONEncoder().encode(self) else { return }
        defaults.set(data, forKey: AppDefaults.Key.paperDeskState)
    }
}

// MARK: - Decodable

extension PaperDeskState {
    private enum CodingKeys: String, CodingKey {
        case tab, currentFolder, folderColors, folderCounts, selectedFile
    }

    /// Reads a saved state, falling back to defaults for missing or unrecognized keys.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let rawTab = try? container.decodeIfPresent(PaperTab.self, forKey: .tab)
        let rawFolder = try? container.decodeIfPresent(NodeID.self, forKey: .currentFolder)
        if rawFolder == .virtual("saved") {
            tab = rawTab ?? .notes
            currentFolder = .notes
        } else {
            let decodedTab = rawTab ?? .today
            tab = decodedTab
            if let rawFolder {
                currentFolder = rawFolder == .virtual("feeds/sources") ? .feeds : rawFolder
            } else {
                currentFolder = decodedTab.rootNode
            }
        }
        folderColors = (try? container.decodeIfPresent([String: TabColor].self, forKey: .folderColors)) ?? [:]
        folderCounts = (try? container.decodeIfPresent([String: Int].self, forKey: .folderCounts)) ?? [:]
        selectedFile = try? container.decodeIfPresent(String.self, forKey: .selectedFile)
    }
}
