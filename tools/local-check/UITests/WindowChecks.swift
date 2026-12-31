import XCTest

/// What opens over the page: nothing may be under the clock or past an edge. The pictures are the result.
final class WindowChecks: Checks {
    func button(_ part: String) -> XCUIElement { app.webViews.buttons.matching(NSPredicate(format: "label CONTAINS[c] %@", part)).firstMatch }

    /// serve.py opens one of the page's windows by its id: /?__show=...
    func windows(_ ids: [String]) {
        for id in ids {
            launch("/?__test=1&__show=" + id)
            _ = app.webViews.firstMatch.waitForExistence(timeout: 10); _ = text("Swipe me").waitForExistence(timeout: 10); pause(1.6)
            note("window " + id, "ready")
        }
    }

    func test1Windows() { windows(["x-modal", "w-modal", "rp-modal", "discount-modal"]) }
    func test2Windows() { windows(["changelog-modal", "outbox-modal", "eo-modal", "partsorder-modal"]) }

    func test3InATicket() {
        ask("/__reset"); launch()
        guard let row = spot("Broken clasp") else { return note("in a ticket", "NO ROW") }
        row.tap(); pause(2.5)
        button("Snooze").tap(); pause(0.8); note("snooze menu", "open")
        app.webViews.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.8)).tap(); pause(0.6)
        button("Actions").tap(); pause(0.8); note("actions", "open")
        button("Actions").tap(); pause(0.6)
        button("Mark up").tap(); pause(2.5); note("mark up", "open")
        pause(3); shot("mark up later")
    }

    func test4FullScreenAndDrawer() {
        ask("/__reset"); launch()
        guard let row = spot("Broken clasp") else { return note("full screen", "NO ROW") }
        row.tap(); pause(2.5)
        button("Full screen").tap(); pause(1.5); note("full screen email", "open")
        launch()
        guard let again = spot("Broken clasp") else { return note("drawer", "NO ROW") }
        again.tap(); pause(2)
        button("Customer and orders").tap(); pause(1.5); note("customer drawer", "open")
        app.webViews.buttons["Close"].firstMatch.tap(); pause(1)
        note("close the drawer", "closed: \(!text("Link to a customer").isHittable)")
    }

    func test5LongPress() {
        ask("/__reset"); launch()
        guard let row = spot("Swipe me") else { return note("long press", "NO ROW") }
        row.press(forDuration: 0.9); pause(0.8)
        note("long press menu", "iOS's own Copy bar: \(app.menuItems["Copy"].exists || springboard.menuItems["Copy"].exists)")
        app.webViews.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.86)).tap(); pause(0.8)
        app.webViews.buttons["Folders"].firstMatch.tap(); pause(1)
        note("folders at rest", "open")
    }
}
