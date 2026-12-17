import Foundation

/// Per-paper folder navigation stack supporting back, forward, and truncation on new push.
struct FolderHistory: Equatable, Sendable {

    // MARK: - Properties

    private(set) var entries: [NodeID]
    private(set) var index: Int

    var current: NodeID { entries[index] }
    var canGoBack: Bool { index > 0 }
    var canGoForward: Bool { index + 1 < entries.count }

    // MARK: - Initialization

    init(root: NodeID) {
        self.entries = [root]
        self.index = 0
    }

    // MARK: - Navigation

    /// Moves to `folder`, discarding any forward history entries.
    mutating func push(_ folder: NodeID) {
        guard folder != current else { return }
        if canGoForward {
            entries.removeSubrange((index + 1)...)
        }
        entries.append(folder)
        index = entries.count - 1
    }

    /// Steps backward one entry, returning the new current folder or nil if at the start.
    @discardableResult
    mutating func back() -> NodeID? {
        guard canGoBack else { return nil }
        index -= 1
        return current
    }

    /// Steps forward one entry, returning the new current folder or nil if at the end.
    @discardableResult
    mutating func forward() -> NodeID? {
        guard canGoForward else { return nil }
        index += 1
        return current
    }
}
