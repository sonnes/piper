import SwiftUI

/// The tabs of a reader paper, in a capsule that floats over the bottom of
/// the paper: Reader, Web, and Notes for a link capture, or Preview and Source
/// for a file.
struct TabIsland<Tab: Hashable>: View {

    struct Item {
        let tab: Tab
        let title: String
        let help: String
    }

    let items: [Item]
    @Binding var selection: Tab
    let cardPresented: Bool
    @Environment(PaperLayout.self) private var layout
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var thumb
    private typealias Metrics = TabIslandMetrics

    /// A segmented control in a capsule on a material, as on macOS. The
    /// selected segment is a raised capsule that slides to the new segment.
    var body: some View {
        HStack(spacing: 0) {
            ForEach(items, id: \.tab) { item in
                let active = item.tab == selection
                Button {
                    withAnimation(reduceMotion ? nil : .spring(duration: ReaderPaper.Metrics.spring)) { selection = item.tab }
                } label: {
                    Text(item.title)
                        .font(PiperTheme.paperUI(.body, weight: active ? .semibold : .medium))
                        .foregroundStyle(active ? PiperTheme.paperInk : PiperTheme.paperMuted)
                        .padding(.horizontal, Metrics.segmentPadding)
                        .frame(height: Metrics.segmentHeight)
                        .background {
                            if active {
                                Capsule()
                                    .fill(PiperTheme.paper)
                                    .shadow(color: PiperTheme.barContactShadow, radius: Metrics.barContactShadow.radius, y: Metrics.barContactShadow.y)
                                    .shadow(color: PiperTheme.barSoftShadow, radius: Metrics.thumbShadow.radius, y: Metrics.thumbShadow.y)
                                    .matchedGeometryEffect(id: "thumb", in: thumb)
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .help(item.help)
                .accessibilityAddTraits(active ? [.isButton, .isSelected] : .isButton)
            }
        }
        .padding(Metrics.inset)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(PiperTheme.barEdge, lineWidth: Metrics.barEdgeLine))
        .shadow(color: PiperTheme.barContactShadow, radius: Metrics.barContactShadow.radius, y: Metrics.barContactShadow.y)
        .shadow(color: PiperTheme.barSoftShadow, radius: Metrics.barSoftShadow.radius, y: Metrics.barSoftShadow.y)
        .padding(.bottom, Metrics.bottomMargin + (cardPresented ? 0 : layout.pillBottomInset))
        .padding(.trailing, cardPresented ? layout.tabsTrailingInset : layout.pillTrailingInset)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("View")
    }
}

extension TabIsland where Tab == ArticleTab {
    /// Reader and Web tabs for an article.
    init(selection: Binding<ArticleTab>, cardPresented: Bool) {
        let items = [
            Item(tab: .reader, title: "Reader", help: "Show the article as clean text"),
            Item(tab: .web, title: "Web", help: "Show the original page")
        ]
        self.init(items: items, selection: selection, cardPresented: cardPresented)
    }
}

extension TabIsland where Tab == ViewerID {
    /// Reader, Web, and Editor tabs for a saved link note.
    init(viewers: [ViewerID], selection: Binding<ViewerID>, cardPresented: Bool) {
        let items = viewers.map { viewer in
            let help: String
            switch viewer {
            case .reader: help = "Show the page as clean text"
            case .web: help = "Show the original page"
            case .editor: help = "Edit the note"
            default: help = viewer.title
            }
            return Item(tab: viewer, title: viewer.title, help: help)
        }
        self.init(items: items, selection: selection, cardPresented: cardPresented)
    }
}

extension TabIsland where Tab == Bool {
    /// Preview and Source. True selects Source.
    init(showsSource: Binding<Bool>, cardPresented: Bool) {
        self.init(items: [
            Item(tab: false, title: "Preview", help: "Show the formatted file"),
            Item(tab: true, title: "Source", help: "Show the text of the file")
        ], selection: showsSource, cardPresented: cardPresented)
    }
}

/// The tabs that float over the bottom of a reader paper.
enum TabIslandMetrics {
    static let segmentHeight: CGFloat = 30
    static let segmentPadding: CGFloat = 16
    /// The space between the capsule and the segments.
    static let inset: CGFloat = 3
    /// The soft shadow of the selected segment.
    static let thumbShadow = (radius: CGFloat(3), y: CGFloat(1))
    static let barEdgeLine: CGFloat = 0.5
    static let barContactShadow = (radius: CGFloat(1), y: CGFloat(0.5))
    static let barSoftShadow = (radius: CGFloat(8), y: CGFloat(3))
    static let bottomMargin: CGFloat = 14
    /// The space that content leaves free under its last line for the tabs.
    static let clearance: CGFloat = 64
}
