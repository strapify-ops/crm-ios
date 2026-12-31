import XCTest

/// With the keyboard up: what is being typed, and what it is about, must be in view.
final class KeyboardChecks: Checks {
    override func setUp() { super.setUp(); ask("/__reset") }

    var keyboard: CGFloat { app.keyboards.firstMatch.exists ? app.keyboards.firstMatch.frame.minY : app.frame.maxY }

    func report(_ name: String, _ box: XCUIElement) {
        until(7) { app.keyboards.firstMatch.exists }
        pause(1.2)
        let f = box.frame
        note(name, "box \(Int(f.minY)) to \(Int(f.maxY)), keyboard from \(Int(keyboard)): \(f.height > 0 && f.maxY <= keyboard + 1 && f.minY >= 0 ? "in view" : "HIDDEN")")
    }

    func field(_ part: String) -> XCUIElement {
        app.webViews.descendants(matching: .any).matching(NSPredicate(format: "(elementType == 49 OR elementType == 45 OR elementType == 52) AND (placeholderValue CONTAINS[c] %@ OR label CONTAINS[c] %@)", part, part)).firstMatch
    }

    func button(_ part: String) -> XCUIElement { app.webViews.buttons.containing(NSPredicate(format: "label CONTAINS[c] %@", part)).firstMatch }

    /// In points of the screen: the page itself is shorter while somebody types.
    func drag(_ x: Double, _ y: Double, _ by: Double) {
        let from = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: app.frame.width * x, dy: y))
        from.press(forDuration: 0.05, thenDragTo: from.withOffset(CGVector(dx: 0, dy: by)), withVelocity: 400, thenHoldForDuration: 0.2)
        pause(0.5)
    }

    func test1Stock() {
        launch()
        guard spot("Swipe me") != nil else { return note("stock", "NO LIST") }
        button("Stock").tap()
        report("stock", field("SKU"))
    }

    func test2Reply() {
        launch()
        guard let row = spot("Broken clasp") else { return note("reply", "NO ROW") }
        row.tap()
        let box = app.webViews.textViews.firstMatch
        guard box.waitForExistence(timeout: 12) else { return note("reply", "NO REPLY BOX") }
        pause(1.5)
        let last = app.webViews.staticTexts.containing(NSPredicate(format: "label CONTAINS 'where is my order'")).firstMatch
        note("reply before", "last message \(last.exists && last.frame.maxY < box.frame.minY && last.frame.minY > 0 ? "in view" : "OUT OF VIEW")")
        box.tap()
        report("reply", box)
        app.typeText("Hi Chris,\nthank you for the photos.\nWe send a new clasp today.\n\nKind regards")
        report("reply typed", box)
        // One tap on the conversation, right of a photo, closes the keyboard; the end of it is still there.
        app.webViews.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.62, dy: 0.36)).tap()
        note("reply closed", "keyboard closed: \(until(4) { !app.keyboards.firstMatch.exists })")
        // So does one on the text of the email, which is a page inside the page.
        box.tap(); until(7) { app.keyboards.firstMatch.exists }; pause(1)
        let text = app.webViews.staticTexts.containing(NSPredicate(format: "label CONTAINS 'my strap broke'")).firstMatch
        for _ in 0..<9 where !(text.exists && text.frame.minY > app.frame.height * 0.2 && text.frame.maxY < keyboard - 150) {
            drag(0.66, app.frame.height > 700 ? 230 : 130, 110)
        }
        shot("email text")
        guard text.exists else { return note("email tapped", "NO TEXT") }
        text.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        note("email tapped", "text at \(Int(text.frame.minY)), keyboard closed: \(until(4) { !app.keyboards.firstMatch.exists })")
    }

    /// The tap that closes the keyboard does only that: the page grows at the same moment, and what slides under
    /// the finger (here a photo) must not be opened by it.
    func test8TapBeside() {
        launch()
        guard let row = spot("Broken clasp") else { return note("tap beside", "NO ROW") }
        row.tap()
        let box = app.webViews.textViews.firstMatch
        guard box.waitForExistence(timeout: 12) else { return note("tap beside", "NO REPLY BOX") }
        pause(1.5)
        let viewer = app.webViews.descendants(matching: .any).matching(NSPredicate(format: "label == 'Full size'")).firstMatch
        var closed = 0, opened = 0, rounds = 0
        for y in [0.36, 0.42, 0.5, 0.36, 0.42, 0.5, 0.36, 0.42] {
            box.tap(); until(7) { app.keyboards.firstMatch.exists }; pause(0.8)
            app.webViews.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.62, dy: y)).tap()
            rounds += 1
            if until(4, { !app.keyboards.firstMatch.exists }) { closed += 1 }
            pause(0.5)
            if viewer.exists {
                opened += 1
                if opened == 1 { shot("tap beside opened") }
                app.webViews.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.08, dy: app.frame.height > 700 ? 0.11 : 0.06)).tap(); pause(0.8)
            }
        }
        note("tap beside", "\(rounds) taps: keyboard closed \(closed) times, a photo opened \(opened) times")
    }

    /// The conversation scrolls while a reply is being written, wherever the finger starts.
    func test6Scroll() {
        launch()
        guard let row = spot("Broken clasp") else { return note("scroll", "NO ROW") }
        row.tap()
        let box = app.webViews.textViews.firstMatch
        guard box.waitForExistence(timeout: 12) else { return note("scroll", "NO REPLY BOX") }
        pause(1)
        let text = app.webViews.staticTexts.containing(NSPredicate(format: "label CONTAINS 'my strap broke'")).firstMatch
        for typing in [false, true] {
            if typing { box.tap(); until(7) { app.keyboards.firstMatch.exists }; pause(1) }
            for (x, by) in [(0.3, -60.0), (0.66, -60.0), (0.3, 60.0), (0.66, 60.0)] {
                let before = text.frame.minY
                drag(x, app.frame.height > 700 ? 260 : 170, by)      // the conversation lies higher on a folded Duo
                print("CHECK scroll \(typing ? "typing" : "reading") at \(x) by \(Int(by)): text \(Int(before)) -> \(Int(text.frame.minY)), keyboard \(app.keyboards.firstMatch.exists)")
            }
        }
        shot("scroll")
    }

    /// The search box on top of the templates, over a long reply and the keyboard.
    func test7Templates() {
        launch()
        guard let row = spot("Broken clasp") else { return note("templates", "NO ROW") }
        row.tap(); pause(2)
        app.webViews.textViews.firstMatch.tap(); until(7) { app.keyboards.firstMatch.exists }
        app.typeText("One\ntwo\nthree\nfour\nfive\nsix\nseven")
        button("Insert response template").tap()
        report("templates over a long reply", field("Search templates"))
        launch()
        guard spot("Swipe me") != nil else { return note("templates", "NO LIST") }
        button("New email").tap(); pause(1.5); shot("new email window")
        let own = app.webViews.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'Insert response template'"))
        (own.allElementsBoundByIndex.last { $0.isHittable } ?? own.firstMatch).tap()
        report("templates in a new email", field("Search templates"))
    }

    func test3Search() {
        launch()
        guard spot("Swipe me") != nil else { return note("search", "NO LIST") }
        field("Search messages").tap()
        report("search", field("Search messages"))
    }

    func test4NewEmail() {
        launch()
        guard spot("Swipe me") != nil else { return note("new email", "NO LIST") }
        button("New email").tap(); pause(1.5); shot("new email window")
        let body = app.webViews.textViews.allElementsBoundByIndex.last { $0.isHittable }
        guard let body else { return note("new email", "NO BOX") }
        body.tap()
        report("new email", body)
    }

    /// A long ordinary page: a box low on the screen comes up above the keyboard, a tap on nothing closes it.
    func test5LongForm() {
        launch("/__form?__test=1")
        let boxes = app.webViews.textFields
        guard boxes.firstMatch.waitForExistence(timeout: 12) else { return note("long form", "NO BOXES") }
        pause(1)
        let low = boxes.allElementsBoundByIndex.last { $0.frame.maxY < app.frame.maxY - 60 }
        guard let low else { return note("long form", "NO BOX LOW ON THE SCREEN") }
        let name = low.label
        low.tap()
        report("long form \(name)", low)
        app.webViews.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.97, dy: 0.5)).tap()
        note("long form closed", "keyboard closed: \(until(4) { !app.keyboards.firstMatch.exists })")
    }
}
