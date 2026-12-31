import XCTest

/// Notifications, as the CRM sends them. check.sh pushes one when a check asks for it.
final class NoticeChecks: Checks {
    override func setUp() { super.setUp(); ask("/__reset") }

    /// Asks check.sh for a push about this ticket and returns its banner.
    func push(_ ticket: String) -> XCUIElement? {
        try? ticket.write(toFile: dir + "/push-now", atomically: true, encoding: .utf8)
        let banner = springboard.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH 'NotificationShortLookView' OR label CONTAINS 'Where is my order'")).firstMatch
        if banner.waitForExistence(timeout: 12) { return banner }
        try? springboard.debugDescription.write(toFile: dir + "/springboard.txt", atomically: true, encoding: .utf8)
        return nil
    }

    func press(_ button: String, on ticket: String, picture: String) {
        guard let banner = push(ticket) else { return note(picture, "NO BANNER") }
        shot(picture + " banner")
        banner.press(forDuration: 1.2); pause(0.8)
        let b = springboard.buttons[button].firstMatch
        guard b.waitForExistence(timeout: 4) else { return note(picture, "NO \(button) BUTTON") }
        shot(picture + " buttons")
        let before = ask("/__state/" + ticket)
        b.tap()
        let failed = springboard.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Not resolved' OR label CONTAINS 'Not snoozed'")).firstMatch
        until(15) { ask("/__state/" + ticket) != before || failed.exists }
        note(picture, "says it failed: \(failed.exists), ticket \(ask("/__state/" + ticket))")
    }

    /// The app is closed, not just in the background: iOS starts it for the button alone.
    func test1ResolveWhileClosed() {
        launch(); _ = spot("Swipe me"); app.terminate(); pause(0.5)
        press("Mark resolved", on: "swipe", picture: "notice resolve")
    }

    func test2SnoozeInBackground() {
        launch(); _ = spot("Swipe me"); springboard.activate(); pause(1)
        press("Snooze 1 hour", on: "swipe", picture: "notice snooze")
    }

    /// A tap opens the ticket in the page that is already there.
    func test3TapOpensTicket() {
        launch(); _ = spot("Ticket number 1"); springboard.activate(); pause(1)
        guard let banner = push("email") else { return note("notice tap", "NO BANNER") }
        banner.tap()
        until(12) { text("clasp on my strap broke").exists }
        note("notice tap", "ticket open: \(text("clasp on my strap broke").exists)")
    }

    /// Signed out: the button must say that it did not work.
    func test4SignedOut() {
        ask("/__signout/1"); defer { ask("/__signout/0") }
        press("Mark resolved", on: "swipe", picture: "notice signed out")
    }
}
