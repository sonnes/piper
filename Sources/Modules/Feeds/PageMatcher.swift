import Foundation
import PiperCore
@_exported import struct PiperDatabase.ArticleLink

/// Finds the articles that a page of a browser shows.
///
/// A page matches an article when the host and the path are equal, without `www.`,
/// the query, and a last slash. Some sites give each post the same path and another
/// query, such as `?p=123`. A page at such a path keeps its query.
public struct PageMatcher: Sendable {

    // MARK: - Properties

    /// The host and path of the posts that differ only by their query.
    private let queryPaths: Set<String>
    private let articles: [String: [ArticleLink]]

    // MARK: - Initialization

    public init(_ links: [ArticleLink]) {
        let addresses = links.compactMap { link in Address(link.url).map { (link, $0) } }
        var queries: [String: Set<String>] = [:]
        for (_, address) in addresses { queries[address.path, default: []].insert(address.query) }
        let queryPaths = Set(queries.filter { path, queries in
            queries.count > 1 || (!path.contains("/") && queries != [""])
        }.keys)
        self.queryPaths = queryPaths
        var articles: [String: [ArticleLink]] = [:]
        for (link, address) in addresses {
            guard let page = address.page(queryPaths: queryPaths) else { continue }
            articles[page, default: []].append(link)
        }
        self.articles = articles
    }

    // MARK: - Matching

    /// The host and path of a web address, and its query if the posts of the site need it.
    /// Nil for the home page of a site.
    public func page(_ url: String) -> String? {
        Address(url)?.page(queryPaths: queryPaths)
    }

    /// The articles at a page. Two feeds can hold the same post.
    public func articles(at page: String) -> [ArticleLink] {
        articles[page] ?? []
    }

    private struct Address {
        /// The host and the path. It has no slash for a home page.
        let path: String
        /// The query without the parameters that only track the reader.
        let query: String

        init?(_ url: String) {
            guard let parsed = URL(string: url), parsed.isWeb, let site = Site(parsed),
                  let parts = URLComponents(url: parsed, resolvingAgainstBaseURL: true) else { return nil }
            var path = parts.percentEncodedPath
            while path.hasSuffix("/") { path.removeLast() }
            self.path = site.key + path
            query = (parts.percentEncodedQueryItems ?? []).filter { !$0.name.hasPrefix("utm_") }
                .map { $0.name + ($0.value.map { "=" + $0 } ?? "") }.joined(separator: "&")
        }

        func page(queryPaths: Set<String>) -> String? {
            if queryPaths.contains(path), !query.isEmpty { return path + "?" + query }
            return path.contains("/") ? path : nil
        }
    }
}
