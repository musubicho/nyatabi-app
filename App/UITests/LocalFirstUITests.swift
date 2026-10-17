import XCTest

// Driven by Packages/Harness/evals/local-first.py against its disposable local server.
final class LocalFirstUITests: XCTestCase {
    private let env = ProcessInfo.processInfo.environment
    override func setUp() { continueAfterFailure = false }

    private func launch(fresh: Bool = false, offline: Bool = false, route: String? = nil) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-relayBaseURL", offline ? "http://127.0.0.1:9" : env["E2E_RELAY"]!]
        if fresh { app.launchArguments += ["-debug-fresh", "-onboarded", "YES"] }
        if offline { app.launchArguments += ["-account-signed-out"] }
        else if let token = env["E2E_SESSION"] { app.launchArguments += ["-account-session", token] }
        if let route { app.launchArguments += ["-debug-open", route] }
        app.launch()
        // Exercise the normal foreground account-resume path with the injected test session.
        XCUIDevice.shared.press(.home)
        app.activate()
        return app
    }

    private func create(_ app: XCUIApplication, name: String, merchant: String, amount: String) {
        XCTAssertTrue(app.buttons["home-add"].waitForExistence(timeout: 30))
        app.buttons["home-add"].tap()
        app.buttons["home-new-ledger"].tap()
        let field = app.textFields["create-name"]
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap(); field.typeText(name)
        let me = app.textFields["create-my-name"]
        if me.exists { me.tap(); me.typeText("Alice") }
        if app.keyboards.firstMatch.exists { app.typeText("\n") }
        app.buttons["create-confirm"].tap()
        addExpense(app, merchant: merchant, amount: amount)
    }

    private func addExpense(_ app: XCUIApplication, merchant: String, amount: String) {
        let add = app.buttons["Add Expense"].firstMatch
        XCTAssertTrue(add.waitForExistence(timeout: 15))
        add.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 10))
        app.typeText(amount)
        let field = app.textFields.matching(NSPredicate(format: "placeholderValue == 'Merchant or item'")).firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap(); field.typeText(merchant)
        app.buttons["Save"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts[merchant].firstMatch.waitForExistence(timeout: 15))
    }

    private func keep(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name; shot.lifetime = .keepAlways; add(shot)
        let tree = XCTAttachment(string: app.debugDescription)
        tree.name = name + "-accessibility"; tree.lifetime = .keepAlways; add(tree)
    }

    func testSeedServer() {
        let app = launch(fresh: true)
        create(app, name: "Server Ledger", merchant: "Server Lunch", amount: "12.34")
        XCUIDevice.shared.press(.home)
        app.activate()
        sleep(3)
        keep(app, "seed")
    }

    func testRestore() {
        let app = launch(fresh: true)
        XCTAssertTrue(app.staticTexts["Server Ledger"].firstMatch.waitForExistence(timeout: 40))
        app.staticTexts["Server Ledger"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Server Lunch"].firstMatch.waitForExistence(timeout: 15))
        keep(app, "restored")
    }

    func testCreateLocal() {
        let app = launch(fresh: true, offline: true)
        create(app, name: "Local Ledger", merchant: "Local Coffee", amount: "5.67")
        keep(app, "local-offline")
    }

    func testExpenseMetadataChipsStayOnOneLine() {
        let app = launch(fresh: true, offline: true)
        create(app, name: "Tag Layout", merchant: "Layout Seed", amount: "1.00")
        app.buttons["Add Expense"].firstMatch.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 10))
        app.swipeUp()
        let category = app.buttons["expense-category"]
        let more = app.buttons["expense-details"]
        XCTAssertTrue(category.waitForExistence(timeout: 10) && category.isHittable)
        XCTAssertTrue(more.exists && more.isHittable)
        XCTAssertLessThanOrEqual(category.frame.height, max(44, more.frame.height) + 2, "the category text wrapped")
        XCTAssertGreaterThanOrEqual(category.frame.minX, 0)
        XCTAssertLessThanOrEqual(more.frame.maxX, app.frame.width)
        keep(app, "expense-tags-single-line")
        more.tap()
        XCTAssertTrue(app.staticTexts["Payment Method"].firstMatch.waitForExistence(timeout: 5))
    }

    func testMerge() {
        let app = launch()
        XCTAssertTrue(app.staticTexts["Server Ledger"].firstMatch.waitForExistence(timeout: 40))
        XCTAssertTrue(app.staticTexts["Local Ledger"].firstMatch.exists)
        app.staticTexts["Server Ledger"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Server Lunch"].firstMatch.waitForExistence(timeout: 15))
        keep(app, "merged")
    }

    func testAI() {
        let app = launch(route: "open-ledger-chat:" + (env["E2E_LEDGER"] ?? "Local Ledger"))
        let field = app.textViews.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 30))
        let bubbles = app.staticTexts.matching(identifier: "assistant-bubble")
        field.tap()
        field.typeText(env["E2E_PROMPT"] ?? "List the merchant and amount of each recorded expense in this ledger, and the total. Use my actual saved data.")
        app.buttons["Send to Musubi"].tap()
        // The host runner also requires a NEW completed server run and model usage.
        // Fast replies can finish before XCTest observes the Stop button.
        sleep(3)
        keep(app, "ai-after-send")
        XCTAssertTrue(app.buttons["Stop"].waitForNonExistence(timeout: 120))
        keep(app, "ai-result")
        XCTAssertFalse(app.buttons["Retry"].exists)
        if let expected = env["E2E_EXPECT"] {
            XCTAssertTrue(bubbles.allElementsBoundByIndex.map { $0.label }.joined(separator: "\n").localizedCaseInsensitiveContains(expected), "Expected saved data in new answer: \(expected)")
        }
    }

    func testOfflineDivergence() {
        let app = launch(offline: true, route: "open-ledger:Local Ledger")
        addExpense(app, merchant: "Offline Snack", amount: "3.21")
        app.staticTexts["Local Coffee"].firstMatch.tap()
        let nav = app.navigationBars["Expense Details"]
        XCTAssertTrue(nav.waitForExistence(timeout: 10))
        nav.buttons.element(boundBy: 1).tap()
        app.buttons["Edit"].tap()
        let amount = app.textFields["Amount"]
        XCTAssertTrue(amount.waitForExistence(timeout: 10))
        amount.tap()
        amount.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 8) + "6.78")
        app.buttons["Save"].firstMatch.tap()
        XCTAssertTrue(amount.waitForNonExistence(timeout: 10))
        keep(app, "offline-divergence")
    }

    func testConvergence() {
        let app = launch(route: "open-ledger:Local Ledger")
        XCTAssertTrue(app.staticTexts["Offline Snack"].firstMatch.waitForExistence(timeout: 20))
        XCTAssertTrue(app.staticTexts["Remote Tea"].firstMatch.waitForExistence(timeout: 30))
        keep(app, "converged")
    }

    func testReadAfterWipe() {
        let app = launch(route: "open-ledger:Local Ledger")
        XCTAssertTrue(app.staticTexts["Local Coffee"].firstMatch.waitForExistence(timeout: 20))
        keep(app, "read-after-wipe")
    }

    func testWriteAfterWipe() {
        let app = launch(route: "open-ledger:Local Ledger")
        XCTAssertTrue(app.staticTexts["Local Coffee"].firstMatch.waitForExistence(timeout: 20))
        keep(app, "before-write-after-wipe")
        addExpense(app, merchant: env["E2E_NEW_MERCHANT"] ?? "After Wipe Snack", amount: "2.22")
        keep(app, "written-after-wipe")
    }
}
