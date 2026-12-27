import Foundation
import Observation
import Vault

/// Identifies a viewer that can render a paper item.
enum ViewerID: String, CaseIterable, Hashable, Codable, Sendable {
    case reader
    case web
    case source
    case editor
    case chat
    case browser
    case quickLook

    var title: String {
        switch self {
        case .reader: return "Reader"
        case .web: return "Web"
        case .source: return "Source"
        case .editor: return "Editor"
        case .chat: return "Chat"
        case .browser: return "Browser"
        case .quickLook: return "Quick Look"
        }
    }

    var symbol: String {
        switch self {
        case .reader: return "doc.plaintext"
        case .web: return "globe"
        case .source: return "chevron.left.forwardslash.chevron.right"
        case .editor: return "square.and.pencil"
        case .chat: return "bubble.left.and.bubble.right"
        case .browser: return "safari"
        case .quickLook: return "eye"
        }
    }
}

/// Maps each `FileKind` to its supported viewers and remembers per-paper viewer selections.
@MainActor @Observable
final class ViewerRegistry {

    // MARK: - Properties

    @ObservationIgnored var changed: (() -> Void)?
    private var selections: [PaperItem: ViewerID] = [:]

    // MARK: - Resolution

    /// Returns the viewers supported for `kind`, ordered with the default first.
    func availableViewers(for kind: FileKind) -> [ViewerID] {
        switch kind {
        case .article:
            return [.reader, .web]
        case .note(_, let hasURL):
            return hasURL ? [.reader, .web, .editor] : [.editor]
        case .session:
            return [.chat]
        case .browser, .page:
            return [.browser]
        case .disk(let url):
            let name = url.lastPathComponent
            if VaultFile.isMarkdown(name) {
                return [.reader, .source]
            }
            let ext = url.pathExtension.lowercased()
            if ext == "html" || ext == "htm" {
                return [.quickLook, .source]
            }
            return [.quickLook]
        }
    }

    /// Returns the default viewer for `kind`.
    func defaultViewer(for kind: FileKind) -> ViewerID {
        availableViewers(for: kind).first ?? .quickLook
    }

    /// Returns the active viewer for `item`, falling back to `defaultViewer(for:)` if none is set
    /// or the stored viewer does not apply to `kind`.
    func viewer(for item: PaperItem, kind: FileKind) -> ViewerID {
        let available = availableViewers(for: kind)
        if let selected = selections[item], available.contains(selected) {
            return selected
        }
        return available.first ?? .quickLook
    }

    /// Sets the per-paper viewer override for `item`.
    func select(_ viewer: ViewerID, for item: PaperItem) {
        guard selections[item] != viewer else { return }
        selections[item] = viewer
        changed?()
    }

    /// Removes any stored viewer override when a paper closes.
    func clear(for item: PaperItem) {
        if selections.removeValue(forKey: item) != nil {
            changed?()
        }
    }

    /// Returns the currently stored override for `item`, if any.
    func selection(for item: PaperItem) -> ViewerID? {
        selections[item]
    }
}
