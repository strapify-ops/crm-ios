import XCTest

/// Links, files and questions (the /__shell page of serve.py), and a CRM that does not answer.
final class ShellChecks: Checks {
    func whereAmI() -> String {
        if safari.state == .runningForeground { return "SAFARI" }
        if app.state != .runningForeground { return "OTHER APP" }
        var s = "in app"
        for b in ["Done", "Close", "Share", "Print", "Try again", "Back to where I was", "Cancel", "OK", "Unlock"] where app.buttons[b].exists { s += " [\(b)]" }
        if app.alerts.count > 0 { s += " alert:" + app.alerts.firstMatch.label }
        let texts = app.staticTexts.allElementsBoundByIndex.prefix(4).map { $0.label }
        return s + " | " + texts.joined(separator: " / ")
    }

    func say(_ name: String) { print("CHECK \(name): \(whereAmI())"); shot(name) }

    func press(_ name: String) {
        let link = app.webViews.links[name], button = app.webViews.buttons[name]
        XCTAssertTrue(link.waitForExistence(timeout: 12) || button.waitForExistence(timeout: 4), name)
        (link.exists ? link : button).tap()
    }

    func check(_ name: String, wait: Double = 1.5) {
        safari.terminate()
        launch("/__shell?__test=1")
        press(name)
        pause(wait)
        say(name)
    }

    /// Something of our own must open over the page, and close again.
    func opens(_ name: String) {
        safari.terminate()
        launch("/__shell?__test=1")
        press(name)
        until(14) { closeButton != nil || safari.state == .runningForeground }
        pause(1)
        say(name)
        leave()
    }

    // A page sheet has Done; Apple's file viewer has a cross (called differently from one iOS to the next).
    var closeButton: XCUIElement? {
        [app.buttons["Done"], app.buttons["Close"], app.buttons["QLOverlayDoneButtonAccessibilityIdentifier"]].first { $0.exists }?.firstMatch
    }

    /// Done always brings the page back, still where it was.
    func leave() {
        guard let button = closeButton else { return print("CHECK close: NO CLOSE BUTTON") }
        button.tap()
        until(5) { closeButton == nil }
        print("CHECK after closing: \(whereAmI())")
    }

    func test1Files() { for n in ["own pdf link", "customer file link", "open after wait"] { opens(n) } }
    func test2Windows() { for n in ["own page link", "blob window", "blob download"] { opens(n) } }

    func test3Questions() {
        check("ask a question", wait: 1.5)
        if app.alerts.buttons["OK"].exists { app.alerts.textFields.firstMatch.typeText(" yes"); app.alerts.buttons["OK"].tap(); pause(1); say("question answered") }
        check("confirm", wait: 1.5)
        if app.alerts.buttons["OK"].exists { app.alerts.buttons["OK"].tap(); pause(1); say("confirm answered") }
        opens("email as pdf")
        check("buzz", wait: 1)
    }

    /// The CRM restarts for an update, then answers again: the app opens by itself.
    func test4Update() {
        ask("/__down/1"); launch()
        until(12) { app.buttons["Try again"].exists }
        say("CRM being updated")
        ask("/__down/0")
        note("after the update", "inbox by itself: \(until(14) { text("Swipe me").exists })")
    }

    func test5NoServer() {
        launch("/", origin: "http://localhost:5999")
        until(12) { app.buttons["Try again"].exists }
        say("server unreachable")
    }

    func test6KilledPage() {
        launch("/__shell?__test=1", extra: ["CRM_KILL_AFTER": "4"]); pause(9)
        say("page killed by iOS")
    }
}
