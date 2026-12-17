import AppKit

/// Writes plain text to a pasteboard.
public enum Clipboard {
    @discardableResult @MainActor
    public static func copy(_ text: String, to pasteboard: NSPasteboard = .general) -> Bool {
        pasteboard.clearContents()
        return pasteboard.setString(text, forType: .string)
    }
}
