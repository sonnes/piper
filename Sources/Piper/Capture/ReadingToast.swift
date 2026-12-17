import Notes
import PiperCore
import SwiftUI

/// The confirmation toast for a saved web page.
///
/// The toast does not take keyboard focus, so the reader stays in the browser.
@MainActor
final class ReadingToast {

    enum Content: Equatable {
        case note(String, isNew: Bool, isTweet: Bool = false)
    }

    // MARK: - Properties

    private(set) var content: Content?
    private let notes: NotesStore
    private let toast: Toast
    /// Opens a link note as a reader paper.
    var open: (String) -> Void = { _ in }

    // MARK: - Initialization

    init(notes: NotesStore, toast: Toast) {
        self.notes = notes
        self.toast = toast
    }

    // MARK: - Showing

    func show(_ content: Content) {
        guard let view = view(for: content) else { return close() }
        toast.show(view, closed: { [weak self] in self?.content = nil })
        self.content = content
    }

    func close() {
        guard content != nil else { return }
        toast.close()
    }
}

// MARK: - Private

private extension ReadingToast {

    func view(for content: Content) -> AnyView? {
        switch content {
        case .note(let noteID, let isNew, let isTweet):
            guard let note = notes.note(id: noteID) else { return nil }
            let minutes: String? = note.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? nil
                : "\(ReadingTime.minutes(words: ReadingTime.words(in: note.body))) min read"
            let heading = isNew ? (isTweet ? "Saved tweet" : "Saved") : "Already Saved"
            return AnyView(ToastCard {
                ToastHeader(title: heading, detail: nil)
                ToastNote(note: note, detail: minutes)
                HStack {
                    Spacer()
                    Button("Read Now") { [weak self] in self?.continueReading(noteID) }
                        .buttonStyle(ToastButtonStyle())
                }
            })
        }
    }

    func continueReading(_ noteID: String) {
        close()
        open(noteID)
    }
}

// MARK: - Views

private struct ToastHeader: View {
    let title: String
    let detail: String?

    var body: some View {
        HStack(spacing: ReadingToast.Metrics.lineSpacing) {
            Image(systemName: "checkmark")
                .font(.system(size: ReadingToast.Metrics.checkFontSize, weight: .bold))
                .foregroundStyle(PiperTheme.onAccent)
                .frame(width: ReadingToast.Metrics.checkSize, height: ReadingToast.Metrics.checkSize)
                .background(PiperTheme.brand, in: Circle())
                .accessibilityHidden(true)
            Text(title).font(PiperTheme.paperUI(.body, weight: .semibold))
            Spacer(minLength: ReadingToast.Metrics.lineSpacing)
            if let detail { Text(detail).font(PiperTheme.paperUI(.body)).foregroundStyle(PiperTheme.paperFaint).lineLimit(1) }
        }
    }
}

private struct ToastNote: View {
    let note: Note
    let detail: String?

    var body: some View {
        let host = note.url.flatMap(URL.init(string:)).flatMap(Site.init)?.key ?? ""
        HStack(spacing: ReadingToast.Metrics.articleSpacing) {
            ArticleBadge(host: host, size: ReadingToast.Metrics.badgeSize)
            VStack(alignment: .leading, spacing: ReadingToast.Metrics.articleLineSpacing) {
                Text(note.displayTitle).font(PiperTheme.paperUI(.body, weight: .semibold)).lineLimit(2)
                Text([host.isEmpty ? nil : host, detail].compactMap { $0 }.joined(separator: " · "))
                    .font(PiperTheme.paperUI(.body)).foregroundStyle(PiperTheme.paperMuted).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(ReadingToast.Metrics.articlePadding)
        .background(PiperTheme.rowHover, in: RoundedRectangle(cornerRadius: ReadingToast.Metrics.articleRadius))
    }
}

/// A square with the first letter of a site, in a color that the site name picks.
struct ArticleBadge: View {
    let host: String
    let size: CGFloat

    var body: some View {
        Text(host.first.map { String($0).uppercased() } ?? "?")
            .font(.system(size: size * Metrics.fontFraction, weight: .bold))
            .foregroundStyle(PiperTheme.onAccent)
            .frame(width: size, height: size)
            .background(Color(nsColor: SiteIcon.tagColor(for: host)), in: RoundedRectangle(cornerRadius: size * Metrics.cornerFraction))
            .accessibilityHidden(true)
    }
}

extension ReadingToast {
    enum Metrics {
        static let checkSize: CGFloat = 16
        static let checkFontSize: CGFloat = 9
        static let badgeSize: CGFloat = 22
        static let lineSpacing: CGFloat = 8
        static let articleSpacing: CGFloat = 10
        static let articleLineSpacing: CGFloat = 1
        static let articlePadding = EdgeInsets(top: 8, leading: 10, bottom: 8, trailing: 10)
        static let articleRadius: CGFloat = 8
    }
}

extension ArticleBadge {
    enum Metrics {
        static let fontFraction: CGFloat = 0.5
        static let cornerFraction: CGFloat = 0.24
    }
}
