import PiperCore
import SwiftUI

/// The Reader tab of an article: the reader page, with Show Web Page when it does not load.
struct ReaderTabPage: View {
    let model: AppModel
    let state: ArticleLoader.State
    let url: URL
    /// The title that the page shows while the article loads.
    let title: String?
    let perform: (ReaderAction) -> Void
    let showWebPage: () -> Void
    @Environment(\.attachReaderPage) private var attachReaderPage

    var body: some View {
        ReaderPageView(messages: model.messages, state: state,
                       placeholder: ReaderPlaceholder(site: Site(url)?.key ?? url.absoluteString, title: title),
                       perform: perform, attach: attachReaderPage)
            .overlay(alignment: .bottom) {
                if case .failed = state {
                    Button("Show Web Page", action: showWebPage)
                        .padding(.bottom, TabIslandMetrics.clearance + Metrics.webPageButtonMargin)
                }
            }
    }
}

extension EnvironmentValues {
    /// Receives the reader page of a paper, so that the paper can send keys to it and scroll it.
    @Entry var attachReaderPage: (WebPageBridge) -> Void = { _ in }
}

extension ReaderTabPage {
    enum Metrics {
        /// The space between the Show Web Page button and the tabs under it.
        static let webPageButtonMargin: CGFloat = 16
    }
}
