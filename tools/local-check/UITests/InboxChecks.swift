import XCTest

/// The real CRM page inside the app. Every check starts from fresh tickets.
final class InboxChecks: Checks {
    override func setUp() { super.setUp(); ask("/__reset") }

    func drag(_ from: XCUICoordinate, _ dx: CGFloat, _ dy: CGFloat = 2) {
        from.press(forDuration: 0.06, thenDragTo: from.withOffset(CGVector(dx: dx, dy: dy)), withVelocity: 420, thenHoldForDuration: 0.05)
    }

    func test1Swipe() {
        launch()
        guard let row = spot("Swipe me") else { return note("swipe", "NO ROW") }
        shot("inbox")
        drag(row, 34); pause(0.7)
        note("short swipe", "row stays: \(text("Swipe me").exists), menu: \(text("Snooze until").exists), ticket \(ask("/__state/swipe"))")
        drag(row, 170); pause(0.8)
        note("swipe right", "snooze menu: \(app.webViews.buttons.containing(NSPredicate(format: "label CONTAINS[c] 'tomorrow'")).firstMatch.exists)")
        // A tap beside the menu closes it and does nothing else (it is right on top of a ticket).
        app.webViews.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.45, dy: 0.8)).tap(); pause(1)
        note("tap beside the menu", "still the list: \(text("Swipe me").exists), menu: \(text("Snooze until").exists)")
        // From the right of the row, as a thumb does: the name sits too far left for a full swipe.
        guard let again = spot("Swipe me")?.withOffset(CGVector(dx: 150, dy: 8)) else { return note("swipe left", "NO ROW") }
        drag(again, -190); pause(1.4)
        note("swipe left", "row gone: \(!text("Swipe me").exists), Undo: \(app.webViews.buttons["Undo"].exists), ticket \(ask("/__state/swipe"))")
        guard app.webViews.buttons["Undo"].exists else { return }
        app.webViews.buttons["Undo"].tap(); pause(2)
        note("after Undo", "row back: \(text("Swipe me").exists), ticket \(ask("/__state/swipe"))")
    }

    /// Scrolling must still scroll, and pulling at the top refreshes.
    func test2PullAndScroll() {
        launch()
        guard let row = spot("Swipe me") else { return note("pull", "NO ROW") }
        let from = row.withOffset(CGVector(dx: 0, dy: 20))
        from.press(forDuration: 0.05, thenDragTo: from.withOffset(CGVector(dx: 4, dy: 250)), withVelocity: 600, thenHoldForDuration: 0.6)
        shot("pull let go"); pause(1.5)
        note("after pull", "row there: \(text("Swipe me").exists)")
        let low = app.webViews.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.8))
        low.press(forDuration: 0.02, thenDragTo: low.withOffset(CGVector(dx: 14, dy: -330)), withVelocity: 900, thenHoldForDuration: 0)
        pause(1)
        note("after scroll", "first row at \(Int(text("Swipe me").frame.minY)), ticket \(ask("/__state/swipe"))")
    }

    func test3Ticket() {
        launch()
        guard let row = spot("Broken clasp") else { return note("ticket", "NO ROW") }
        row.tap(); pause(2.5)
        note("ticket", "photos: \(app.webViews.images.count)")
        let pdf = text("size-guide")
        for _ in 0..<4 where !pdf.isHittable { app.swipeDown() }
        pdf.tap(); let began = Date()
        pause(1.4); shot("pdf opening")
        let open = until(15) { app.buttons["Share"].exists }
        note("pdf from a ticket", "viewer: \(open) after \(Int(Date().timeIntervalSince(began))) s")
    }

    func test4Settings() {
        launch("/settings?__test=1", arguments: ["-apnsDeviceToken", "ab12cd34"])
        _ = text("Settings").waitForExistence(timeout: 10); pause(1)
        note("settings top", "in app")
        let label = text("Show notifications on this device")
        for _ in 0..<14 where !label.isHittable { app.swipeUp(velocity: 1400) }
        pause(1.2)
        note("settings switches", "notifications: \(text("this phone will be alerted").exists ? "On" : "not on"), lock: \(text("Lock the app with").exists)")
    }

    func test5Shortcut() {
        launch(); _ = spot("Swipe me")
        springboard.activate(); pause(1.5)
        let icon = springboard.icons["CRM test"].firstMatch
        for _ in 0..<5 where !icon.isHittable { springboard.swipeLeft(); pause(0.6) }
        guard icon.isHittable else { return note("shortcut", "icon not found") }
        icon.press(forDuration: 1.3); pause(0.8)
        shot("icon menu")
        let item = springboard.buttons["Check stock"].firstMatch
        guard item.waitForExistence(timeout: 3) else { return note("shortcut", "no Check stock in the icon menu") }
        item.tap(); pause(3)
        note("shortcut", "in app: \(app.state == .runningForeground)")
    }

    /// iOS gives the first tap to whatever hovering would reveal. Here every single tap must do its job.
    func test6FirstTap() {
        launch()
        guard spot("Swipe me") != nil else { return note("first tap", "NO LIST") }
        let web = app.webViews.firstMatch
        let circle = web.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 28, dy: text("Swipe me").frame.midY - web.frame.minY + 6))
        circle.tap(); pause(0.8)
        note("tap the circle", "ticket selected: \(text("1 selected").exists)")
        circle.tap(); pause(0.8)
        app.webViews.buttons["Folders"].firstMatch.tap(); pause(1)
        let category = text("TEST Returns")
        for _ in 0..<4 where !category.isHittable { drag(web.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.7)), 0, -220); pause(0.5) }
        shot("folders")
        category.tap(); pause(1.5)
        note("tap a category", "folders closed: \(!category.isHittable)")
        app.webViews.buttons["Folders"].firstMatch.tap(); pause(1); shot("folder open")
    }

    func test7MessageButtons() {
        launch()
        guard let row = spot("Broken clasp") else { return note("first tap", "NO ROW") }
        row.tap(); pause(2.5)
        let message = text("where is my order"), task = button("Create a task from this message")
        note("ticket opened", "message buttons hidden: \(!task.exists)")
        message.tap(); pause(0.8)
        note("tap a message", "its buttons: \(task.exists && task.isHittable)")
        button("Pin this message").tap(); pause(1.5)
        note("tap pin", "pinned: \(button("Unpin").exists)")
        message.tap(); pause(0.8)
        note("tap the message again", "buttons gone: \(!task.exists)")
        // A long one, in its middle: the buttons come to the finger.
        let middle = app.webViews.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.42))
        drag(middle, 0, 120); pause(0.6); middle.tap(); pause(0.8)
        note("tap a long message", "its buttons: \(task.exists && task.isHittable)")
        button("Insert response template").tap(); pause(1.5); shot("templates")
        app.typeText("photos"); pause(0.8)
        text("TEST Photos received").tap(); pause(1.2)
        note("tap a template", "in the reply: \((app.webViews.textViews.firstMatch.value as? String ?? "").contains("Thank you for the photos"))")
    }

    func button(_ part: String) -> XCUIElement { app.webViews.buttons.matching(NSPredicate(format: "label CONTAINS[c] %@", part)).firstMatch }
}
