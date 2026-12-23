import Testing
@testable import Feeds

struct PageMatcherTests {

    private func matcher(_ urls: String...) -> PageMatcher {
        PageMatcher(urls.map { ArticleLink(articleID: $0, feedID: "f", url: $0) })
    }

    private func matches(_ visit: String, _ matcher: PageMatcher) -> [String] {
        matcher.page(visit).map { matcher.articles(at: $0).map(\.articleID) } ?? []
    }

    @Test(arguments: [
        "https://a.example/post", "http://www.a.example/post/", "https://A.example/post?ref=x&utm_source=y", "https://a.example/post#part"
    ])
    func hostAndPathDecide(_ visit: String) {
        #expect(matches(visit, matcher("https://www.a.example/post/?utm_medium=rss")) == ["https://www.a.example/post/?utm_medium=rss"])
    }

    @Test(arguments: ["https://a.example/post/2", "https://a.example/Post", "https://b.a.example/post", "https://a.example"])
    func anotherPageDoesNotMatch(_ visit: String) {
        #expect(matches(visit, matcher("https://a.example/post")).isEmpty)
    }

    @Test func postsThatDifferOnlyByQueryKeepIt() {
        let matcher = matcher("https://a.example/?p=1", "https://a.example/?p=2", "https://b.example/item?id=1&utm_source=rss",
                              "https://b.example/item?id=2", "https://b.example/about")
        #expect(matches("https://a.example/?p=2&utm_source=x", matcher) == ["https://a.example/?p=2"])
        #expect(matches("https://b.example/item?id=1", matcher) == ["https://b.example/item?id=1&utm_source=rss"])
        #expect(matches("https://b.example/about?from=home", matcher) == ["https://b.example/about"])
        #expect(matcher.page("https://a.example/?p=9") == "a.example?p=9")
        #expect(matcher.page("https://a.example/") == nil)
    }

    @Test func oneQueryPostOfAHomePageKeepsItsQuery() {
        #expect(matches("https://a.example/?p=1", matcher("https://a.example/?p=1")) == ["https://a.example/?p=1"])
    }

    @Test func onlyAWebPageWithAPathIsAPage() {
        let matcher = matcher()
        #expect(matcher.page("https://a.example/") == nil)
        #expect(matcher.page("file:///a/b") == nil)
        #expect(matcher.page("https://a.example/b?q=1") == "a.example/b")
    }
}
