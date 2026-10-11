import XCTest

final class GuestUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    func testGuestIsSavedWithTheBillReusedAndExcludedFromLaterDefaults() {
        let app = launch()
        openForm(app)
        addGuest(app, name: "小雨")
        XCTAssertTrue(last(guestButtons(app)).isSelected, "a guest added to an even split was not selected")
        keep(app, "guest-even-split")
        app.buttons["取消"].firstMatch.tap()
        openForm(app)
        openGuestPicker(app)
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label CONTAINS '小雨'")).firstMatch.exists, "canceling the form saved the guest")
        join(app, name: "小雨")
        type(app.textFields["金额"], "400")
        type(app.textFields["商户或事项"], "来宾晚饭")
        app.buttons["保存"].firstMatch.tap()
        XCTAssertTrue(app.textFields["金额"].waitForNonExistence(timeout: 10))

        openForm(app)
        XCTAssertFalse(guestButtons(app).firstMatch.exists, "the past guest was shown among default consumers")
        openGuestPicker(app)
        let previous = app.buttons.matching(NSPredicate(format: "label CONTAINS '小雨'")).firstMatch
        XCTAssertTrue(previous.waitForExistence(timeout: 5), "the saved guest cannot be reused")
        app.swipeUp()
        XCTAssertGreaterThan(app.staticTexts["添加来宾"].frame.minY, app.frame.height * 0.45, "the guest sheet expanded beyond half screen")
        keep(app, "guest-picker-reuse")
        previous.tap()
        XCTAssertTrue(last(guestButtons(app)).isSelected)
        app.buttons["取消"].firstMatch.tap()

        app.buttons["更多"].tap()
        app.buttons["旅行设置"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["来宾"].waitForExistence(timeout: 5))
        let summary = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH '参与 1 笔' AND label CONTAINS '应付'")).firstMatch
        XCTAssertTrue(summary.waitForExistence(timeout: 5), "the guest summary does not show their expense and debt")
        keep(app, "guest-settings")
        app.descendants(matching: .any).matching(identifier: "小雨的参与方式").firstMatch.tap()
        app.buttons["设为同行人"].tap()
        XCTAssertTrue(app.staticTexts["来宾"].waitForNonExistence(timeout: 5))
        app.navigationBars.buttons.element(boundBy: 0).tap()
        openForm(app)
        let promoted = last(app.buttons.matching(NSPredicate(format: "label == '小雨'")))
        XCTAssertTrue(promoted.waitForExistence(timeout: 5) && promoted.isSelected, "a promoted companion was not selected for a new bill")
        keep(app, "guest-promoted")
    }

    func testAddingAGuestPayerKeepsTheConsumerSelection() {
        let app = launch()
        openForm(app)
        let add = app.buttons["来宾"].firstMatch
        XCTAssertTrue(add.waitForExistence(timeout: 5))
        add.tap()
        join(app, name: "小雨")
        XCTAssertTrue(guestButtons(app).firstMatch.isSelected, "the new payer was not selected")
        XCTAssertFalse(last(guestButtons(app)).isSelected, "adding a payer also made them a consumer")
        keep(app, "guest-payer-only")
    }

    func testSingleTravelerCanAddAGuest() {
        let app = launch("open-ledger:成都出差")
        openForm(app)
        let add = app.buttons["添加来宾"]
        XCTAssertTrue(add.waitForExistence(timeout: 5))
        add.tap()
        join(app, name: "小雨")
        XCTAssertTrue(last(guestButtons(app)).isSelected)
        XCTAssertFalse(guestButtons(app).firstMatch.isSelected, "adding a consumer changed the payer")
        keep(app, "single-traveler-guest")
        app.buttons["取消"].firstMatch.tap()
        openForm(app)
        XCTAssertTrue(app.buttons["添加来宾"].waitForExistence(timeout: 5))
        XCTAssertFalse(guestButtons(app).firstMatch.exists)
    }

    private func launch(_ route: String = "open-ledger") -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-debug-fresh", "-debug-seed", "-onboarded", "YES", "-relayBaseURL", "http://127.0.0.1:9", "-debug-open", route]
        app.launch()
        return app
    }

    private func openForm(_ app: XCUIApplication) {
        let write = app.buttons["记一笔"].firstMatch
        XCTAssertTrue(write.waitForExistence(timeout: 15))
        for _ in 0..<5 where !write.isHittable { app.swipeDown() }
        write.tap()
        XCTAssertTrue(app.textFields["金额"].waitForExistence(timeout: 5))
    }

    private func openGuestPicker(_ app: XCUIApplication) {
        let add = last(app.buttons.matching(NSPredicate(format: "label == '来宾'")))
        XCTAssertTrue(add.waitForExistence(timeout: 5))
        for _ in 0..<4 where !add.isHittable { app.swipeUp() }
        add.tap()
    }

    private func addGuest(_ app: XCUIApplication, name: String) {
        openGuestPicker(app)
        join(app, name: name)
    }

    private func join(_ app: XCUIApplication, name: String) {
        type(app.textFields["guest-name"], name + "\n")
        app.buttons["guest-join"].tap()
        XCTAssertTrue(app.textFields["guest-name"].waitForNonExistence(timeout: 5))
    }

    private func last(_ query: XCUIElementQuery) -> XCUIElement { query.element(boundBy: max(0, query.count - 1)) }
    private func guestButtons(_ app: XCUIApplication) -> XCUIElementQuery { app.buttons.matching(NSPredicate(format: "label == '小雨，来宾'")) }
    private func type(_ field: XCUIElement, _ text: String) {
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText(text)
    }
    private func keep(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
