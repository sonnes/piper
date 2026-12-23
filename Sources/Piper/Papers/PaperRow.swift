import AppKit
import SwiftUI

/// An action that a row offers for its site, such as Subscribe.
struct RowOffer {
    let title: String
    let run: () -> Void
}

/// One row of a list on the feed paper: a mark, the text, and a time.
///
/// The rows follow Mail and Reminders. A hairline that starts at the text
/// column parts two rows. The selected row has a round fill, in indigo while
/// the feed paper has the focus and in gray when it does not. A row under the
/// pointer has a faint fill, and its actions take the place of its time. A
/// row of Today also shows its actions while it is selected. A
/// row whose item is open as a reader paper shows a dashed slot and "on the
/// desk" in place of its time. The row flashes when its paper goes back, and
/// when a note lands under it.
struct PaperRow<Mark: View, Content: View, Actions: View>: View {
    /// The item that the row opens, for its slot and its flash.
    let item: PaperItem?
    /// The count of the notes under the row. The row flashes when it grows.
    var notes = 0
    let selected: Bool
    /// True when the selected row shows its actions too, so that no action
    /// needs the pointer.
    var actionsOnSelection = false
    /// False when the actions draw no button for this row, so the time stays and no empty capsule shows.
    var hasActions = true
    /// A button that always shows, in place of the time.
    var pinned: RowOffer?
    /// The offers of the row, which VoiceOver also reaches while the buttons do not show.
    var offers: [RowOffer] = []
    let time: String
    let action: () -> Void
    @ViewBuilder let mark: () -> Mark
    @ViewBuilder let content: () -> Content
    /// The buttons that show at the end of the row while the pointer is over it.
    @ViewBuilder let actions: () -> Actions

    @Environment(DeskMarks.self) private var marks: DeskMarks?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var flashing = false
    @State private var hovered = false
    private typealias Metrics = PaperRowMetrics

    private var lifted: Bool { item.map { marks?.isOpen($0) == true } ?? false }
    private var showsActions: Bool {
        (hovered || (actionsOnSelection && selected)) && hasActions && Actions.self != EmptyView.self
    }

    var body: some View {
        decorated
            .clipShape(RoundedRectangle(cornerRadius: Metrics.rowRadius, style: .continuous))
            .background(alignment: .bottom) { separator }
            .contentShape(Rectangle())
            .onTapGesture(perform: action)
            .onHover { hovered = $0 }
            .animation(reduceMotion ? nil : .easeOut(duration: Metrics.hoverFade), value: hovered)
            .onChange(of: flashID) { _, id in
                if id != nil { flash() }
            }
            .onChange(of: notes) { old, new in
                if new > old { flash() }
            }
            .accessibilityElement(children: .contain)
    }

    private var flashID: UUID? {
        guard let item, let marks else { return nil }
        return marks.flashes(item)
    }

    /// The mark, the text, and the time are one element for VoiceOver. The
    /// actions stay separate buttons, so that VoiceOver and Full Keyboard
    /// Access reach each one.
    /// The actions float over the end of the row, above the text, so the
    /// text keeps its width and does not move when the pointer comes.
    private var line: some View {
        HStack(alignment: .top, spacing: Metrics.rowSpacing) {
            mark().frame(width: Metrics.markColumn, height: Metrics.rowLineHeight)
            content()
                .frame(maxWidth: .infinity, alignment: .leading)
                .environment(\.rowLifted, lifted)
            if let pinned {
                // Keeps the room of the button, which lies over the row to be its own element for VoiceOver.
                PillButton(title: pinned.title, quiet: true, action: {}).hidden()
            } else {
                timeLabel.opacity(actionsShown ? 0 : 1)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
        .accessibilityValue(lifted ? "On the desk" : "")
        .accessibilityAction(.default, action)
        .accessibilityActions {
            ForEach(offers, id: \.title) { offer in
                Button(offer.title, action: offer.run)
            }
        }
        .overlay(alignment: .topTrailing) {
            HStack(spacing: Metrics.rowActionSpacing) {
                if actionsShown { floatingActions }
                if let pinned {
                    PillButton(title: pinned.title, quiet: true, action: pinned.run)
                        .frame(minHeight: Metrics.rowLineHeight)
                }
            }
        }
        .padding(Metrics.listRowPadding)
    }

    private var floatingActions: some View {
        HStack(spacing: Metrics.rowActionSpacing) { actions() }
            .frame(minHeight: Metrics.rowLineHeight)
            .padding(.horizontal, Metrics.actionsInset)
            // The paper under the fill keeps the text under the actions out of sight.
            .background {
                Capsule().fill(PiperTheme.paper)
                    .overlay(Capsule().fill(PiperTheme.rowFill(selected: selected, focused: marks?.feedFocused == true,
                                                               hovered: hovered)))
            }
            .shadow(color: PiperTheme.barSoftShadow, radius: Metrics.actionsShadow)
            .transition(.opacity)
    }

    private var decorated: some View {
        line
            .background(background)
            .overlay { slot }
    }

    /// The hairline under the row. It hides beside a fill, as in Mail.
    @ViewBuilder private var separator: some View {
        if !selected && !hovered && !lifted {
            PiperTheme.paperRule
                .frame(height: Metrics.separatorHeight)
                .padding(.leading, Metrics.separatorInset)
                .padding(.trailing, Metrics.listRowPadding.trailing)
                .accessibilityHidden(true)
        }
    }

    @ViewBuilder private var slot: some View {
        if lifted {
            let style = StrokeStyle(lineWidth: Metrics.markLine, dash: Metrics.slotDash)
            RoundedRectangle(cornerRadius: Metrics.rowRadius, style: .continuous)
                .strokeBorder(PiperTheme.paperSlot, style: style)
                .padding(Metrics.markLine)
        }
    }

    /// True when the actions take the place of the time, also on a row that is on the desk.
    private var actionsShown: Bool { showsActions }

    private var timeLabel: some View {
        let text: String = lifted ? "on the desk" : time
        let weight: NSFont.Weight = lifted ? .medium : .regular
        let color: Color = lifted ? PiperTheme.brand : PiperTheme.paperMuted
        return Text(text)
            .font(PiperTheme.paperUI(.body, weight: weight))
            .foregroundStyle(color)
            .monospacedDigit().lineLimit(1).fixedSize()
            .frame(minHeight: Metrics.rowLineHeight)
    }

    private var background: some View {
        ZStack {
            PiperTheme.rowFill(selected: selected, focused: marks?.feedFocused == true, hovered: hovered)
            PiperTheme.currentRow.opacity(flashing ? 1 : 0)
        }
    }

    /// The mock holds the indigo for 30 percent of the flash, then fades it to the fill.
    private func flash() {
        guard !reduceMotion else { return }
        flashing = true
        let hold = Metrics.flash * Metrics.flashHold
        DispatchQueue.main.asyncAfter(deadline: .now() + hold) {
            withAnimation(.easeOut(duration: Metrics.flash - hold)) { flashing = false }
        }
    }
}

extension PaperRow where Actions == EmptyView {
    /// A row without actions under the pointer.
    init(item: PaperItem?, notes: Int = 0, selected: Bool, time: String,
         action: @escaping () -> Void, @ViewBuilder mark: @escaping () -> Mark, @ViewBuilder content: @escaping () -> Content) {
        self.init(item: item, notes: notes, selected: selected, time: time, action: action,
                  mark: mark, content: content, actions: { EmptyView() })
    }
}

/// A round button at the end of a row under the pointer, with a symbol only.
struct RowAction: View {
    let symbol: String
    let title: String
    var tint: Color = PiperTheme.paperMuted
    let action: () -> Void

    @State private var hovered = false
    private typealias Metrics = PaperRowMetrics

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: Metrics.rowActionGlyph, weight: .medium))
                .foregroundStyle(tint)
                .frame(width: Metrics.rowActionSize, height: Metrics.rowActionSize)
                .background(hovered ? PiperTheme.rowHover : .clear, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .help(title)
        .accessibilityLabel(title)
    }
}

/// A capsule button with a title, such as Subscribe.
struct PillButton: View {
    let title: String
    /// True for a tinted fill, on a row. False for the indigo fill of a main action.
    var quiet = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(PiperTheme.paperUI(.body, weight: .semibold))
                .foregroundStyle(quiet ? PiperTheme.brand : PiperTheme.onAccent)
                .lineLimit(1)
                .fixedSize()
                .padding(PaperRowMetrics.pillPadding)
                .background(quiet ? PiperTheme.rowSelection : PiperTheme.indigo, in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(PressStyle())
    }
}

/// The title of a row, in the one list title style of `PiperTheme.listTitle`.
struct PaperRowTitle: View {
    let text: Text
    var bold = false
    var done = false
    var lines = 2

    @Environment(\.rowLifted) private var lifted
    private typealias Metrics = PaperRowMetrics

    var body: some View {
        let heavy = bold && !lifted
        text
            .font(PiperTheme.listTitle(bold: heavy))
            .foregroundStyle(done || lifted ? PiperTheme.paperFaint : PiperTheme.paperInk)
            .strikethrough(done, color: PiperTheme.paperFaint)
            .lineSpacing(Metrics.rowLineSpacing)
            .lineLimit(lines)
            .frame(minHeight: Metrics.rowLineHeight, alignment: .leading)
    }
}

/// The meta line under the title of a row.
struct PaperRowMeta<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        HStack(spacing: PaperRowMetrics.metaSpacing) { content() }
            .font(PiperTheme.paperUI(.body))
            .foregroundStyle(PiperTheme.paperMuted)
            .lineLimit(1)
            .padding(.top, PaperRowMetrics.metaTopPadding)
    }
}

// MARK: - Marks

/// The circle of a capture, as in Reminders: a ring that turns indigo under
/// the pointer, or a filled indigo circle with a check when done.
struct TickMark: View {
    let done: Bool

    @State private var hovered = false

    var body: some View {
        let metrics = PaperRowMetrics.self
        ZStack {
            if done {
                Circle().fill(PiperTheme.indigo)
                Image(systemName: "checkmark").font(.system(size: metrics.tickGlyph, weight: .bold)).foregroundStyle(PiperTheme.onAccent)
            } else {
                Circle().strokeBorder(hovered ? PiperTheme.brand : PiperTheme.paperFaint, lineWidth: metrics.markLine)
            }
        }
        .frame(width: metrics.tickSize, height: metrics.tickSize)
        .onHover { hovered = $0 }
    }
}

/// The dot of an unread article, as in Mail.
struct UnreadDot: View {
    var body: some View {
        let metrics = PaperRowMetrics.self
        Circle()
            .fill(PiperTheme.brand)
            .frame(width: metrics.dotSize, height: metrics.dotSize)
            .accessibilityLabel("Unread")
    }
}

/// The sheet of a file: a page with a folded corner.
struct SheetMark: View {
    var body: some View {
        let metrics = PaperRowMetrics.self
        UnevenRoundedRectangle(topLeadingRadius: metrics.sheetMarkRadius, bottomLeadingRadius: metrics.sheetMarkRadius,
                               bottomTrailingRadius: metrics.sheetMarkRadius, topTrailingRadius: metrics.sheetMarkFoldRadius)
            .strokeBorder(PiperTheme.paperFaint, lineWidth: metrics.markLine)
            .frame(width: metrics.sheetMark.width, height: metrics.sheetMark.height)
            .accessibilityHidden(true)
    }
}

/// The folder of a row: a folder outline in the color of the faint text.
struct FolderMark: View {
    var color = PiperTheme.paperFaint

    var body: some View {
        let metrics = PaperRowMetrics.self
        RoundedRectangle(cornerRadius: metrics.folderMarkRadius)
            .strokeBorder(color, lineWidth: metrics.markLine)
            .frame(width: metrics.folderMark.width, height: metrics.folderMark.height)
            .overlay(alignment: .topLeading) {
                UnevenRoundedRectangle(topLeadingRadius: metrics.folderMarkRadius, topTrailingRadius: metrics.folderMarkRadius)
                    .stroke(color, lineWidth: metrics.markLine)
                    .frame(width: metrics.folderMarkTab.width, height: metrics.folderMarkTab.height)
                    .offset(x: 0, y: -metrics.folderMarkTab.height)
            }
            .padding(.top, metrics.folderMarkTab.height)
            .accessibilityHidden(true)
    }
}

/// A group header in a list of the feed paper, such as Today. In a list
/// with pinned section headers, it sticks to the top while the list scrolls,
/// on the color of the paper.
struct PaperGroupHeader: View {
    let title: String
    var action: (title: String, run: () -> Void)?

    var body: some View {
        HStack {
            Text(title).foregroundStyle(PiperTheme.paperMuted)
            Spacer(minLength: PaperRowMetrics.trailingGap)
            if let action {
                Button(action.title, action: action.run).buttonStyle(.plain).foregroundStyle(PiperTheme.brand)
            }
        }
        .font(PiperTheme.paperUI(.body, weight: .semibold))
        .padding(PaperRowMetrics.groupHeaderPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(PaperRowMetrics.groupHeaderFill)
        .accessibilityAddTraits(.isHeader)
    }
}

extension EnvironmentValues {
    /// True inside a row whose item is open as a reader paper. Its title turns faint.
    @Entry var rowLifted = false
}

/// The empty state of a list, as in the Apple apps: a symbol, a title, one line, and a button if it has an action.
struct PaperEmpty: View {
    var symbol = "tray"
    let title: String
    var detail: String?
    var action: RowOffer?

    var body: some View {
        VStack(spacing: PaperRowMetrics.emptySpacing) {
            Image(systemName: symbol)
                .font(.system(size: PaperRowMetrics.emptySymbol, weight: .light))
                .foregroundStyle(PiperTheme.paperFaint)
                .padding(.bottom, PaperRowMetrics.emptySymbolGap)
                .accessibilityHidden(true)
            Text(title).font(PiperTheme.paperUI(.row, weight: .semibold)).foregroundStyle(PiperTheme.paperMuted)
            if let detail {
                Text(detail).font(PiperTheme.paperUI(.body)).foregroundStyle(PiperTheme.paperFaint)
            }
            if let action {
                PillButton(title: action.title, action: action.run)
                    .padding(.top, PaperRowMetrics.emptyActionGap)
            }
        }
        .multilineTextAlignment(.center)
        .padding(PaperRowMetrics.emptyPadding)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .allowsHitTesting(action != nil)
    }
}

// MARK: - Metrics

/// A row of a list on the feed paper: a column for the mark, then the text
/// and the time. Today, the index, the folder tree, and the article list use
/// these values too.
enum PaperRowMetrics {
    static let rowRadius: CGFloat = 12
    static let rowPadding: CGFloat = 12
    static let listRowPadding = EdgeInsets(top: 10, leading: 14, bottom: 10, trailing: 20)
    static let listPadding = EdgeInsets(top: 4, leading: 12, bottom: 8, trailing: 12)
    static let markColumn: CGFloat = 24
    /// The room at each end of the floating actions of a row.
    static let actionsInset: CGFloat = 6
    static let actionsShadow: CGFloat = 6
    static let rowLineHeight: CGFloat = 26
    /// The space between the lines of a title, for a line height of 26.
    static let rowLineSpacing: CGFloat = 4
    static let rowSpacing: CGFloat = 10
    /// The least space between the text of a row and its count, time, or action.
    static let trailingGap: CGFloat = 8
    /// The meta line under the title of a row.
    static let metaSpacing: CGFloat = 5
    static let metaTopPadding: CGFloat = 1
    /// The quote of a note under a row.
    static let quoteSize: CGFloat = 15.5
    static let tickSize: CGFloat = 18
    static let tickGlyph: CGFloat = 9
    static let dotSize: CGFloat = 9
    static let markLine: CGFloat = 1.5
    static let sheetMark = NSSize(width: 12, height: 15)
    /// The corners of the sheet, and its folded corner at the top right.
    static let sheetMarkRadius: CGFloat = 2
    static let sheetMarkFoldRadius: CGFloat = 5
    static let folderMark = CGSize(width: 16, height: 12)
    static let folderMarkRadius: CGFloat = 2
    static let folderMarkTab = CGSize(width: 7, height: 3)
    static let slotDash: [CGFloat] = [4, 3]
    /// A group header, such as Today. It sticks to the top of the list while the list scrolls.
    static let groupHeaderPadding = EdgeInsets(top: 16, leading: 14, bottom: 6, trailing: 20)
    static let groupHeaderFill = PiperTheme.paper.opacity(0.94)
    /// The fold over the captures done today.
    static let doneTodaySpacing: CGFloat = 6
    /// The hairline between two rows starts at the text column, as in Mail.
    static let separatorInset = listRowPadding.leading + markColumn + rowSpacing
    static let separatorHeight: CGFloat = 0.5
    /// The fade of a row fill under the pointer.
    static let hoverFade: Double = 0.12
    /// The time of the flash of a row when its paper goes back.
    static let flash: Double = 1.4
    /// The part of the flash that holds the indigo before it fades.
    static let flashHold: Double = 0.3
    /// The trailing actions of a row under the pointer, in place of its time.
    static let rowActionSize: CGFloat = 28
    static let rowActionGlyph: CGFloat = 14
    static let rowActionSpacing: CGFloat = 2
    static let pillPadding = EdgeInsets(top: 3, leading: 12, bottom: 3, trailing: 12)
    /// An empty list: a symbol over one line.
    static let emptySymbol: CGFloat = 34
    static let emptySpacing: CGFloat = 6
    /// The extra space under the symbol.
    static let emptySymbolGap: CGFloat = 6
    /// The extra space over the button.
    static let emptyActionGap: CGFloat = 8
    static let emptyPadding: CGFloat = 24
    /// The notes under a row: the last two, then a count of the others.
    static let rowNoteLimit = 2
    static let rowNotesPadding = EdgeInsets(top: 8, leading: 12, bottom: 2, trailing: 0)
    static let quoteBarWidth: CGFloat = 2
    /// The space between two notes, and between the quote and the words of the reader.
    static let rowNotesSpacing: CGFloat = 6
    static let rowNoteSpacing: CGFloat = 2
    /// The space between the lines of a quote.
    static let quoteLineSpacing: CGFloat = 4
}
