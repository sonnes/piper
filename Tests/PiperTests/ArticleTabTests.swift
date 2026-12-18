import XCTest
@testable import Piper

final class ArticleTabTests: XCTestCase {
    @MainActor func testEachSiteOpensInTheTabLastChosenForIt() throws {
        let (model, cleanup) = try makeModel()
        defer { cleanup() }
        let blog = URL(string: "https://WWW.Blog.example/post")!

        XCTAssertEqual(model.articleTabs.tab(for: "a1", url: blog), .reader)
        model.articleTabs.choose(.web, for: "a1", url: blog)
        XCTAssertEqual(model.articleTabs.tab(for: "a1", url: blog), .web)
        XCTAssertEqual(model.articleTabs.openingTab(for: URL(string: "https://blog.example/other")!), .web)
        XCTAssertEqual(model.articleTabs.openingTab(for: URL(string: "https://news.example/story")!), .reader)

        let restored = AppModel(databaseURL: URL(fileURLWithPath: model.library.wikiPath).appendingPathComponent("piper.sqlite"),
                                wikiPath: model.library.wikiPath, preferences: preferences)
        XCTAssertEqual(restored.articleTabs.openingTab(for: URL(string: "https://blog.example/third")!), .web)

        restored.articleTabs.choose(.reader, for: "a1", url: blog)
        XCTAssertEqual(restored.articleTabs.openingTab(for: URL(string: "https://blog.example/third")!), .reader)
    }

    @MainActor func testEachArticleKeepsItsOwnTab() throws {
        let (model, cleanup) = try makeModel()
        defer { cleanup() }
        let first = URL(string: "https://one.example/a")!
        let second = URL(string: "https://two.example/b")!
        model.articleTabs.keep(for: "1", url: first)
        model.articleTabs.keep(for: "2", url: second)

        model.articleTabs.choose(.web, for: "1", url: first)

        XCTAssertEqual(model.articleTabs.tab(for: "1", url: first), .web)
        XCTAssertEqual(model.articleTabs.tab(for: "2", url: second), .reader)
    }

    @MainActor func testAClosedArticleForgetsItsTab() throws {
        let (model, cleanup) = try makeModel()
        defer { cleanup() }
        let first = URL(string: "https://forget.example/a")!
        let second = URL(string: "https://forget.example/b")!
        model.articleTabs.choose(.web, for: "1", url: first)
        model.articleTabs.choose(.reader, for: "2", url: second)
        XCTAssertEqual(model.articleTabs.tab(for: "1", url: first), .web)

        model.articleTabs.forget("1")
        XCTAssertEqual(model.articleTabs.tab(for: "1", url: first), .reader)
    }

    private var preferences: UserDefaults!

    @MainActor private func makeModel() throws -> (AppModel, () -> Void) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let suite = "ArticleTabTests." + UUID().uuidString
        preferences = UserDefaults(suiteName: suite)
        let model = AppModel(databaseURL: root.appendingPathComponent("piper.sqlite"),
                             wikiPath: root.path, preferences: preferences)
        return (model, {
            UserDefaults().removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: root)
        })
    }
}
