import XCTest
@testable import Piper

@MainActor
final class ViewerRegistryTests: XCTestCase {

    func testAvailableViewersByFileKind() {
        let registry = ViewerRegistry()
        XCTAssertEqual(registry.availableViewers(for: .article(id: "a1")), [.reader, .web])
        XCTAssertEqual(registry.availableViewers(for: .note(id: "n1")), [.editor])
        XCTAssertEqual(registry.availableViewers(for: .note(id: "n2", hasURL: true)), [.reader, .web, .editor])
        XCTAssertEqual(registry.availableViewers(for: .session(id: "s1")), [.chat])
        XCTAssertEqual(registry.availableViewers(for: .browser(id: UUID())), [.browser])
        XCTAssertEqual(registry.availableViewers(for: .sources), [.sources])
        XCTAssertEqual(registry.availableViewers(for: .disk(url: URL(fileURLWithPath: "/tmp/doc.md"))), [.reader, .source])
        XCTAssertEqual(registry.availableViewers(for: .disk(url: URL(fileURLWithPath: "/tmp/page.html"))), [.quickLook, .source])
        XCTAssertEqual(registry.availableViewers(for: .disk(url: URL(fileURLWithPath: "/tmp/photo.png"))), [.quickLook])
    }

    func testPerPaperSelectionOverrideAndClear() {
        let registry = ViewerRegistry()
        let item = PaperItem.article("a1")
        let kind = FileKind.article(id: "a1")

        XCTAssertEqual(registry.viewer(for: item, kind: kind), .reader)
        registry.select(.web, for: item)
        XCTAssertEqual(registry.viewer(for: item, kind: kind), .web)
        // Other items remain unaffected.
        XCTAssertEqual(registry.viewer(for: .article("a2"), kind: .article(id: "a2")), .reader)
        // Invalid viewer for a kind falls back to default.
        registry.select(.chat, for: item)
        XCTAssertEqual(registry.viewer(for: item, kind: kind), .reader)

        registry.select(.web, for: item)
        registry.clear(for: item)
        XCTAssertNil(registry.selection(for: item))
        XCTAssertEqual(registry.viewer(for: item, kind: kind), .reader)
    }
}
