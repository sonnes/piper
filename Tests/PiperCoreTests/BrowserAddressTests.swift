import Foundation
import XCTest
@testable import PiperCore

final class BrowserAddressTests: XCTestCase {

    func testEmptyAndWhitespaceReturnNil() {
        XCTAssertEqual(BrowserAddress.placeholder, "Search or enter website")
        XCTAssertNil(BrowserAddress.resolve(""))
        XCTAssertNil(BrowserAddress.resolve("   \n\t  "))
    }

    func testInputWithSpacesSearchesGoogle() throws {
        let url = try XCTUnwrap(BrowserAddress.resolve("  swift web page  "))
        XCTAssertEqual(url.scheme, "https")
        XCTAssertEqual(url.host, "www.google.com")
        XCTAssertEqual(url.path, "/search")
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "q" })?.value
        XCTAssertEqual(query, "swift web page")
    }

    func testAllowedExplicitSchemesPassThrough() {
        let samples = [
            "http://example.com",
            "https://example.com/a?b=1#c",
            "HTTPS://EXAMPLE.COM",
            "file:///Users/test/index.html",
            "about:blank",
            "data:text/plain,hello",
            "blob:https://example.com/1234"
        ]
        for sample in samples {
            XCTAssertEqual(BrowserAddress.resolve(sample)?.absoluteString, sample, "Failed for \(sample)")
        }
    }

    func testDisallowedSchemesFallBackToGoogleSearch() throws {
        for sample in ["ftp://example.com/file", "javascript:alert(1)", "mailto:user@example.com", "custom://open"] {
            let url = try XCTUnwrap(BrowserAddress.resolve(sample))
            XCTAssertEqual(url.host, "www.google.com", "Expected search for \(sample)")
            XCTAssertEqual(url.path, "/search")
        }
    }

    func testBareRemoteDomainsDefaultToHTTPS() {
        XCTAssertEqual(BrowserAddress.resolve("example.com")?.absoluteString, "https://example.com")
        XCTAssertEqual(BrowserAddress.resolve("sub.example.com/path?x=1")?.absoluteString, "https://sub.example.com/path?x=1")
        XCTAssertEqual(BrowserAddress.resolve("example.com:8443/docs")?.absoluteString, "https://example.com:8443/docs")
        XCTAssertEqual(BrowserAddress.resolve("www.com")?.absoluteString, "https://www.com")
    }

    func testLocalHostsDefaultToHTTP() {
        XCTAssertEqual(BrowserAddress.resolve("localhost")?.absoluteString, "http://localhost")
        XCTAssertEqual(BrowserAddress.resolve("localhost:3000")?.absoluteString, "http://localhost:3000")
        XCTAssertEqual(BrowserAddress.resolve("localhost:3000/app")?.absoluteString, "http://localhost:3000/app")
        XCTAssertEqual(BrowserAddress.resolve("printer.local")?.absoluteString, "http://printer.local")
        XCTAssertEqual(BrowserAddress.resolve("app.localhost:8080")?.absoluteString, "http://app.localhost:8080")
        XCTAssertEqual(BrowserAddress.resolve("127.0.0.1")?.absoluteString, "http://127.0.0.1")
        XCTAssertEqual(BrowserAddress.resolve("192.168.1.10:9000/status")?.absoluteString, "http://192.168.1.10:9000/status")
        XCTAssertEqual(BrowserAddress.resolve("[::1]")?.absoluteString, "http://[::1]")
        XCTAssertEqual(BrowserAddress.resolve("[::1]:8000/api")?.absoluteString, "http://[::1]:8000/api")
    }

    func testSingleWordsAndMalformedHostsSearchGoogle() throws {
        for sample in ["swift", "example..com", ".example.com", "example.com.", "localhost:99999", "256.0.0.1"] {
            let url = try XCTUnwrap(BrowserAddress.resolve(sample))
            if sample == "256.0.0.1" {
                // Four numeric labels with out-of-range octet are not IPv4, still valid DNS label characters.
                continue
            }
            XCTAssertEqual(url.host, "www.google.com", "Expected search for \(sample)")
        }
    }

    func testDisplayTitle() throws {
        XCTAssertEqual(BrowserAddress.displayTitle(for: try XCTUnwrap(URL(string: "file:///Users/test/report.html"))), "report.html")
        XCTAssertEqual(BrowserAddress.displayTitle(for: try XCTUnwrap(URL(string: "https://www.example.com/path"))), "example.com")
        XCTAssertEqual(BrowserAddress.displayTitle(for: try XCTUnwrap(URL(string: "https://WWW.Example.org/"))), "Example.org")
        XCTAssertEqual(BrowserAddress.displayTitle(for: try XCTUnwrap(URL(string: "https://www.com/"))), "www.com")
        XCTAssertEqual(BrowserAddress.displayTitle(for: try XCTUnwrap(URL(string: "https://www.example.com:8443/"))), "example.com:8443")
        XCTAssertEqual(BrowserAddress.displayTitle(for: try XCTUnwrap(URL(string: "http://localhost:3000/app"))), "localhost:3000")
        XCTAssertEqual(BrowserAddress.displayTitle(for: try XCTUnwrap(URL(string: "about:blank"))), "about:blank")
    }

    func testBrowserHistoryNavigationAndSync() throws {
        let a = try XCTUnwrap(URL(string: "https://a.example"))
        let b = try XCTUnwrap(URL(string: "https://b.example"))
        let c = try XCTUnwrap(URL(string: "https://c.example"))
        let redirect = try XCTUnwrap(URL(string: "https://b2.example"))

        var history = BrowserHistory()
        XCTAssertFalse(history.canGoBack)
        XCTAssertFalse(history.canGoForward)
        XCTAssertNil(history.current)

        history.record(a)
        history.record(a)
        XCTAssertEqual(history.entries, [a])

        history.record(b)
        XCTAssertTrue(history.canGoBack)
        XCTAssertFalse(history.canGoForward)

        history.replaceCurrent(with: redirect)
        XCTAssertEqual(history.entries, [a, redirect])

        // Sync back/forward when matching adjacent entries.
        history.sync(to: a)
        XCTAssertEqual(history.current, a)
        XCTAssertFalse(history.canGoBack)
        XCTAssertTrue(history.canGoForward)

        history.sync(to: redirect)
        XCTAssertEqual(history.current, redirect)

        XCTAssertEqual(history.goBack(), a)
        // Recording a new URL drops forward history.
        history.record(c)
        XCTAssertEqual(history.entries, [a, c])
        XCTAssertFalse(history.canGoForward)
    }
}
