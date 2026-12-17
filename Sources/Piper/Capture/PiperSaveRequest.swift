import Foundation
import PiperCore

/// A `piper://save` request received from another browser or the bookmarklet.
struct PiperSaveRequest: Equatable, Sendable {
    let url: URL
    let title: String?
    let text: String?

    /// Parses `piper://save?url=<encoded>&title=<encoded>&text=<encoded>`.
    ///
    /// Returns nil unless the scheme is `piper`, the host is `save` (both
    /// case-insensitive), and `url` is a valid `http` or `https` link with a host.
    static func parse(_ url: URL) -> PiperSaveRequest? {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              components.scheme?.lowercased() == "piper",
              components.host?.lowercased() == "save",
              let items = components.queryItems else {
            return nil
        }
        guard let rawURL = trimmed(items.first(where: { $0.name == "url" })?.value),
              let targetURL = URL(string: rawURL),
              targetURL.isWeb else {
            return nil
        }
        let title = trimmed(items.first(where: { $0.name == "title" })?.value)
        let text = trimmed(items.first(where: { $0.name == "text" })?.value)
        return PiperSaveRequest(url: targetURL, title: title, text: text)
    }
}

// MARK: - Private

private extension PiperSaveRequest {
    static func trimmed(_ value: String?) -> String? {
        guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else {
            return nil
        }
        return value
    }
}

/// One-line bookmarklet that sends the active page and selection to `piper://save`.
enum PiperBookmarklet {
    static let script = "javascript:void(location.href='piper://save?url='+encodeURIComponent(location.href)+'&title='+encodeURIComponent(document.title)+'&text='+encodeURIComponent(String(window.getSelection()||'')))"
}
