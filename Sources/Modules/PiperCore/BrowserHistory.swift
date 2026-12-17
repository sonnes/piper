import Foundation

/// A simple back/forward URL stack for a single browser paper.
public struct BrowserHistory: Equatable, Sendable {

    // MARK: - Properties

    public private(set) var entries: [URL] = []
    public private(set) var index: Int?

    // MARK: - Initialization

    public init() {}

    // MARK: - State

    public var current: URL? {
        index.map { entries[$0] }
    }

    public var canGoBack: Bool {
        (index ?? 0) > 0
    }

    public var canGoForward: Bool {
        guard let index else { return false }
        return index + 1 < entries.count
    }

    // MARK: - Navigation

    /// Pushes a new URL after the current position, dropping any forward entries.
    public mutating func record(_ url: URL) {
        if current == url { return }
        if let index, index + 1 < entries.count {
            entries.removeSubrange((index + 1)...)
        }
        entries.append(url)
        index = entries.count - 1
    }

    /// Replaces the current entry in place, such as after a server redirect.
    public mutating func replaceCurrent(with url: URL) {
        if let index {
            entries[index] = url
        } else {
            record(url)
        }
    }

    /// Moves the pointer when `url` matches the adjacent back or forward entry;
    /// otherwise records it as a new visit.
    public mutating func sync(to url: URL) {
        if current == url { return }
        if let index, index > 0, entries[index - 1] == url {
            self.index = index - 1
            return
        }
        if let index, index + 1 < entries.count, entries[index + 1] == url {
            self.index = index + 1
            return
        }
        record(url)
    }

    /// Steps backward and returns the destination URL, or `nil` at the start.
    @discardableResult
    public mutating func goBack() -> URL? {
        guard let index, index > 0 else { return nil }
        let next = index - 1
        self.index = next
        return entries[next]
    }

    /// Steps forward and returns the destination URL, or `nil` at the end.
    @discardableResult
    public mutating func goForward() -> URL? {
        guard let index, index + 1 < entries.count else { return nil }
        let next = index + 1
        self.index = next
        return entries[next]
    }
}
