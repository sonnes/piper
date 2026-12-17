import Foundation

/// Formats an article as a plain Markdown file when exporting to a folder.
public enum ArticleMarkdown {

    public static func file(title: String, url: URL, summary: String = "", date: Date) -> String {
        let line = title.split(whereSeparator: \.isNewline).joined(separator: " ")
        let quoted = line.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        let heading = line.replacingOccurrences(of: "\\", with: "\\\\")
        var text = "---\nsource: \(url.absoluteString)\ntitle: \"\(quoted)\"\nread: \(CaptureText.day(date))\n---\n\n# \(heading)\n"
        let trimmed = summary.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            text += "\n" + trimmed + "\n"
        }
        return text
    }

    /// A file name from the title, such as `how-the-log-works.md`.
    public static func fileName(for title: String) -> String {
        let words = title.lowercased().unicodeScalars.map { CharacterSet.alphanumerics.contains($0) ? Character($0) : " " }
        let slug = String(words).split(separator: " ").prefix(8).joined(separator: "-")
        return (slug.isEmpty ? "article" : slug) + ".md"
    }
}
