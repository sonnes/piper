import AppKit
import Notes
import PiperCore
import SwiftUI

/// What the capture field holds: a note, a web link to save to `saved`,
/// the address of a feed or site, or `# Name` to switch to a note folder.
enum CaptureDraft: Equatable {
    case note
    case link(URL)
    case source(URL)
    case section(String)

    init(_ text: String) {
        if text.hasPrefix("# "), !text.contains("\n") {
            self = .section(String(text.dropFirst(2)).trimmingCharacters(in: .whitespaces))
            return
        }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.contains(where: \.isWhitespace), let url = CaptureLinks(trimmed).standaloneURL,
              url.isWeb else {
            self = .note
            return
        }
        self = Self.isSource(url) ? .source(url) : .link(url)
    }

    /// True for the address of a site, with no path, or of a feed.
    static func isSource(_ url: URL) -> Bool {
        let path = url.path.lowercased()
        if path.isEmpty || path == "/" { return url.query == nil }
        let name = (path as NSString).lastPathComponent
        return ["xml", "rss", "atom", "rdf"].contains((name as NSString).pathExtension)
            || ["feed", "rss", "atom", "feed.json", "index.xml"].contains(name)
    }
}

/// A short time for a row of Today and of a list of articles: the clock
/// time today, the day and the month in this year, such as "1 Dec", and the
/// year too in an earlier year, such as "28 Feb 2025". The date is in the
/// time zone of the calendar.
enum RowTime {
    static func text(_ date: Date, now: Date = Date(), calendar: Calendar = .current, locale: Locale = .current) -> String {
        if calendar.isDate(date, inSameDayAs: now) {
            return date.formatted(Date.FormatStyle(date: .omitted, time: .shortened, locale: locale, calendar: calendar,
                                                   timeZone: calendar.timeZone))
        }
        var style = Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone).month(.abbreviated).day()
        if calendar.component(.year, from: date) != calendar.component(.year, from: now) { style = style.year() }
        return date.formatted(style)
    }
}

/// Edits the text of one note, in a sheet or in its own window.
struct NoteEditor: View {
    let model: AppModel
    @Bindable var session: NoteEditSession
    let save: () -> Void
    var cancel: (() -> Void)?
    var delete: (() -> Void)?
    @Environment(\.dismiss) private var dismiss
    init(model: AppModel, session: NoteEditSession, cancel: (() -> Void)? = nil, delete: (() -> Void)? = nil, save: @escaping () -> Void) {
        self.model = model
        self.session = session
        self.cancel = cancel
        self.delete = delete
        self.save = save
    }
    var body: some View {
        VStack(spacing: 0) {
            TextEditor(text: $session.text).font(PiperTheme.paperUI(.row)).lineSpacing(Metrics.lineSpacing)
                .scrollContentBackground(.hidden)
                .padding(Metrics.textPadding)
                .accessibilityLabel("Edit note text")
                .frame(minHeight: Metrics.textMinimumHeight)
            Rule()
            HStack(spacing: Metrics.barSpacing) {
                if let delete {
                    Button("Delete", role: .destructive, action: delete)
                }
                if session.hasChanges {
                    Text("Edited").font(PiperTheme.paperUI(.body)).foregroundStyle(PiperTheme.paperMuted)
                }
                Spacer()
                Button("Cancel") { if let cancel { cancel() } else { dismiss() } }
                    .keyboardShortcut(.cancelAction)
                Button("Save", action: save)
                    .keyboardShortcut(.return, modifiers: .command)
                    .buttonStyle(.borderedProminent)
                    .disabled(session.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding(Metrics.barPadding)
        }
        .frame(width: Metrics.width, height: cancel == nil ? Metrics.sheetHeight : nil)
        .background(PiperTheme.paper)
        .foregroundStyle(PiperTheme.paperInk)
        .tint(PiperTheme.brand)
        .interactiveDismissDisabled(session.hasChanges)
        .onDisappear { model.noteEdits.removeValue(forKey: session.id) }
    }
}

extension NoteEditor {
    enum Metrics {
        static let width: CGFloat = 480
        /// The height of the editor in a sheet. In a window, the editor fills the window.
        static let sheetHeight: CGFloat = 300
        /// The first size of the Edit Note window.
        static let windowSize = NSSize(width: width, height: 360)
        static let lineSpacing: CGFloat = 3
        static let textPadding = EdgeInsets(top: 12, leading: 14, bottom: 12, trailing: 14)
        static let textMinimumHeight: CGFloat = 180
        /// The bar of the Save and the Cancel buttons.
        static let barSpacing: CGFloat = 8
        static let barPadding = EdgeInsets(top: 10, leading: 14, bottom: 10, trailing: 14)
    }
}
