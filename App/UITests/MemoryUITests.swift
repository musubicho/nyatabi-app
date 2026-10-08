import XCTest

final class MemoryUITests: XCTestCase {
    private let env = ProcessInfo.processInfo.environment
    private lazy var ledger = env["E2E_LEDGER"] ?? "Memory QA \(Int.random(in: 1_000...9_999))"
    private var companion: String { env["E2E_COMPANION"] ?? "小周" }

    override func setUp() {
        continueAfterFailure = false
    }

    func testMemoryIsWrittenUsedCorrectedAndManagedAcrossChatAndSettings() {
        var app = launch("open-home-chat")
        send(app, "我很能吃辣，越辣越好")
        waitForReply(app)
        XCTAssertTrue(row(app, "记下了").waitForExistence(timeout: 90), "the home chat never showed what it remembered")
        keep(app, "1-home-remembered")

        app = launch(nil)
        ensureLedger(app)
        app = launch("open-ledger-settings:\(ledger)")
        if !app.staticTexts[companion].waitForExistence(timeout: 5) {
            let field = app.textFields["新成员名字"]
            XCTAssertTrue(field.waitForExistence(timeout: 10))
            field.tap()
            field.typeText(companion)
            app.buttons["添加成员"].tap()
            XCTAssertTrue(app.staticTexts[companion].waitForExistence(timeout: 10), "\(companion) was not added")
        }
        sleep(10)

        app = launch("open-ledger-chat:\(ledger)")
        send(app, "我不吃牛肉，\(companion) 也是。晚饭推荐一家")
        waitForReply(app)
        let remembered = row(app, "记下了")
        XCTAssertTrue(remembered.waitForExistence(timeout: 90), "the ledger chat never showed what it remembered")
        remembered.tap()
        XCTAssertTrue(text(app, "\(companion) 不吃牛肉").waitForExistence(timeout: 5), "the companion's memory is missing from the card")
        let used = app.buttons.matching(NSPredicate(format: "label CONTAINS '参考了'")).firstMatch
        XCTAssertTrue(used.waitForExistence(timeout: 30), "the reply does not say which memories it used")
        used.tap()
        XCTAssertTrue(text(app, "很能吃辣").waitForExistence(timeout: 5), "the spicy memory from the home chat was not used")
        keep(app, "2-ledger-remembered-and-used")

        send(app, "其实我现在吃牛肉了")
        waitForReply(app)
        let forgotten = row(app, "忘记了")
        XCTAssertTrue(forgotten.waitForExistence(timeout: 90), "the correction did not forget the beef memory")
        forgotten.tap()
        XCTAssertTrue(text(app, "已忘记").waitForExistence(timeout: 5), "the forgotten memory is not listed in the card")
        keep(app, "3-forgotten")
        app.buttons["撤销"].firstMatch.tap()
        XCTAssertTrue(text(app, "已恢复").waitForExistence(timeout: 15), "undo did not bring the memory back")
        keep(app, "4-restored")

        app = launch("open-agent-settings")
        let saved = app.buttons["已保存的记忆"]
        XCTAssertTrue(saved.waitForExistence(timeout: 15))
        saved.tap()
        XCTAssertTrue(text(app, "每次都用").waitForExistence(timeout: 20), "the memory page has no resident group")
        XCTAssertTrue(row(app, "不吃牛肉").exists, "the restored memory is not listed")
        let spicy = row(app, "很能吃辣")
        XCTAssertTrue(spicy.exists, "the spicy memory is not listed")
        keep(app, "5-memory-list")
        spicy.tap()
        XCTAssertTrue(text(app, "依据").waitForExistence(timeout: 15), "the detail page shows no evidence")
        XCTAssertTrue(text(app, "找吃的、挑餐厅时").exists, "the detail page does not say when it is used")
        keep(app, "6-memory-detail")
        app.buttons["改写"].tap()
        let field = app.alerts.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText("，火锅要特辣")
        for _ in 0..<3 where app.alerts.firstMatch.exists {
            app.alerts.buttons["保存"].tap()
            _ = app.alerts.firstMatch.waitForNonExistence(timeout: 3)
        }
        XCTAssertTrue(row(app, "火锅要特辣").waitForExistence(timeout: 15), "the rewrite did not show up in the list")
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH '同行人'")).firstMatch.tap()
        XCTAssertTrue(text(app, companion).waitForExistence(timeout: 10), "the companion page has no group for \(companion)")
        XCTAssertTrue(text(app, ledger).exists, "the companion page does not name \(ledger)")
        keep(app, "7-companions")

        app = launch("open-ledger-settings:\(ledger)")
        let forget = app.buttons["忘记 不吃牛肉"]
        XCTAssertTrue(forget.waitForExistence(timeout: 20), "ledger settings do not list \(companion)'s memory")
        keep(app, "8-ledger-members")
        forget.tap()
        XCTAssertTrue(forget.waitForNonExistence(timeout: 15), "forgetting from ledger settings did not remove the chip")
        keep(app, "9-ledger-members-forgotten")
    }

    private func launch(_ screen: String?) -> XCUIApplication {
        let app = XCUIApplication()
        app.terminate()
        app.launchArguments = ["-relayBaseURL", env["E2E_RELAY"] ?? "http://inneismac-studio.local:3000"] + (screen.map { ["-debug-open", $0] } ?? [])
        if let session = env["E2E_SESSION"] { app.launchArguments += ["-account-session", session] }
        app.launch()
        return app
    }

    private func ensureLedger(_ app: XCUIApplication) {
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", ledger)).firstMatch
        guard !row.waitForExistence(timeout: 5), !app.staticTexts[ledger].exists else { return }
        app.buttons["home-add"].tap()
        app.buttons["home-new-ledger"].tap()
        let name = app.textFields["create-name"]
        XCTAssertTrue(name.waitForExistence(timeout: 10))
        name.tap()
        name.typeText(ledger)
        app.buttons["create-confirm"].tap()
        XCTAssertTrue(app.staticTexts[ledger].waitForExistence(timeout: 15), "ledger was not created")
    }

    private func send(_ app: XCUIApplication, _ text: String) {
        let input = app.textViews.firstMatch
        XCTAssertTrue(input.waitForExistence(timeout: 20), "chat did not open")
        input.tap()
        if !app.keyboards.firstMatch.waitForExistence(timeout: 5) { input.tap() }
        input.typeText(text)
        app.buttons["发送给饭团"].tap()
        _ = app.buttons["停止生成"].waitForExistence(timeout: 10)
    }

    private func waitForReply(_ app: XCUIApplication, timeout: TimeInterval = 180) {
        let stop = app.buttons["停止生成"]
        repeat {
            XCTAssertTrue(stop.waitForNonExistence(timeout: timeout), "reply never finished")
            sleep(3)
        } while stop.exists
        XCTAssertFalse(app.buttons["重试"].exists, "a failed message is showing")
    }

    private func text(_ app: XCUIApplication, _ fragment: String) -> XCUIElement {
        app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", fragment)).firstMatch
    }

    private func row(_ app: XCUIApplication, _ fragment: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", fragment)).firstMatch
    }

    private func keep(_ app: XCUIApplication, _ name: String) {
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = name
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }
}
