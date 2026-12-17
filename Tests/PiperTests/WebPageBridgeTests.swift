import XCTest
@testable import Piper

/// Reads the samples of `web/test/fixtures`. The Vitest file
/// `web/test/bridge.test.ts` checks the editor samples against the types of
/// `web/src/bridge.ts`.
final class WebPageBridgeTests: XCTestCase {
    private let fixtures = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("web/test/fixtures")

    private func samples(_ name: String) throws -> [Any] {
        let data = try Data(contentsOf: fixtures.appendingPathComponent(name))
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [Any])
    }

    func testEachEditorMessageSampleDecodes() throws {
        let messages: [EditorMessage] = try samples("editor-messages.json").map { try WebPageBridge.decode($0) }
        XCTAssertEqual(Array(messages.prefix(7)), [
            .ready,
            .change(path: "Tea.md", text: "# Tea\n\nGreen tea.\n"),
            .link(kind: .url, target: "https://example.com/tea"),
            .link(kind: .wiki, target: "Matcha#Shade"),
            .image(path: "Tea.md", type: "image/png", data: "iVBORw0KGgo="),
            .lossy(path: "Tea.md", reasons: ["link titles"]),
            .error(message: "TypeError: null is not an object")
        ])
        XCTAssertTrue(messages.dropFirst(7).allSatisfy { $0 == .ignored })
    }

    func testEachEditorCallEncodesAsItsSample() throws {
        let fonts: [WikiReadingFont] = [.mono, .serif, .sans]
        let appearances: [WikiReadingAppearance] = [.system, .light, .dark]
        let themes = WikiReadingTheme.allCases.indices.map { index in
            EditorTheme(theme: WikiReadingTheme.allCases[index], font: fonts[index], size: 16 + 2 * Double(index),
                        appearance: appearances[index])
        }
        let open = EditorOpenRequest(
            path: "Tea/Green tea.md", text: "---\ntitle: Green tea\n---\nLess caffeine than [[Matcha]].\n", mode: "rich",
            wikiTargets: [EditorOpenRequest.WikiTarget(path: "Tea/Matcha.md", target: "Tea/Matcha", title: "Matcha")],
            header: "May 1, 2026 · 1 min read · Saved", title: "Green tea")
        let data = try Data(contentsOf: fixtures.appendingPathComponent("editor-calls.json"))
        let sample = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let encodedOpen = try JSONSerialization.jsonObject(with: JSONEncoder().encode(open)) as? NSDictionary
        let encodedThemes = try JSONSerialization.jsonObject(with: JSONEncoder().encode(themes)) as? NSArray
        XCTAssertEqual(encodedOpen, sample["open"] as? NSDictionary)
        XCTAssertEqual(encodedThemes, sample["themes"] as? NSArray)
    }

    func testEachReaderPageMessageSampleDecodes() throws {
        let raw = try samples("reader-messages.json")
        let decoded: [ReaderPageMessage] = raw.compactMap { try? WebPageBridge.decode($0) }
        XCTAssertEqual(decoded, [
            .ready,
            .key("t"),
            .position(block: 3, progress: 0.42),
            .link(try XCTUnwrap(URL(string: "https://example.com/tides"))),
            .error(message: "TypeError: null is not an object"),
            .mark(.capture(text: "twice a day"))
        ])
    }

    func testAnUnknownActionIsIgnoredOrRejected() throws {
        XCTAssertEqual(try WebPageBridge.decode(["action": "rename"]) as EditorMessage, .ignored)
        XCTAssertThrowsError(try WebPageBridge.decode(["action": "rename"]) as ReaderPageMessage)
    }

    func testACallPassesEachArgumentAsJSON() throws {
        let title: String? = nil
        XCTAssertEqual(try WebPageBridge.script("header", ["May 1 · Saved", title]), #"window.piper.header("May 1 · Saved", null)"#)
        XCTAssertEqual(try WebPageBridge.script("scroll", [40.0]), "window.piper.scroll(40)")
    }
}
