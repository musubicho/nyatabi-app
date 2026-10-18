import XCTest

class DeviceGroupUITestCase: XCTestCase {
    let env = ProcessInfo.processInfo.environment
    var tag: String { env["E2E_TAG"] ?? "G" }
    let trip = "大阪 · 在路上"
    var springboard: XCUIApplication { XCUIApplication(bundleIdentifier: "com.apple.springboard") }
    override func setUp() { continueAfterFailure = false }

    func launch(fresh: Bool = false, arguments: [String] = []) throws -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-onboarded", "YES", "-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-developer.enabled", "YES",
                               "-debug.aiSource", "cloud", "-ai.enabled", "YES", "-footprint.introShown", "YES",
                               "-relayBaseURL", try XCTUnwrap(env["E2E_RELAY"], "run through scripts/group-device-e2e.sh"),
                               "-account-session", try XCTUnwrap(env["E2E_SESSION"]), "-account-provider", "apple"]
            + (fresh ? ["-debug-fresh"] : []) + arguments
        app.launch()
        allowSystemAlerts()
        let ready = app.descendants(matching: .any).matching(NSPredicate(format: "identifier IN {'home-add', 'ledger-group-chat'}")).firstMatch
        XCTAssertTrue(ready.waitForExistence(timeout: 30), "neither home nor the trip appeared")
        return app
    }

    func allowSystemAlerts() {
        for label in ["Allow", "Allow While Using App"] where springboard.buttons[label].waitForExistence(timeout: 2) {
            springboard.buttons[label].tap()
        }
    }

    func text(_ app: XCUIApplication, _ fragment: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", fragment)).firstMatch
    }

    func openTrip(_ app: XCUIApplication) {
        if app.buttons["ledger-group-chat"].exists { return }
        let name = app.staticTexts[trip].firstMatch
        XCTAssertTrue(name.waitForExistence(timeout: 60), "the trip never reached this phone")
        name.tap()
    }

    func openChat(_ app: XCUIApplication) {
        openTrip(app)
        let row = app.buttons["ledger-group-chat"]
        for attempt in 0..<12 where !(row.exists && row.isHittable) {
            guard !row.waitForExistence(timeout: attempt == 0 ? 5 : 1) || !row.isHittable else { break }
            if attempt < 6 { app.swipeDown(velocity: .fast) } else { app.swipeUp() }
        }
        XCTAssertTrue(row.waitForExistence(timeout: 60), "no group chat row on the trip page")
        row.tap()
        XCTAssertTrue(app.collectionViews["group-chat-list"].waitForExistence(timeout: 10))
    }

    func type(_ app: XCUIApplication, _ value: String) {
        let field = app.textViews["composer.input"]
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        if !field.hasFocus { field.tap() }
        field.typeText(value)
    }

    func mention(_ app: XCUIApplication, _ name: String) {
        type(app, "@")
        let chip = app.buttons[name]
        XCTAssertTrue(chip.waitForExistence(timeout: 5), "no mention suggestion for \(name)")
        chip.tap()
    }

    // The keyboard can still be sliding in after typing, which moves the composer under a tap aimed at its old frame.
    func send(_ app: XCUIApplication) {
        let button = app.buttons["Send"]
        XCTAssertTrue(button.waitForExistence(timeout: 5))
        var frame = button.frame
        for _ in 0..<20 {
            Thread.sleep(forTimeInterval: 0.3)
            if button.frame == frame { break }
            frame = button.frame
        }
        button.tap()
    }

    func delivered(_ app: XCUIApplication, _ fragment: String) {
        XCTAssertTrue(text(app, fragment).waitForExistence(timeout: 15), "\(fragment) never showed up")
        XCTAssertTrue(app.descendants(matching: .any)["group-sending"].waitForNonExistence(timeout: 60), "still sending")
        XCTAssertFalse(app.buttons["group-failed"].exists, "the send failed")
    }

    func menu(on fragment: String, in app: XCUIApplication, choose item: String) {
        let bubble = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", fragment)).firstMatch
        XCTAssertTrue(bubble.waitForExistence(timeout: 10))
        bubble.press(forDuration: 1.2)
        let action = app.buttons[item].firstMatch
        XCTAssertTrue(action.waitForExistence(timeout: 5), "no \(item) in the message menu")
        action.tap()
    }

    func keep(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
}
