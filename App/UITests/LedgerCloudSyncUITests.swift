import XCTest

final class LedgerCloudSyncUITests: XCTestCase {
    private let env = ProcessInfo.processInfo.environment
    override func setUp() { continueAfterFailure = false }

    @MainActor private func launch(fresh: Bool, route: String? = nil) throws -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-onboarded", "YES", "-AppleLanguages", "(en)", "-AppleLocale", "en_US",
                               "-relayBaseURL", env["E2E_RELAY"] ?? "http://127.0.0.1:3000",
                               "-account-session", try XCTUnwrap(env["E2E_SESSION"], "run through scripts/sim-e2e.sh")]
        if fresh { app.launchArguments.append("-debug-fresh") }
        if let route { app.launchArguments += ["-debug-open", route] }
        app.launch()
        return app
    }

    @MainActor private func newDevice() throws -> XCUIApplication {
        let app = try launch(fresh: true)
        XCTAssertTrue(app.buttons["home-add"].waitForExistence(timeout: 30))
        return app
    }

    @MainActor private func create(_ app: XCUIApplication, ledger: String, expense: String) {
        app.buttons["home-add"].tap()
        app.buttons["home-new-ledger"].tap()
        let name = app.textFields["create-name"]
        XCTAssertTrue(name.waitForExistence(timeout: 10))
        name.tap(); name.typeText(ledger)
        let me = app.textFields["create-my-name"]
        if me.exists { me.tap(); me.typeText("Alice") }
        if app.keyboards.firstMatch.exists { app.typeText("\n") }
        app.buttons["create-confirm"].tap()
        let add = app.buttons["Add Expense"].firstMatch
        XCTAssertTrue(add.waitForExistence(timeout: 15))
        add.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 10))
        app.typeText("12.34")
        let merchant = app.textFields.matching(NSPredicate(format: "placeholderValue == 'Merchant or item'")).firstMatch
        XCTAssertTrue(merchant.waitForExistence(timeout: 5))
        merchant.tap(); merchant.typeText(expense)
        app.buttons["Save"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts[expense].firstMatch.waitForExistence(timeout: 15))
    }

    @MainActor private func settle(_ app: XCUIApplication) {
        XCUIDevice.shared.press(.home)
        app.activate()
        Thread.sleep(forTimeInterval: 4)
    }

    @MainActor private func setCloudSync(_ on: Bool) throws {
        let app = try launch(fresh: false, route: "open-agent-settings")
        let notNow = app.buttons["Not Now"].firstMatch
        if notNow.waitForExistence(timeout: 5) {
            for _ in 0..<3 where notNow.exists { notNow.tap(); Thread.sleep(forTimeInterval: 1) }
        }
        let privacy = app.buttons["settings-privacy"]
        for _ in 0..<6 where !privacy.isHittable { app.swipeUp() }
        XCTAssertTrue(privacy.waitForExistence(timeout: 20))
        privacy.tap()
        let toggle = app.switches["privacy-cloud-sync"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 10))
        if (toggle.value as? String == "1") != on {
            toggle.switches.firstMatch.tap()
            if !on {
                let confirm = app.buttons["Turn Off and Delete from Server"]
                XCTAssertTrue(confirm.waitForExistence(timeout: 5))
                keep(app, "confirm-off")
                confirm.tap()
            }
        }
        let settled = expectation(for: NSPredicate(format: "value == %@", on ? "1" : "0"), evaluatedWith: toggle)
        wait(for: [settled], timeout: 30)
        keep(app, on ? "sync-on" : "sync-off")
    }

    @MainActor private func shows(_ app: XCUIApplication, _ text: String, within timeout: TimeInterval) -> Bool {
        app.staticTexts[text].firstMatch.waitForExistence(timeout: timeout)
    }

    @MainActor private func keep(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "cloud-sync-" + name
        shot.lifetime = .keepAlways
        add(shot)
    }

    @MainActor func testSwitchDecidesWhichLedgersFollowTheAccountToNewDevices() throws {
        try setCloudSync(true)
        let a = try newDevice()
        create(a, ledger: "Synced Trip", expense: "Synced Lunch")
        settle(a)

        let b = try newDevice()
        XCTAssertTrue(shows(b, "Synced Trip", within: 40), "a new device did not restore the ledger while cloud sync was on")
        keep(b, "restored")
        try setCloudSync(false)
        let afterOff = try launch(fresh: false)
        XCTAssertTrue(shows(afterOff, "Synced Trip", within: 20), "turning cloud sync off removed the ledger from this device")
        keep(afterOff, "kept-locally")

        let c = try newDevice()
        create(c, ledger: "Local Trip", expense: "Local Coffee")
        settle(c)
        XCTAssertFalse(shows(c, "Synced Trip", within: 5), "a ledger deleted from the server reached a new device")
        try setCloudSync(true)
        let afterOn = try launch(fresh: false)
        XCTAssertTrue(shows(afterOn, "Local Trip", within: 20))
        settle(afterOn)

        let d = try newDevice()
        XCTAssertTrue(shows(d, "Local Trip", within: 40), "turning cloud sync on did not upload the existing ledger")
        XCTAssertFalse(d.staticTexts["Synced Trip"].firstMatch.exists, "the deleted ledger came back")
        keep(d, "after-on")
    }

    @MainActor func testPrivateLedgerChatIsNotHandedToTheServerWhenSyncIsOff() throws {
        let home = try newDevice()
        create(home, ledger: "Quiet Trip", expense: "Quiet Tea")
        try setCloudSync(false)

        let chat = try launch(fresh: false, route: "open-ledger-chat:Quiet Trip")
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let notifications = springboard.buttons["Don’t Allow"]
        if notifications.waitForExistence(timeout: 5) { notifications.tap() }
        let field = chat.textViews.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 25))
        field.tap()
        field.typeText("Plan a relaxed three-day Kyoto itinerary for Quiet Trip with a time for every stop.")
        chat.buttons["Send to Musubi"].tap()
        let allow = chat.buttons["ai-consent-allow"]
        if allow.waitForExistence(timeout: 5) { allow.tap() }
        XCTAssertTrue(chat.buttons["Stop"].waitForExistence(timeout: 30), "the reply never started")
        XCUIDevice.shared.press(.home)
        Thread.sleep(forTimeInterval: 2.5)
        chat.terminate()
        Thread.sleep(forTimeInterval: 30)

        let reopened = try launch(fresh: false, route: "open-ledger-chat:Quiet Trip")
        XCTAssertTrue(reopened.buttons["Retry"].waitForExistence(timeout: 30), "the turn was finished somewhere instead of stopping on this device")
        XCTAssertTrue(reopened.buttons["Stop"].waitForNonExistence(timeout: 10))
        keep(reopened, "not-handed-off")
    }
}
