import XCTest

final class AIToggleUITests: XCTestCase {
    @MainActor func testLongPressTurnsOffAIUntilSettingsTurnsItBackOn() throws {
        continueAfterFailure = false
        let app = launch(["-debug-seed"])
        let bar = app.buttons["composer-notice"]
        XCTAssertTrue(bar.waitForExistence(timeout: 15))
        XCTAssertFalse(app.textViews["composer.input"].exists, "Signed out, the sign-in bar replaces the composer")
        attach(app, "home-signed-out")
        bar.press(forDuration: 1.2)
        let turnOff = app.buttons["Turn Off AI"]
        XCTAssertTrue(turnOff.waitForExistence(timeout: 5), "long press shows no menu")
        attach(app, "home-bar-menu")
        turnOff.tap()
        let alert = app.alerts.firstMatch
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        alert.buttons["Turn Off"].tap()
        XCTAssertTrue(bar.waitForNonExistence(timeout: 5))
        attach(app, "home-ai-off")
        app.buttons["home-profile"].tap()
        let toggle = app.switches["ai-enabled"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        XCTAssertEqual(toggle.value as? String, "0")
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        XCTAssertEqual(toggle.value as? String, "1")
        app.navigationBars["Settings"].swipeDown(velocity: .fast)
        XCTAssertTrue(bar.waitForExistence(timeout: 5), "Turning AI back on restores the sign-in bar")
    }

    @MainActor func testSignInScreenTurnsOffAIAndKeepsManualEntry() throws {
        continueAfterFailure = false
        let app = launch(["-debug-seed", "-debug-open", "open-ledger"])
        let bar = app.buttons["composer-notice"]
        XCTAssertTrue(bar.waitForExistence(timeout: 15))
        attach(app, "ledger-signed-out")
        bar.tap()
        let link = app.buttons["login-turn-off-ai"]
        XCTAssertTrue(link.waitForExistence(timeout: 10), "the sign-in screen has no turn-off link")
        attach(app, "login-turn-off-link")
        link.tap()
        app.alerts.firstMatch.buttons["Turn Off"].tap()
        XCTAssertTrue(app.staticTexts["login-title"].waitForNonExistence(timeout: 10), "turning off did not close the sign-in screen")
        XCTAssertTrue(bar.waitForNonExistence(timeout: 5))
        XCTAssertFalse(app.textViews["composer.input"].exists)
        XCTAssertTrue(app.buttons["Add Expense"].exists)
        attach(app, "ledger-ai-off")
    }

    @MainActor private func launch(_ extra: [String]) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-debug-fresh", "-onboarded", "YES", "-account-signed-out", "-relayBaseURL", "http://127.0.0.1:9",
                               "-AppleLanguages", "(en)", "-AppleLocale", "en_US"] + extra
        app.launch()
        return app
    }

    @MainActor private func attach(_ app: XCUIApplication, _ name: String) {
        let capture = XCTAttachment(screenshot: app.screenshot())
        capture.name = name
        capture.lifetime = .keepAlways
        add(capture)
    }
}
