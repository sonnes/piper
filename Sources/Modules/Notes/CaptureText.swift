import Foundation

/// Facts about text that decide how Piper formats and displays it.
public enum CaptureText {

    private static let codeEndings: Set<Character> = ["{", "}", "(", "[", ";", "\\"]
    private static let codeStarts: Set<Character> = ["}", ")", "]"]

    /// The day of a date in file text, as `yyyy-MM-dd` in the local time zone.
    public static func day(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }

    /// Collapses runs of whitespace into single spaces and trims both ends.
    public static func normalized(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// Returns true when the text is probably source code.
    public static func looksLikeCode(_ text: String) -> Bool {
        let lines = text.prefix(4_000).split(whereSeparator: \.isNewline).filter { !$0.allSatisfy(\.isWhitespace) }
        guard lines.count >= 2 else { return false }
        let codeLines = lines.filter { line in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard let first = trimmed.first, let last = trimmed.last else { return false }
            if codeStarts.contains(first) || codeEndings.contains(last) { return true }
            return (line.hasPrefix("\t") || line.hasPrefix("  ")) && !isListItem(trimmed)
        }
        return codeLines.count * 2 >= lines.count
    }

    /// Returns the first line that is not blank, without its indentation.
    public static func firstLine(_ text: String) -> String {
        let line = text.prefix(4_000).split(whereSeparator: \.isNewline).first { !$0.allSatisfy(\.isWhitespace) } ?? ""
        return line.trimmingCharacters(in: .whitespaces)
    }

    private static func isListItem(_ line: String) -> Bool {
        if ["- ", "* ", "+ "].contains(where: line.hasPrefix) { return true }
        let digits = line.prefix { $0.isNumber }
        return !digits.isEmpty && line.dropFirst(digits.count).hasPrefix(". ")
    }
}
