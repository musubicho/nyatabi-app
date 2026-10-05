import XCTest

final class HomeUITests: XCTestCase {
    private let env = ProcessInfo.processInfo.environment

    override func setUp() {
        continueAfterFailure = false
    }

    func testDailyHeroShowsThisMonthAndAManualExpenseMovesItsTotal() {
        let app = launch(onboarded: false)
        welcome(app, "welcome-daily")
        let caption = app.staticTexts["hero-caption"]
        XCTAssertTrue(caption.waitForExistence(timeout: 10), "home has no hero")
        XCTAssertEqual(caption.label, "本月 · \(Calendar.current.component(.month, from: Date()))月")
        let month = app.descendants(matching: .any)["hero-month"].firstMatch
        XCTAssertTrue(month.label.hasPrefix("本月消费"), "the hero total is \(month.label)")
        let before = month.label
        XCTAssertTrue(app.staticTexts["在下面说一笔，比如「午饭 35」，或者拍张小票。"].exists, "no hint on an empty month")
        XCTAssertTrue(app.textViews["记一笔，比如「午饭 35」"].exists, "the input placeholder is not the ledger one")
        XCTAssertTrue(app.staticTexts["要出门？"].exists, "no 要出门？ row under the ledger hero")
        keep(app, "hero-ledger-empty")

        app.buttons["hero-write"].tap()
        addExpense(app, "35", "午饭")
        XCTAssertTrue(waitFor(month, "label != '\(before)'"), "the hero total stayed \(before)")
        XCTAssertTrue(app.staticTexts["今天"].waitForExistence(timeout: 5), "no 今天 list on the hero")
        XCTAssertTrue(app.staticTexts["午饭"].exists)
        XCTAssertFalse(app.staticTexts["在下面说一笔，比如「午饭 35」，或者拍张小票。"].exists, "the hint stayed after an expense")
        keep(app, "hero-ledger")

        app.buttons["home-prompt-manual"].tap()
        XCTAssertTrue(app.navigationBars["新旅行"].waitForExistence(timeout: 10), "自己填 did not open the new trip form")
    }

    func testANewTripFromTheEmptyHomeIsTheHeroBeforeDeparture() {
        let app = launch(onboarded: false)
        welcome(app, "welcome-trip")
        XCTAssertTrue(app.staticTexts["第一趟旅行，从一句话开始"].waitForExistence(timeout: 10), "home is not the first trip empty state")
        XCTAssertTrue(app.buttons["home-empty-ask"].exists && app.buttons["home-empty-daily"].exists)
        keep(app, "empty-first")

        app.buttons["home-empty-manual"].tap()
        XCTAssertTrue(app.navigationBars["新旅行"].waitForExistence(timeout: 10), "自己填 did not open the new trip form")
        createTrip(app, "冲绳", from: 3, to: 7)
        XCTAssertTrue(app.staticTexts["下一步"].firstMatch.waitForExistence(timeout: 10), "the trip page has no 下一步")
        app.navigationBars.buttons.element(boundBy: 0).tap()

        let caption = app.staticTexts["hero-caption"]
        XCTAssertTrue(caption.waitForExistence(timeout: 10), "home has no hero")
        XCTAssertEqual(caption.label, "出发前 · 还有 3 天")
        XCTAssertTrue(app.buttons["hero-write"].exists && app.buttons["hero-scan"].exists && app.buttons["hero-open"].exists)
        XCTAssertFalse(app.staticTexts["要出门？"].exists, "要出门？ shows under a trip hero")
        keep(app, "hero-upcoming")

        app.buttons["home-add"].tap()
        app.buttons["home-new-trip"].tap()
        createTrip(app, "首尔", from: 0, to: 2)
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(waitFor(caption, "label == '第一日 · 全三日'"), "the trip in progress is not the hero: \(caption.label)")
        XCTAssertTrue(app.staticTexts["其他旅行"].exists, "the list under a trip hero is not titled 其他旅行")
        keep(app, "hero-in-progress")
    }

    func testArchivingEverythingAsksWhereNextAndAddsADailyBack() {
        let app = launch(onboarded: false)
        welcome(app, "welcome-daily")
        let caption = app.staticTexts["hero-caption"]
        XCTAssertTrue(caption.waitForExistence(timeout: 10), "home has no hero")

        app.staticTexts["日常"].firstMatch.press(forDuration: 1)
        XCTAssertTrue(app.buttons["记一笔"].waitForExistence(timeout: 5), "the long-press menu has no 记一笔")
        XCTAssertTrue(app.buttons["账本设置"].exists)
        app.buttons["标记为已完成"].tap()
        XCTAssertTrue(app.staticTexts["下一趟去哪？"].waitForExistence(timeout: 10), "archiving everything left no empty state")
        XCTAssertTrue(app.staticTexts["说去哪、几天、和谁，我帮你搭好每天的框架。"].exists)
        keep(app, "empty-next")

        app.buttons["home-empty-daily"].tap()
        XCTAssertTrue(caption.waitForExistence(timeout: 10), "加一个日常账本 did not bring a hero back")
        XCTAssertFalse(app.staticTexts["下一趟去哪？"].exists)
    }

    func testATripBackWithAnOpenBalanceIsTheHeroAndSettleOpensTheBalances() {
        let app = launch(onboarded: true)
        let add = app.buttons["home-add"]
        XCTAssertTrue(add.waitForExistence(timeout: 20))
        add.tap()
        app.buttons["home-new-trip"].tap()
        createTrip(app, "京都", from: -8, to: -5, member: "阿明")
        app.navigationBars.buttons.element(boundBy: 0).tap()

        let row = app.staticTexts["京都"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["旅行"].exists, "the trip list is not titled 旅行")
        XCTAssertFalse(app.staticTexts["hero-caption"].exists, "a settled past trip is the hero")
        row.press(forDuration: 1)
        XCTAssertTrue(app.buttons["旅行设置"].waitForExistence(timeout: 5), "the long-press menu does not say 旅行设置")
        app.buttons["记一笔"].tap()
        addExpense(app, "100", "晚饭")

        let caption = app.staticTexts["hero-caption"]
        XCTAssertTrue(caption.waitForExistence(timeout: 10), "an open past trip is not the hero")
        let end = Calendar.current.date(byAdding: .day, value: -5, to: Date())!
        let parts = Calendar.current.dateComponents([.month, .day], from: end)
        XCTAssertEqual(caption.label, "回来了 · \(parts.month!)月\(parts.day!)日结束")
        XCTAssertTrue(app.descendants(matching: .any)["hero-balance"].firstMatch.label.hasPrefix("你应收"))
        keep(app, "hero-returned")

        app.buttons["hero-settle"].tap()
        XCTAssertTrue(app.navigationBars["分账"].waitForExistence(timeout: 10), "结清 did not open the balances")
        keep(app, "returned-settle")
    }

    private func launch(onboarded: Bool) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-debug-fresh", "-account-signed-out", "-relayBaseURL", env["E2E_RELAY"] ?? "http://127.0.0.1:3000"]
            + (onboarded ? ["-onboarded", "YES"] : [])
        app.launch()
        return app
    }

    private func welcome(_ app: XCUIApplication, _ choice: String) {
        let skip = app.buttons["onboarding-skip"]
        if skip.waitForExistence(timeout: 5) { skip.tap() }
        let field = app.textFields["welcome-name"]
        XCTAssertTrue(field.waitForExistence(timeout: 20), "no welcome screen")
        type(field, "小林")
        app.buttons[choice].tap()
        XCTAssertTrue(app.buttons[choice].waitForNonExistence(timeout: 10), "the welcome screen stayed open")
    }

    private func createTrip(_ app: XCUIApplication, _ name: String, from start: Int, to end: Int, member: String? = nil) {
        type(app.textFields["create-name"], name)
        let me = app.textFields["create-my-name"]
        if me.exists { type(me, "小林") }
        if let member {
            type(app.textFields.matching(NSPredicate(format: "placeholderValue == '添加同行人'")).firstMatch, member + "\n")
        }
        dismissKeyboard(app)
        app.buttons["date-start"].tap()
        pickDay(app, picker: "date-start", daysFromToday: start)
        app.buttons["date-end"].tap()
        pickDay(app, picker: "date-end", daysFromToday: end)
        app.buttons["create-confirm"].tap()
        XCTAssertTrue(app.textFields["create-name"].waitForNonExistence(timeout: 10), "the form stayed open")
        XCTAssertTrue(app.staticTexts[name].firstMatch.waitForExistence(timeout: 15), "\(name) did not open")
    }

    private func addExpense(_ app: XCUIApplication, _ amount: String, _ merchant: String) {
        XCTAssertTrue(app.navigationBars.staticTexts["记一笔"].waitForExistence(timeout: 10), "记一笔 did not open the expense form")
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        app.typeText(amount)
        let field = app.textFields.matching(NSPredicate(format: "placeholderValue == '商户或事项'")).firstMatch
        field.tap()
        field.typeText(merchant)
        app.buttons["保存"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars.staticTexts["记一笔"].waitForNonExistence(timeout: 10), "the expense form stayed open")
    }

    private func pickDay(_ app: XCUIApplication, picker: String, daysFromToday offset: Int) {
        let calendar = Calendar.current
        let target = calendar.date(byAdding: .day, value: offset, to: Date())!
        app.datePickers[picker].firstMatch.tap()
        if !calendar.isDate(target, equalTo: Date(), toGranularity: .month) {
            let label = target > Date() ? "label == 'Next Month' OR label == '下个月'" : "label == 'Previous Month' OR label == '上个月'"
            let button = app.buttons.matching(NSPredicate(format: label))
            XCTAssertTrue(button.firstMatch.waitForExistence(timeout: 5))
            (button.allElementsBoundByIndex.last { $0.isHittable } ?? button.firstMatch).tap()
        }
        let parts = calendar.dateComponents([.month, .day], from: target)
        let english = DateFormatter()
        english.locale = Locale(identifier: "en_US_POSIX")
        let month = english.monthSymbols[parts.month! - 1]
        let day = app.buttons.matching(NSPredicate(format: "label CONTAINS %@ OR label ENDSWITH %@ OR label CONTAINS %@",
            ", \(parts.day!) \(month)", " \(month) \(parts.day!)", "\(parts.month!)月\(parts.day!)日")).firstMatch
        XCTAssertTrue(day.waitForExistence(timeout: 5), "no calendar day for \(target)")
        day.tap()
        app.navigationBars.staticTexts.firstMatch.tap()
    }

    private func type(_ field: XCUIElement, _ text: String) {
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        field.typeText(text)
    }

    private func dismissKeyboard(_ app: XCUIApplication) {
        if app.keyboards.firstMatch.exists { app.typeText("\n") }
        if app.keyboards.firstMatch.exists, app.keyboards.buttons["Done"].exists { app.keyboards.buttons["Done"].tap() }
    }

    private func waitFor(_ element: XCUIElement, _ format: String) -> Bool {
        XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: format), object: element)], timeout: 10) == .completed
    }

    private func keep(_ app: XCUIApplication, _ name: String) {
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = name
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }
}
