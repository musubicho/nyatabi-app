import XCTest

final class DeviceOwnershipUITests: XCTestCase {
    private let env = ProcessInfo.processInfo.environment
    private var tag: String { env["E2E_TAG"] ?? "O" }
    private let trip = "大阪 · 在路上"
    private var springboard: XCUIApplication { XCUIApplication(bundleIdentifier: "com.apple.springboard") }
    override func setUp() { continueAfterFailure = false }

    private func launch(fresh: Bool = false, arguments: [String] = [], answersAlerts: Bool = true) throws -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-onboarded", "YES", "-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-developer.enabled", "YES",
                               "-relayBaseURL", try XCTUnwrap(env["E2E_RELAY"], "run through scripts/ownership-device-e2e.sh"),
                               "-account-session", try XCTUnwrap(env["E2E_SESSION"]), "-account-provider", "apple"]
            + (fresh ? ["-debug-fresh"] : []) + arguments
        app.launch()
        for label in ["Allow", "Allow While Using App"] where answersAlerts && springboard.buttons[label].waitForExistence(timeout: 2) {
            springboard.buttons[label].tap()
        }
        let ready = app.descendants(matching: .any).matching(NSPredicate(format: "identifier IN {'home-add', 'ledger-group-chat'}")).firstMatch
        XCTAssertTrue(ready.waitForExistence(timeout: 30), "neither home nor the trip appeared")
        return app
    }

    private func text(_ app: XCUIApplication, _ fragment: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", fragment)).firstMatch
    }

    private func openTrip(_ app: XCUIApplication) {
        if app.buttons["ledger-group-chat"].exists { return }
        let name = app.staticTexts[trip].firstMatch
        XCTAssertTrue(name.waitForExistence(timeout: 60), "the trip never reached this phone")
        name.tap()
    }

    private func addExpense(_ app: XCUIApplication, merchant: String, amount: String) {
        let write = app.buttons["hero-write"]
        XCTAssertTrue(write.waitForExistence(timeout: 30), "no write button on the trip card")
        write.tap()
        let amountField = app.textFields["Amount"]
        XCTAssertTrue(amountField.waitForExistence(timeout: 10))
        if !amountField.hasFocus { amountField.tap() }
        amountField.typeText(amount)
        let field = app.textFields.matching(NSPredicate(format: "placeholderValue == 'Merchant or item'")).firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap(); field.typeText(merchant)
        app.buttons["Save"].firstMatch.tap()
        XCTAssertTrue(field.waitForNonExistence(timeout: 10), "the expense form stayed open")
    }

    private func heroMenu(_ app: XCUIApplication) {
        let caption = app.staticTexts["hero-caption"]
        XCTAssertTrue(caption.waitForExistence(timeout: 30), "home has no trip card")
        caption.press(forDuration: 1.2)
        XCTAssertTrue(app.buttons["Add Expense"].firstMatch.waitForExistence(timeout: 5), "the trip card menu did not open")
    }

    private func openMenu(_ app: XCUIApplication, _ item: String) {
        openTrip(app)
        app.buttons["More"].firstMatch.tap()
        let action = app.buttons[item].firstMatch
        XCTAssertTrue(action.waitForExistence(timeout: 5), "no \(item) in the trip menu")
        action.tap()
    }

    private func keep(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    func testA0CreatesTheTrip() throws {
        let app = try launch(fresh: true, arguments: ["-debug-seed-live"])
        openMenu(app, "Invite")
        XCTAssertTrue(app.descendants(matching: .any)["invite-link"].waitForExistence(timeout: 60), "the invite link was never created")
        XCTAssertTrue(app.buttons["Revoke All Invite Links"].exists, "the owner cannot revoke links")
        keep(app, "a0-invite")
        Thread.sleep(forTimeInterval: 5)
    }

    func testB0JoinsAndIsNotTheOwner() throws {
        let app = try launch(fresh: true)
        XCUIDevice.shared.system.open(try XCTUnwrap(URL(string: "nyatabi://join?token=\(try XCTUnwrap(env["E2E_JOIN"]))")))
        if springboard.buttons["Open"].waitForExistence(timeout: 3) { springboard.buttons["Open"].tap() }
        XCTAssertTrue(app.staticTexts["Which one are you?"].firstMatch.waitForExistence(timeout: 60), "the join sheet never opened")
        app.buttons["neko"].firstMatch.tap()
        XCTAssertTrue(app.buttons["ledger-group-chat"].waitForExistence(timeout: 90), "no group chat after a companion joined")
        app.buttons["More"].firstMatch.tap()
        app.buttons["Invite"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Owner"].waitForExistence(timeout: 30), "the owner is not marked in the member list")
        XCTAssertFalse(app.buttons["Revoke All Invite Links"].exists, "a member can revoke links")
        keep(app, "b0-invite")
        app.navigationBars.buttons.firstMatch.tap()
        openMenu(app, "Trip Settings")
        let note = text(app, "Only the owner can change")
        for _ in 0..<8 where !note.waitForExistence(timeout: 2) { app.swipeUp() }
        XCTAssertTrue(note.exists, "settings do not say the dates belong to the owner")
        keep(app, "b0-settings")
    }

    func testB1RecordsAndHasNoOwnerActions() throws {
        let app = try launch()
        addExpense(app, merchant: "\(tag) B ramen", amount: "1200")
        heroMenu(app)
        XCTAssertFalse(app.buttons["Mark as Done"].exists, "a member can finish the trip")
        XCTAssertFalse(app.buttons["Delete Trip"].exists, "a member can delete the trip")
        keep(app, "b1-menu")
        app.buttons["Add Expense"].firstMatch.tap()
        Thread.sleep(forTimeInterval: 5)
    }

    func testA1SeesTheMembersExpenseAndRecordsOne() throws {
        let app = try launch()
        openTrip(app)
        XCTAssertTrue(text(app, "\(tag) B ramen").waitForExistence(timeout: 60), "the member's expense never arrived")
        app.navigationBars.buttons.firstMatch.tap()
        addExpense(app, merchant: "\(tag) A sushi", amount: "3400")
        Thread.sleep(forTimeInterval: 5)
    }

    func testB2SeesTheOwnersExpense() throws {
        let app = try launch()
        openTrip(app)
        XCTAssertTrue(text(app, "\(tag) A sushi").waitForExistence(timeout: 60), "the owner's expense never arrived")
        keep(app, "b2-synced")
    }

    func testB3RecordsOfflineBeforeTheEnd() throws {
        let app = try launch(arguments: ["-debug-hold-sync"])
        addExpense(app, merchant: "\(tag) B early", amount: "500")
    }

    func testA2FinishesTheTrip() throws {
        let app = try launch()
        heroMenu(app)
        app.buttons["Mark as Done"].firstMatch.tap()
        let confirm = app.alerts.buttons["Mark as Done"]
        if confirm.waitForExistence(timeout: 3) { confirm.tap() }
        XCTAssertTrue(text(app, "is done").waitForExistence(timeout: 10), "no done toast")
        Thread.sleep(forTimeInterval: 8)
    }

    func testB4RecordsOfflineAfterTheEnd() throws {
        let app = try launch(arguments: ["-debug-hold-sync"])
        addExpense(app, merchant: "\(tag) B late", amount: "700")
    }

    func testB5ComesBackOnlineAndLosesOnlyTheLateExpense() throws {
        let app = try launch(answersAlerts: false)
        XCTAssertTrue(text(app, "has ended").waitForExistence(timeout: 60), "no notice that the late change was refused")
        keep(app, "b5-notice")
        let done = app.staticTexts["Done"].firstMatch
        if !app.staticTexts[trip].exists, done.waitForExistence(timeout: 10) { done.tap() }
        openTrip(app)
        let early = text(app, "\(tag) B early")
        for _ in 0..<8 where !early.waitForExistence(timeout: 2) { app.swipeUp() }
        XCTAssertTrue(early.exists, "the change made before the end was lost")
        XCTAssertFalse(text(app, "\(tag) B late").exists, "the refused change is still shown")
        keep(app, "b5-trip")
        let chat = app.buttons["ledger-group-chat"]
        for _ in 0..<8 where !(chat.exists && chat.isHittable) { app.swipeDown() }
        chat.tap()
        XCTAssertTrue(text(app, "This trip has ended").waitForExistence(timeout: 10), "the group chat is still writable")
        keep(app, "b5-chat")
    }
}
