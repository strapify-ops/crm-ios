import XCTest

/// The CRM's other pages: nothing under the clock, nothing cut off. The pictures are the result.
final class PageChecks: Checks {
    override func setUp() { super.setUp(); ask("/__reset") }

    func test1Pages() {
        for path in ["/orders", "/returns", "/exchanges", "/address-check", "/playbook", "/quotes"] { open(path) }
    }

    func test2MorePages() {
        for path in ["/stock-waitlist", "/suppliers", "/bundles", "/settings"] { open(path) }
    }

    func open(_ path: String) {
        launch(path + "?__test=1")
        until(8) { app.webViews.staticTexts.count > 3 }
        pause(1.2)
        note("page " + path.dropFirst().replacingOccurrences(of: "/", with: "-"), "in app")
    }
}
