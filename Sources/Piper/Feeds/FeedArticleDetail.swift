import Feeds
import Notes
import PiperCore
import SwiftUI

/// An article in a reader paper, showing either the Reader or Web tab.
struct FeedArticleDetail: View {
    @Bindable var model: AppModel
    let article: Article

    @State private var loader = ArticleLoader()
    @Environment(\.paperDesk) private var desk

    private var url: URL? { URL(string: article.url) }

    var body: some View {
        if let url {
            let tab = model.articleTabs.tab(for: article.id, url: url)
            Group {
                switch tab {
                case .web:
                    articleWebView(for: url)
                case .reader:
                    ReaderTabPage(model: model, state: loader.state, url: url, title: article.title,
                                  perform: perform, showWebPage: { model.articleTabs.choose(.web, for: article.id, url: url) })
                        .onAppear { load(url) }
                        .onChange(of: url) { _, next in load(next) }
                        .onDisappear { loader.cancel() }
                }
            }
            .background(PiperTheme.paper)
            .overlay(alignment: .bottom) {
                TabIsland(selection: Binding(
                    get: { model.articleTabs.tab(for: article.id, url: url) },
                    set: { tab in
                        model.articleTabs.choose(tab, for: article.id, url: url)
                        desk?.viewers.select(tab == .web ? .web : .reader, for: .article(article.id))
                    }
                ), cardPresented: model.sessionPresentation == .card)
            }
            .onAppear {
                model.articleTabs.keep(for: article.id, url: url)
            }
            .onChange(of: tab) { oldTab, newTab in
                if oldTab == .web, newTab != .web {
                    desk?.browsers.release(.article(article.id))
                }
            }
        } else {
            EmptyPane(title: "Cannot Read Article", detail: "The article has no valid link.")
        }
    }

    @ViewBuilder private func articleWebView(for url: URL) -> some View {
        if let page = desk?.browsers.page(for: .article(article.id), initialURL: url) {
            BrowserView(page: page).id(article.id)
        } else {
            EmptyPane(title: "Browser Unavailable")
        }
    }

    private func load(_ url: URL) {
        let cached: String?
        do {
            cached = try model.notes.pageText(for: url) ?? article.contentText
        } catch {
            model.messages.report(error)
            cached = article.contentText
        }
        loader.load(url, title: article.title, pageText: cached)
    }

    private func perform(_ action: ReaderAction) {
        if case .capture(let text) = action {
            do {
                let note = try model.notes.add(body: text)
                model.messages.showCapture("Saved to \(note.folder)")
            } catch {
                model.messages.report(error)
            }
        }
    }
}


