import XCTest

/// iPhone Duo, opened and folded. Needs Xcode 27.3 or later (the hinge) and an iPhone Duo simulator.
final class FoldChecks: Checks {
    override func setUp() { super.setUp(); ask("/__reset") }

    @MainActor
    func turn(_ degrees: CGFloat) {
        guard let hinge = XCUIDevice.shared.hinge else { return print("CHECK hinge: this simulator has none") }
        hinge.angle = degrees * .pi / 180
        pause(2.5)
    }

    func size() -> String { "app \(Int(app.frame.width))x\(Int(app.frame.height))" }

    func picture(_ name: String, _ text: String) {
        print("CHECK \(name): \(text), \(size())")
        try? app.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(dir)/\(name.replacingOccurrences(of: " ", with: "-")).png"))
    }

    func openTicket() {
        spot("Broken clasp")?.tap()
        until(12) { app.webViews.textViews.firstMatch.exists }
        pause(1)
    }

    func type() {
        app.webViews.textViews.firstMatch.tap()
        until(7) { app.keyboards.firstMatch.exists }
        pause(1.5)
    }

    @MainActor
    func test1Opened() {
        print("CHECK hinge before: \(XCUIDevice.shared.hinge.map { Int($0.angle * 180 / .pi) } ?? -1) degrees")
        turn(180)
        launch()
        picture("open inbox", "list: \(spot("Swipe me") != nil)")
        openTicket()
        picture("open ticket", "in app")
        type()
        picture("open typing", "keyboard from \(Int(app.keyboards.firstMatch.frame.minY))")
    }

    @MainActor
    func test2Sideways() {
        turn(180)
        launch(); _ = spot("Swipe me")
        XCUIDevice.shared.orientation = .landscapeLeft; pause(2)
        picture("open sideways inbox", "in app")
        openTicket()
        picture("open sideways ticket", "in app")
        type()
        picture("open sideways typing", "keyboard from \(Int(app.keyboards.firstMatch.frame.minY))")
        XCUIDevice.shared.orientation = .portrait; pause(1)
    }

    /// Opening and folding the phone with a ticket open and a reply begun: nothing is lost.
    @MainActor
    func test3FoldWhileWriting() {
        turn(0)
        launch(); openTicket(); type()
        app.typeText("Half a reply")
        picture("folded writing", "in app")
        turn(180)
        picture("then opened", "reply kept: \((app.webViews.textViews.firstMatch.value as? String ?? "").contains("Half a reply"))")
        turn(0)
        picture("then folded", "reply kept: \((app.webViews.textViews.firstMatch.value as? String ?? "").contains("Half a reply"))")
    }
}
