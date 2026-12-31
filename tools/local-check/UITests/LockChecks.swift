import XCTest

/// The app lock. check.sh sees to it that Face ID (or Touch ID) is set up in the simulator.
final class LockChecks: Checks {
    /// What the simulator's "Matching Face" menu does.
    func face(_ ok: Bool) {
        for kind in ["pearl", "fingerTouch"] {
            CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
                CFNotificationName("com.apple.BiometricKit_Sim.\(kind).\(ok ? "match" : "nomatch")" as CFString), nil, nil, true)
        }
    }

    var locked: Bool { app.staticTexts["CRM is locked"].exists }
    /// The question itself is iOS's, not the app's.
    var asked: Bool { springboard.buttons["Cancel"].firstMatch.exists || springboard.staticTexts.matching(NSPredicate(format: "label CONTAINS[c] 'Face ID' OR label CONTAINS[c] 'Touch ID'")).firstMatch.exists }

    /// Sets the box in Settings and answers the question.
    func set(_ on: Bool, _ name: String) {
        launch("/settings?__test=1")
        pause(1.5); if locked { face(true); pause(1.5) }
        let box = app.webViews.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS[c] 'Lock the app with' AND (elementType == 40 OR elementType == 12)")).firstMatch
        guard box.waitForExistence(timeout: 12) else { note(name, "NO SWITCH IN SETTINGS"); return }
        for _ in 0..<8 where box.frame.maxY > app.frame.height - 120 { app.swipeUp(velocity: .slow) }
        print("CHECK \(name) label: \(box.label), was \(box.value ?? "?")")
        guard "\(box.value ?? "?")" != (on ? "1" : "0") else { return }
        box.tap(); pause(1.5); shot(name + " question")
        let allow = springboard.buttons["Allow"].firstMatch; if allow.exists { allow.tap(); pause(1) }     // "may this app use Face ID"
        face(true); pause(2)
        note(name, "is now \(box.value ?? "?")")
    }

    func test1Lock() {
        set(false, "lock before"); set(true, "lock on")
        XCUIDevice.shared.press(.home); pause(1.5); app.activate(); pause(1.5)
        note("lock back at once", "locked: \(locked)")
        launch()
        pause(2); note("lock opened again", "locked: \(locked), asked: \(asked)")
        face(false); pause(2.5); shot("lock wrong face")
        // Saying no must leave it locked and quiet, not ask again and again.
        let cancel = springboard.buttons["Cancel"].firstMatch
        if cancel.exists { cancel.tap() }
        pause(3); note("lock cancelled", "locked: \(locked), asked again: \(asked)")
        if springboard.buttons["Cancel"].firstMatch.exists { springboard.buttons["Cancel"].firstMatch.tap(); pause(2) }
        if app.buttons["Unlock"].exists { app.buttons["Unlock"].tap(); pause(1.5) }
        face(true); pause(2.5)
        note("lock unlocked", "locked: \(locked), inbox: \(text("Swipe me").exists)")
        set(false, "lock off")
        launch(); pause(2)
        note("lock gone", "locked: \(locked), inbox: \(text("Swipe me").waitForExistence(timeout: 8))")
    }
}
