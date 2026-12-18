import AppKit
import SwiftUI

/// The feed paper shell: the column of pastel S-curve tabs on its left edge,
/// and the 20 pt rounded sheet hosting `FolderPaperView`.
struct FeedPaperView: View {
    @Bindable var paper: FeedPaperModel
    @Bindable var model: AppModel
    /// The window of the paper, for keyboard focus management.
    let window: () -> NSWindow?

    var body: some View {
        // Each count can read the database, so the two layers share one set of counts.
        let tabs = paper.tabs
        let counts = Dictionary(tabs.map { ($0, paper.count(of: $0)) }, uniquingKeysWith: { first, _ in first })
        // The active tab lies over the paper. The other tabs lie under it.
        ZStack(alignment: .topLeading) {
            self.tabs(.under, tabs: tabs, counts: counts)
            sheet
                .padding(.leading, PaperTabs.Metrics.tabVisible)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { paper.paperHeight = $0 }
            self.tabs(.over, tabs: tabs, counts: counts)
        }
        .padding(PaperWindow.Metrics.shadowInsets)
        // The title bar is hidden, so the paper starts at the top margin of the window.
        .ignoresSafeArea(.container, edges: .top)
        .environment(paper.marks)
        .onChange(of: model.library.wikiPaths) { paper.assignColors() }
        .onChange(of: model.library.loading) { paper.recordFileCount() }
        .onChange(of: model.library.files.count) { paper.recordFileCount() }
    }

    // MARK: - Parts

    private func tabs(_ layer: PaperTabs.Layer, tabs: [PaperTab], counts: [PaperTab: Int]) -> some View {
        let lengths = tabs.map { TabColumn.labelLength(title: $0.title, count: counts[$0] ?? 0) }
        let addLength = TabColumn.labelLength(title: TabColumn.addLabel, count: 0)
        let removeFolder: ((String) -> Void)? = model.library.canRemoveFolder ? { model.library.removeWikiFolder($0) } : nil
        return PaperTabs(
            layer: layer,
            tabs: tabs,
            active: paper.state.tab,
            color: paper.color(of:),
            count: { counts[$0] ?? 0 },
            stubs: TabColumn.usesStubs(lengths: lengths, addLength: addLength, paperHeight: paper.paperHeight),
            choose: paper.choose,
            addFolder: paper.addFolder,
            removeFolder: removeFolder
        )
        .padding(.top, PaperTabs.Metrics.tabsTop)
    }

    private var sheet: some View {
        FolderPaperView(paper: paper, model: model, window: window)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(PiperTheme.paper)
            .clipShape(RoundedRectangle(cornerRadius: PaperWindow.Metrics.cornerRadius, style: .continuous))
            .paperShadow(focused: paper.marks.feedFocused)
            .foregroundStyle(PiperTheme.paperInk)
    }
}

/// A key on the keyboard, such as esc.
struct KeyCap: View {
    let text: String

    var body: some View {
        Text(text)
            .font(PiperTheme.paperUI(.body, weight: .medium))
            .foregroundStyle(PiperTheme.paperMuted)
            .padding(Metrics.padding)
            .background(PiperTheme.paper, in: RoundedRectangle(cornerRadius: Metrics.radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Metrics.radius, style: .continuous).strokeBorder(PiperTheme.paperRule, lineWidth: Metrics.border))
    }
}

extension KeyCap {
    enum Metrics {
        static let padding = EdgeInsets(top: 2, leading: 7, bottom: 2, trailing: 7)
        static let radius: CGFloat = 7
        static let border: CGFloat = 1
    }
}
