import Feeds
import Notes
import PiperCore
import SwiftUI

/// An article in a reader paper, showing either the Reader or Web tab.
struct FeedArticleDetail: View {
    @Bindable var model: AppModel
    let article: Article

    @State private var loader = ArticleLoader()

    private var url: URL? { URL(string: article.url) }

    var body: some View {
        if let url {
            let tab = model.articleTabs.tab(for: article.id, url: url)
            Group {
                switch tab {
                case .web:
                    NoteWebReader(url: url, notes: model.notes)
                case .reader:
                    ReaderTabPage(model: model, state: loader.state, url: url, title: article.title,
                                  perform: perform, showWebPage: { model.articleTabs.choose(.web, for: article.id, url: url) })
                        .onAppear { load(url) }
                        .onChange(of: url) { _, next in load(next) }
                }
            }
            .background(PiperTheme.paper)
            .overlay(alignment: .bottom) {
                TabIsland(selection: Binding(
                    get: { model.articleTabs.tab(for: article.id, url: url) },
                    set: { model.articleTabs.choose($0, for: article.id, url: url) }
                ), cardPresented: model.sessionPresentation == .card)
            }
            .onAppear {
                model.articleTabs.keep(for: article.id, url: url)
            }
        } else {
            EmptyPane(title: "Cannot Read Article", detail: "The article has no valid link.")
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
                model.messages.show("Saved to \(note.folder)")
            } catch {
                model.messages.report(error)
            }
        }
    }
}
