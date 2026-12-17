import XCTest
@testable import Piper

final class TweetCaptureTests: XCTestCase {

    func testIsTweetURLMatchesStatusURLsOnSupportedHosts() throws {
        let valid = [
            "https://x.com/alice/status/1234567890",
            "https://www.x.com/alice/status/1234567890",
            "https://mobile.x.com/alice/status/1234567890",
            "https://twitter.com/alice/status/1234567890",
            "https://www.twitter.com/alice/status/1234567890",
            "https://mobile.twitter.com/alice/status/1234567890",
            "https://x.com/i/web/status/1234567890",
            "https://x.com/alice/status/1234567890/photo/1?s=20",
            "http://TWITTER.COM/alice/STATUS/42"
        ]
        for raw in valid {
            let url = try XCTUnwrap(URL(string: raw))
            XCTAssertTrue(TweetCapture.isTweetURL(url), "Expected tweet URL: \(raw)")
        }
    }

    func testIsTweetURLRejectsProfilesAndOtherDomains() throws {
        let invalid = [
            "https://x.com/alice",
            "https://twitter.com/home",
            "https://x.com/alice/status/",
            "https://x.com/alice/status/abc",
            "https://example.com/alice/status/1234567890",
            "https://notx.com/alice/status/1234567890",
            "file:///x.com/alice/status/1234567890"
        ]
        for raw in invalid {
            let url = try XCTUnwrap(URL(string: raw))
            XCTAssertFalse(TweetCapture.isTweetURL(url), "Expected non-tweet URL: \(raw)")
        }
    }

    func testOEmbedURLEncodesTargetAndOmitsScript() throws {
        let tweet = try XCTUnwrap(URL(string: "https://x.com/alice/status/123?s=20&t=abc"))
        let endpoint = try XCTUnwrap(TweetCapture.oEmbedURL(for: tweet))
        XCTAssertTrue(endpoint.absoluteString.hasPrefix("https://publish.twitter.com/oembed?url=https%3A%2F%2Fx.com%2Falice%2Fstatus%2F123"))
        XCTAssertTrue(endpoint.absoluteString.hasSuffix("&omit_script=true"))

        let components = try XCTUnwrap(URLComponents(url: endpoint, resolvingAgainstBaseURL: false))
        XCTAssertEqual(components.queryItems?.first(where: { $0.name == "url" })?.value, tweet.absoluteString)
        XCTAssertEqual(components.queryItems?.first(where: { $0.name == "omit_script" })?.value, "true")

        let nonTweet = try XCTUnwrap(URL(string: "https://example.com/post"))
        XCTAssertNil(TweetCapture.oEmbedURL(for: nonTweet))
    }

    func testParseOEmbedDecodesAndStripsHTML() throws {
        let json = """
        {
            "author_name": "Alice",
            "author_url": "https://twitter.com/alice",
            "html": "<blockquote class=\\"twitter-tweet\\"><p lang=\\"en\\">Hello &amp; <b>world</b><br>line two</p>&mdash; Alice (@alice) <script async src=\\"https://platform.twitter.com/widgets.js\\"></script></blockquote>"
        }
        """
        let parsed = try XCTUnwrap(TweetCapture.parseOEmbed(Data(json.utf8)))
        XCTAssertEqual(parsed.authorName, "Alice")
        XCTAssertEqual(parsed.authorURL, "https://twitter.com/alice")
        XCTAssertTrue(parsed.html.contains("<blockquote"))
        XCTAssertEqual(parsed.text, "Hello & world line two — Alice (@alice)")
        XCTAssertEqual(parsed.authorsJSON, "[{\"name\":\"Alice\",\"url\":\"https:\\/\\/twitter.com\\/alice\"}]")
    }

    func testParseOEmbedRejectsMalformedOrEmptyHTML() {
        XCTAssertNil(TweetCapture.parseOEmbed(Data("not json".utf8)))
        XCTAssertNil(TweetCapture.parseOEmbed(Data("{}".utf8)))
        XCTAssertNil(TweetCapture.parseOEmbed(Data("{\"html\": \"   \"}".utf8)))
    }
}
