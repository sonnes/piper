import AppKit
import WebKit
import XCTest
@testable import Piper

/// Loads the reader page in an offscreen web view and reads the messages that it sends to Piper.
@MainActor
final class ReaderPageTests: XCTestCase {

    private final class Messages: NSObject, WKScriptMessageHandler {
        var received: [[String: Any]] = []
        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            if let body = message.body as? [String: Any] { received.append(body) }
        }
    }

    private var window: NSWindow!
    private var view: WKWebView!
    private let messages = Messages()

    override func setUp() async throws {
        let configuration = WKWebViewConfiguration()
        configuration.userContentController.add(messages, name: "piper")
        view = WKWebView(frame: NSRect(x: 0, y: 0, width: 712, height: 800), configuration: configuration)
        window = NSWindow(contentRect: NSRect(x: -10_000, y: -10_000, width: 712, height: 800),
                          styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView?.addSubview(view)
        let page = try XCTUnwrap(PiperTheme.resources.url(forResource: "reader", withExtension: "html"))
        view.loadFileURL(page, allowingReadAccessTo: page.deletingLastPathComponent())
        try await waitFor("The page is ready.") { self.messages.received.contains { $0["action"] as? String == "ready" } }
        _ = try await view.evaluateJavaScript("""
        window.piper.render({ site: "harbor.example", title: "Tide Tables", byline: ["Mara Vale"],
          blocks: [{ kind: "paragraph", text: "The tide turns twice a day at the harbor mouth." }] })
        """)
    }

    override func tearDown() async throws {
        window.close()
    }

    /// Before the fix, the page called a function that did not exist, so a
    /// failed load showed an empty page in place of its message.
    func testAFailedLoadShowsItsMessage() async throws {
        _ = try await view.evaluateJavaScript("""
        window.piper.message("Cannot Read Article", "The site refused the request.")
        """)
        let title = try await view.evaluateJavaScript("document.querySelector('#article .message b')?.textContent ?? ''") as? String
        XCTAssertEqual(title, "Cannot Read Article")
        XCTAssertFalse(messages.received.contains { $0["action"] as? String == "error" })
    }

    func testALetterThatThePageDoesNotUseGoesToThePaper() async throws {
        _ = try await view.evaluateJavaScript("""
        document.body.dispatchEvent(new KeyboardEvent('keydown', { key: 't', bubbles: true }))
        """)
        try await waitFor("The page sends T to the paper.") {
            self.messages.received.contains { $0["action"] as? String == "key" && $0["key"] as? String == "t" }
        }
    }
}
