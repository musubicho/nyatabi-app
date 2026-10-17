import XCTest

// Driven by verification/server-upgrade/run.py against the real relay and disposable Postgres database.
final class ServerUpgradeUITests: XCTestCase {
    private let env = ProcessInfo.processInfo.environment

    func testRealRelayVersionPolicy() throws {
        continueAfterFailure = false
        let phase = try XCTUnwrap(env["UPGRADE_PHASE"])
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US",
                               "-relayBaseURL", try XCTUnwrap(env["E2E_RELAY"]),
                               "-account-session", try XCTUnwrap(env["E2E_SESSION"])]
        if phase == "baseline" { app.launchArguments += ["-debug-fresh", "-onboarded", "YES"] }
        app.launch()
        let alert = app.alerts["Update Nyatabi"]
        if ["blocked", "higher", "reblocked"].contains(phase) {
            XCTAssertTrue(alert.waitForExistence(timeout: 25), "new server requirement must be announced")
            XCTAssertTrue(alert.buttons["Update"].exists)
            keep(app, phase + "-alert")
            alert.buttons["Continue with Local Features"].tap()
        } else {
            XCTAssertTrue(app.buttons["home-profile"].waitForExistence(timeout: 25))
            XCTAssertFalse(alert.waitForExistence(timeout: 3))
        }

        switch phase {
        case "baseline":
            XCUIDevice.shared.press(.home)
            app.activate()
            app.buttons["home-add"].tap()
            app.buttons["home-new-ledger"].tap()
            let name = app.textFields["create-name"]
            XCTAssertTrue(name.waitForExistence(timeout: 10))
            name.tap(); name.typeText("Upgrade Acceptance")
            let me = app.textFields["create-my-name"]
            if me.exists { me.tap(); me.typeText("Alice") }
            if app.keyboards.firstMatch.exists { app.typeText("\n") }
            app.buttons["create-confirm"].tap()
            addExpense(app, merchant: "Before Version Gate", amount: "12.34")
            foreground(app)
            keep(app, "01-baseline-synced")
        case "blocked":
            openLedger(app)
            XCTAssertTrue(app.staticTexts["Before Version Gate"].firstMatch.waitForExistence(timeout: 10))
            addExpense(app, merchant: "Saved While Blocked", amount: "5.67")
            keep(app, "03-local-expense-while-blocked")
            XCUIDevice.shared.press(.home)
            app.activate()
            XCTAssertFalse(alert.waitForExistence(timeout: 4), "ignore must survive foreground")
            app.terminate()
            app.launch()
            XCTAssertTrue(app.buttons["home-profile"].waitForExistence(timeout: 20))
            XCTAssertFalse(alert.waitForExistence(timeout: 4), "ignore must survive relaunch")
            settings(app, blocked: true, name: "04-settings-online-paused")
        case "higher":
            settings(app, blocked: true, name: phase + "-settings")
        case "reblocked":
            openLedger(app)
            addExpense(app, merchant: "Saved Before App Upgrade", amount: "8.90")
            keep(app, "reblocked-pending-expense")
            app.terminate()
            app.launch()
            settings(app, blocked: true, name: phase + "-settings")
        case "rollback", "upgraded":
            XCUIDevice.shared.press(.home)
            app.activate()
            openLedger(app)
            XCTAssertTrue(app.staticTexts["Before Version Gate"].firstMatch.waitForExistence(timeout: 10))
            XCTAssertTrue(app.staticTexts["Saved While Blocked"].firstMatch.exists)
            if phase == "upgraded" { XCTAssertTrue(app.staticTexts["Saved Before App Upgrade"].firstMatch.exists) }
            addExpense(app, merchant: phase == "upgraded" ? "After App Upgrade" : "After Policy Rollback", amount: "2.22")
            foreground(app)
            keep(app, phase + "-local-data-preserved")
            app.terminate()
            app.launch()
            XCTAssertTrue(app.buttons["home-profile"].waitForExistence(timeout: 20))
            XCTAssertFalse(alert.waitForExistence(timeout: 3))
            settings(app, blocked: false, name: phase + "-settings-restored")
        default: XCTFail("unknown phase: \(phase)")
        }
    }

    private func foreground(_ app: XCUIApplication) {
        XCUIDevice.shared.press(.home)
        app.activate()
        // Keep the app alive for its ordinary account-resume and socket upload; the host asserts database convergence.
        sleep(3)
    }

    private func openLedger(_ app: XCUIApplication) {
        let ledger = app.staticTexts["Upgrade Acceptance"].firstMatch
        XCTAssertTrue(ledger.waitForExistence(timeout: 15))
        ledger.tap()
        XCTAssertTrue(app.buttons["Add Expense"].firstMatch.waitForExistence(timeout: 15))
    }

    private func addExpense(_ app: XCUIApplication, merchant: String, amount: String) {
        let add = app.buttons["Add Expense"].firstMatch
        XCTAssertTrue(add.waitForExistence(timeout: 15))
        add.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 10))
        app.typeText(amount)
        let field = app.textFields.matching(NSPredicate(format: "placeholderValue == 'Merchant or item'")).firstMatch
        field.tap(); field.typeText(merchant)
        app.buttons["Save"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts[merchant].firstMatch.waitForExistence(timeout: 15))
    }

    private func settings(_ app: XCUIApplication, blocked: Bool, name: String) {
        XCTAssertTrue(app.buttons["home-profile"].waitForExistence(timeout: 15))
        app.buttons["home-profile"].tap()
        let update = app.buttons["settings-server-update"]
        if blocked { XCTAssertTrue(update.waitForExistence(timeout: 10)) }
        else { XCTAssertFalse(update.waitForExistence(timeout: 3)) }
        keep(app, name)
    }

    private func keep(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
        let tree = XCTAttachment(string: app.debugDescription)
        tree.name = name + "-accessibility"
        tree.lifetime = .keepAlways
        add(tree)
    }
}
