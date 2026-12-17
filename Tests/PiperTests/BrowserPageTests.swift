import Foundation
import WebKit
import XCTest
@testable import Piper

@MainActor
final class BrowserPageTests: XCTestCase {

    func testClampZoom() {
        XCTAssertEqual(BrowserPage.clampZoom(0.1), 0.5)
        XCTAssertEqual(BrowserPage.clampZoom(0.5), 0.5)
        XCTAssertEqual(BrowserPage.clampZoom(1.0 + 0.1 + 0.2), 1.3)
        XCTAssertEqual(BrowserPage.clampZoom(3.5), 3.0)
    }

    func testIsCancellation() {
        XCTAssertTrue(BrowserPage.isCancellation(CancellationError()))
        XCTAssertTrue(BrowserPage.isCancellation(NSError(domain: NSURLErrorDomain, code: NSURLErrorCancelled)))
        XCTAssertTrue(BrowserPage.isCancellation(NSError(domain: "WebKitErrorDomain", code: 102)))
        XCTAssertTrue(BrowserPage.isCancellation(
            WebPage.NavigationError.failedProvisionalNavigation(NSError(domain: NSURLErrorDomain, code: NSURLErrorCancelled))
        ))
        XCTAssertFalse(BrowserPage.isCancellation(NSError(domain: NSURLErrorDomain, code: NSURLErrorNotConnectedToInternet)))
    }

    func testInitialStateAndLazyLoading() throws {
        let blank = BrowserPage(initialURL: nil)
        XCTAssertTrue(blank.isEditingAddress)
        XCTAssertFalse(blank.hasURL)
        XCTAssertFalse(blank.isLoading)
        blank.close()

        let url = try XCTUnwrap(URL(string: "https://example.com"))
        let page = BrowserPage(initialURL: url)
        XCTAssertFalse(page.isEditingAddress)
        XCTAssertTrue(page.hasURL)
        XCTAssertEqual(page.currentURL, url)
        XCTAssertEqual(page.displayTitle, "example.com")
        // Has not started loading until markVisible() is called.
        XCTAssertFalse(page.isLoading)
        page.close()
    }

    func testRegistryReusesAndReleasesPages() {
        let registry = BrowserRegistry()
        let id = BrowserPageID.paper(UUID())
        let first = registry.page(for: id, initialURL: nil)
        let second = registry.page(for: id, initialURL: nil)
        XCTAssertTrue(first === second)
        registry.release(id)
        XCTAssertNil(registry.existingPage(for: id))
    }
}
