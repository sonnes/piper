import Feeds
import Foundation
import PiperCore

/// The decoded payload of X/Twitter's public oEmbed endpoint.
struct TweetOEmbed: Equatable, Sendable {
    let authorName: String?
    let authorURL: String?
    let html: String
    let text: String

    /// JSON array encoding the author for `ArticleRecord.authors`, or nil when absent.
    var authorsJSON: String? {
        guard let name = authorName, !name.isEmpty else { return nil }
        var entry: [String: String] = ["name": name]
        if let authorURL, !authorURL.isEmpty { entry["url"] = authorURL }
        guard let data = try? JSONSerialization.data(withJSONObject: [entry], options: [.sortedKeys]) else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }
}

/// Recognizes tweet status URLs and fetches their text via public oEmbed.
enum TweetCapture {
    /// Maximum time to wait for the oEmbed response before saving only the URL.
    static let timeout: TimeInterval = 5

    private static let hosts: Set<String> = [
        "x.com", "www.x.com", "mobile.x.com",
        "twitter.com", "www.twitter.com", "mobile.twitter.com"
    ]

    private static let queryValueAllowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))

    /// Returns true for `http`/`https` links on `x.com` or `twitter.com`
    /// (with optional `www.` or `mobile.`) whose path contains `/status/<digits>`.
    static func isTweetURL(_ url: URL) -> Bool {
        guard url.isWeb, let host = url.host?.lowercased(), hosts.contains(host) else {
            return false
        }
        let segments = url.pathComponents.filter { $0 != "/" }
        for (index, segment) in segments.enumerated() where segment.lowercased() == "status" {
            let next = index + 1
            guard next < segments.count else { continue }
            let id = segments[next]
            if !id.isEmpty, id.allSatisfy({ $0.isASCII && $0.isNumber }) {
                return true
            }
        }
        return false
    }

    /// Returns the public oEmbed URL for a tweet status URL.
    static func oEmbedURL(for url: URL) -> URL? {
        guard isTweetURL(url),
              let encoded = url.absoluteString.addingPercentEncoding(withAllowedCharacters: queryValueAllowed) else {
            return nil
        }
        return URL(string: "https://publish.twitter.com/oembed?url=\(encoded)&omit_script=true")
    }

    /// Decodes `author_name`, `author_url`, and `html` from an oEmbed JSON payload.
    static func parseOEmbed(_ data: Data) -> TweetOEmbed? {
        guard let payload = try? JSONDecoder().decode(Payload.self, from: data),
              let html = trimmed(payload.html) else {
            return nil
        }
        return TweetOEmbed(
            authorName: trimmed(payload.authorName),
            authorURL: trimmed(payload.authorURL),
            html: html,
            text: stripHTML(html)
        )
    }

    /// Fetches oEmbed metadata for a tweet. Returns nil on any failure or non-200 status.
    static func fetchOEmbed(for url: URL, session: URLSession = .shared) async -> TweetOEmbed? {
        guard let endpoint = oEmbedURL(for: url) else { return nil }
        var request = URLRequest(url: endpoint)
        request.timeoutInterval = timeout
        do {
            let (data, response) = try await session.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
            return parseOEmbed(data)
        } catch {
            return nil
        }
    }
}

// MARK: - Private

private extension TweetCapture {
    struct Payload: Decodable {
        let authorName: String?
        let authorURL: String?
        let html: String?

        enum CodingKeys: String, CodingKey {
            case authorName = "author_name"
            case authorURL = "author_url"
            case html
        }
    }

    static func stripHTML(_ html: String) -> String {
        let withoutScripts = html.replacingOccurrences(
            of: "<script[^>]*>[\\s\\S]*?</script>",
            with: " ",
            options: [.regularExpression, .caseInsensitive]
        )
        let withoutTags = withoutScripts.replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
        return withoutTags.decodingHTMLEntities()
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func trimmed(_ value: String?) -> String? {
        guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else {
            return nil
        }
        return value
    }
}
