import XCTest
@testable import Piper

final class PiperSaveRequestTests: XCTestCase {

    func testParsesValidURLWithTitleAndText() throws {
        let url = try XCTUnwrap(URL(string: "piper://save?url=https%3A%2F%2Fexample.com%2Fpost%3Fa%3D1%26b%3D2&title=Hello%20World&text=Selected%20quote"))
        let request = try XCTUnwrap(PiperSaveRequest.parse(url))
        XCTAssertEqual(request.url.absoluteString, "https://example.com/post?a=1&b=2")
        XCTAssertEqual(request.title, "Hello World")
        XCTAssertEqual(request.text, "Selected quote")
    }

    func testAcceptsCaseInsensitiveSchemeAndHost() throws {
        let url = try XCTUnwrap(URL(string: "PIPER://SAVE?url=http%3A%2F%2Fexample.com%2F"))
        let request = try XCTUnwrap(PiperSaveRequest.parse(url))
        XCTAssertEqual(request.url.absoluteString, "http://example.com/")
        XCTAssertNil(request.title)
        XCTAssertNil(request.text)
    }

    func testTreatsEmptyAndWhitespaceTitleAndTextAsNil() throws {
        let url = try XCTUnwrap(URL(string: "piper://save?url=https%3A%2F%2Fexample.com&title=%20%20%0A&text="))
        let request = try XCTUnwrap(PiperSaveRequest.parse(url))
        XCTAssertNil(request.title)
        XCTAssertNil(request.text)
    }

    func testRejectsMissingOrInvalidURLs() throws {
        let invalid = [
            "piper://save",
            "piper://save?title=OnlyTitle",
            "piper://save?url=",
            "piper://save?url=%20%20",
            "piper://save?url=javascript%3Aalert(1)",
            "piper://save?url=file%3A%2F%2F%2Fetc%2Fpasswd",
            "piper://save?url=ftp%3A%2F%2Fexample.com%2Ffile",
            "piper://save?url=http%3A%2F%2F",
            "piper://open?url=https%3A%2F%2Fexample.com",
            "https://save?url=https%3A%2F%2Fexample.com"
        ]
        for raw in invalid {
            let url = try XCTUnwrap(URL(string: raw), "Invalid test URL: \(raw)")
            XCTAssertNil(PiperSaveRequest.parse(url), "Expected nil for \(raw)")
        }
    }

    func testBookmarkletIsSingleLineJavaScript() {
        XCTAssertTrue(PiperBookmarklet.script.hasPrefix("javascript:"))
        XCTAssertFalse(PiperBookmarklet.script.contains("\n"))
        XCTAssertTrue(PiperBookmarklet.script.contains("piper://save?url="))
    }
}
