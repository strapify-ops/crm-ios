import XCTest

/// Shared by the checks. Each prints a CHECK line and saves a picture; check.sh shows the lines.
class Checks: XCTestCase {
    static let env = ProcessInfo.processInfo.environment
    let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
    let safari = XCUIApplication(bundleIdentifier: "com.apple.mobilesafari")
    var app = XCUIApplication()
    let port = Checks.env["CRM_PORT"] ?? "5098"
    let dir = "/tmp/crm-check/" + (Checks.env["SIMULATOR_UDID"] ?? "none")
    var crm: String { "http://localhost:" + port }

    override func setUp() {
        continueAfterFailure = true
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
    }

    func launch(_ start: String = "/?__test=1", origin: String? = nil, extra: [String: String] = [:], arguments: [String] = []) {
        if let other = Checks.env["CRM_APP"], !other.isEmpty { app = XCUIApplication(bundleIdentifier: other) } else { app = XCUIApplication() }
        app.launchEnvironment = ["CRM_ORIGIN": origin ?? crm, "CRM_START": start, "CRM_FILES": "http://127.0.0.1:" + port].merging(extra) { $1 }
        app.launchArguments = arguments
        app.launch()
        let allow = springboard.buttons["Allow"]
        if allow.waitForExistence(timeout: 1) { allow.tap() }
    }

    func pause(_ s: Double) { Thread.sleep(forTimeInterval: s) }

    func shot(_ name: String) {
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(dir)/\(name.replacingOccurrences(of: " ", with: "-")).png"))
    }

    /// Looks again and again until `what` is there, so a busy Mac does not fail a check.
    @discardableResult
    func until(_ patience: Double, _ what: () -> Bool) -> Bool {
        let end = Date().addingTimeInterval(patience)
        repeat { if what() { return true }; pause(0.4) } while Date() < end
        return false
    }

    func note(_ name: String, _ text: String) { print("CHECK \(name): \(text)"); shot(name) }

    /// A plain GET to the test CRM.
    @discardableResult
    func ask(_ path: String) -> String {
        let done = expectation(description: path); var answer = "no answer"
        URLSession.shared.dataTask(with: URL(string: crm + path)!) { data, _, _ in
            if let data { answer = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines) }
            done.fulfill()
        }.resume()
        wait(for: [done], timeout: 8)
        return answer
    }

    func text(_ part: String) -> XCUIElement {
        app.webViews.staticTexts.containing(NSPredicate(format: "label CONTAINS[c] %@", part)).firstMatch
    }

    /// The middle of a line of text that is really on screen (web pages also list what is scrolled away).
    func spot(_ part: String) -> XCUICoordinate? {
        let t = text(part)
        guard t.waitForExistence(timeout: 12) else { return nil }
        let screen = app.frame.insetBy(dx: 0, dy: 90)
        for _ in 0..<6 where !screen.contains(CGPoint(x: t.frame.midX, y: t.frame.midY)) { app.swipeUp(velocity: .slow) }
        guard screen.contains(CGPoint(x: t.frame.midX, y: t.frame.midY)) else { return nil }
        return t.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
    }
}
