import XCTest

final class CreateFormsUITests: XCTestCase {
    private let env = ProcessInfo.processInfo.environment

    override func setUp() {
        continueAfterFailure = false
    }

    func testFirstTripShowsWhatIsMissingCountsTheNightsAndNamesTheHomeAvatar() {
        let app = launch()
        let avatar = app.buttons["我的"].firstMatch
        XCTAssertTrue(avatar.waitForExistence(timeout: 20))
        XCTAssertEqual(avatar.value as? String, "我", "a fresh launch starts without a profile")
        open(app, "home-new-trip")
        XCTAssertTrue(app.navigationBars["新旅行"].waitForExistence(timeout: 10))
        let confirm = app.buttons["create-confirm"]
        XCTAssertFalse(confirm.isEnabled, "✓ is enabled on a blank trip")
        XCTAssertEqual(label(app, "create-missing"), "还差：名称、日期和你的名字")
        keep(app, "trip-blank")

        type(app.textFields["create-name"], "冲绳")
        fillMyName(app)
        dismissKeyboard(app)
        app.buttons["date-start"].tap()
        XCTAssertEqual(label(app, "create-missing"), "还差：日期")
        app.buttons["date-end"].tap()
        XCTAssertEqual(label(app, "create-span"), "1 天")
        pickDay(app, picker: "date-end", daysFromToday: 4)
        XCTAssertEqual(label(app, "create-span"), "5 天 4 晚")
        XCTAssertFalse(app.staticTexts["create-missing"].exists, "the missing line stayed after everything was filled")
        XCTAssertTrue(confirm.isEnabled, "✓ is still disabled")
        keep(app, "trip-filled")

        confirm.tap()
        XCTAssertTrue(app.textFields["create-name"].waitForNonExistence(timeout: 10), "the form stayed open")
        XCTAssertTrue(app.navigationBars["冲绳"].waitForExistence(timeout: 15), "the new trip did not open")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH '第一日'")).firstMatch.exists, "the trip header shows no day")
        showJourney(app, "冲绳")
        keep(app, "trip-created")

        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(avatar.waitForExistence(timeout: 10))
        let named = expectation(for: NSPredicate(format: "value == '小林'"), evaluatedWith: avatar)
        XCTAssertEqual(XCTWaiter.wait(for: [named], timeout: 10), .completed, "the home avatar still shows \(avatar.value ?? "nil")")
        keep(app, "home-avatar")
    }

    func testNewLedgerHasNoDatesAndOneCurrency() {
        let app = launch()
        open(app, "home-new-ledger")
        XCTAssertTrue(app.navigationBars["新账本"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["date-start"].exists, "the ledger form has a 出发 row")
        XCTAssertFalse(app.buttons["date-end"].exists, "the ledger form has a 回来 row")
        let missing = label(app, "create-missing")
        XCTAssertTrue(missing.hasPrefix("还差：名称") && !missing.contains("日期"), "missing line is \(missing)")
        XCTAssertTrue(app.staticTexts["成员"].exists, "the members section is not 成员")
        XCTAssertTrue(currencyRow(app, "币种").exists, "no 币种 row")
        XCTAssertFalse(currencyRow(app, "当地币种").exists, "the ledger form has 当地币种")
        XCTAssertFalse(currencyRow(app, "结算币种").exists, "the ledger form has 结算币种")
        keep(app, "ledger-form")
    }

    func testTripToLedgerAsksFirstWhenItHasPlansAndThePageTurnsIntoAList() {
        let app = launch()
        createTrip(app, "京都")
        let addPlan = app.descendants(matching: .any)["在这天添加行程"].firstMatch
        XCTAssertTrue(addPlan.waitForExistence(timeout: 10))
        addPlan.tap()
        let title = app.textFields.matching(NSPredicate(format: "placeholderValue == '标题' OR placeholderValue == '航班号、车次或标题'")).firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 10))
        type(title, "伏见稻荷")
        app.buttons["添加"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["伏见稻荷"].waitForExistence(timeout: 10), "the plan was not added")

        openSettings(app, "旅行设置")
        let toLedger = app.buttons["settings-to-ledger"]
        scrollTo(app, toLedger)
        toLedger.tap()
        XCTAssertTrue(app.staticTexts["这趟旅行有 1 项行程"].waitForExistence(timeout: 5), "no confirmation for a trip with plans")
        XCTAssertTrue(app.staticTexts["转成账本后行程不再显示，加回日期会恢复。"].exists)
        keep(app, "to-ledger-confirm")
        app.buttons.matching(NSPredicate(format: "label == '转成账本'")).firstMatch.tap()
        XCTAssertTrue(app.buttons["settings-to-trip"].waitForExistence(timeout: 5), "the section did not turn into a ledger")
        keep(app, "to-ledger-settings")

        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.textViews["记一笔，比如「午饭 35」"].waitForExistence(timeout: 10), "the input placeholder is still the trip one")
        XCTAssertFalse(app.descendants(matching: .any)["在这天添加行程"].firstMatch.exists, "the page still shows the journey")
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH '第一日'")).firstMatch.exists, "the header still shows the trip day")
        keep(app, "to-ledger-page")
    }

    func testLedgerToTripShowsTheDayAndTheTripPlaceholder() {
        let app = launch()
        open(app, "home-new-ledger")
        type(app.textFields["create-name"], "702 合租")
        fillMyName(app)
        app.buttons["create-confirm"].tap()
        XCTAssertTrue(app.textViews["记一笔，比如「午饭 35」"].waitForExistence(timeout: 15), "the ledger did not open with the ledger placeholder")

        openSettings(app, "账本设置")
        let toTrip = app.buttons["settings-to-trip"]
        scrollTo(app, toTrip)
        toTrip.tap()
        app.buttons["date-start"].tap()
        XCTAssertTrue(app.buttons["date-end"].exists, "no 回来 row after picking 出发")
        keep(app, "to-trip-half")
        app.buttons["date-end"].tap()
        XCTAssertTrue(app.buttons["settings-to-ledger"].waitForExistence(timeout: 5), "the section did not turn into a trip")
        keep(app, "to-trip-settings")
        XCTAssertTrue(app.navigationBars["旅行设置"].waitForExistence(timeout: 5), "the settings title stayed 账本设置 after converting to a trip")
        let back = app.descendants(matching: .any)["结算币种"].firstMatch
        scrollTo(app, back)
        XCTAssertTrue(back.exists, "the settlement row is not 结算币种 after converting to a trip")
        let toLedger = app.buttons["settings-to-ledger"]
        scrollTo(app, toLedger)
        toLedger.tap()
        XCTAssertTrue(app.navigationBars["账本设置"].waitForExistence(timeout: 5), "the settings title stayed 旅行设置 after converting back")
        let use = app.descendants(matching: .any)["结算币种"].firstMatch
        scrollTo(app, use)
        XCTAssertTrue(use.exists, "the settlement row is not 结算币种 on a ledger")
        scrollTo(app, app.buttons["settings-to-trip"])
        app.buttons["settings-to-trip"].tap()
        app.buttons["date-start"].tap()
        app.buttons["date-end"].tap()
        XCTAssertTrue(app.buttons["settings-to-ledger"].waitForExistence(timeout: 5))

        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.textViews["记一笔，或问问行程…"].waitForExistence(timeout: 10), "the input placeholder is still the ledger one")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH '第一日'")).firstMatch.exists, "the header shows no trip day")
        showJourney(app, "702 合租")
        keep(app, "to-trip-page")
    }

    func testFormAISendFliesTheTextIntoTheGlassPanelOverAnUndimmedForm() throws {
        let session = try XCTUnwrap(env["E2E_SESSION"], "needs E2E_SESSION; run through scripts/sim-e2e.sh")
        let app = XCUIApplication()
        app.launchArguments = ["-debug-fresh", "-onboarded", "YES", "-debug-slow-motion", "-relayBaseURL", env["E2E_RELAY"] ?? "http://127.0.0.1:3000",
                               "-account-session", session]
        app.launch()
        open(app, "home-new-trip")
        XCTAssertFalse(app.staticTexts["form-assistant-title"].exists, "the panel is open before anything was sent")
        let input = app.textViews["说说这趟旅行，帮你填…"]
        type(input, "10 月 8 号去冲绳玩 5 天")
        record(app, "send", seconds: 3) { sendButton(app).tap() }
        let title = app.staticTexts["form-assistant-title"]
        XCTAssertTrue(title.waitForExistence(timeout: 10), "the panel did not open after sending")
        XCTAssertEqual(title.label, "让饭团帮你填")
        XCTAssertEqual(input.value as? String ?? "", "", "the input kept the sent text")

        let name = app.textFields["create-name"]
        let span = app.staticTexts["create-span"]
        record(app, "reply", seconds: 2.5) { XCTAssertTrue(span.waitForExistence(timeout: 120), "the AI did not fill the dates") }
        XCTAssertTrue(name.isHittable, "the form above the panel is covered")
        let top = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: name.frame.midX, dy: name.frame.midY))
        for _ in 0..<3 where !span.isHittable {
            top.press(forDuration: 0.05, thenDragTo: top.withOffset(CGVector(dx: 0, dy: -80)), withVelocity: .slow, thenHoldForDuration: 0.2)
        }
        XCTAssertTrue(span.isHittable, "the span line cannot be scrolled above the panel")
        XCTAssertTrue(app.descendants(matching: .any)["form-assistant-reply"].firstMatch.exists, "no reply under the bubble")

        type(input, "和小周一起")
        record(app, "resend", seconds: 2) { sendButton(app).tap() }
        XCTAssertTrue(app.buttons["停止生成"].waitForNonExistence(timeout: 120), "the second reply never finished")
        keep(app, "resend-reply")

        app.buttons["form-assistant-collapse"].tap()
        let expand = app.buttons["form-assistant-expand"]
        XCTAssertTrue(expand.waitForExistence(timeout: 10), "收起 left no 展开 header over the input")
        XCTAssertEqual(title.label, "让饭团帮你填")
        XCTAssertFalse(app.descendants(matching: .any)["form-assistant-reply"].firstMatch.exists, "the transcript stayed after 收起")
        keep(app, "collapsed-with-conversation")

        expand.tap()
        XCTAssertTrue(app.buttons["form-assistant-collapse"].waitForExistence(timeout: 10), "展开 did not reopen the panel")
        XCTAssertTrue(app.descendants(matching: .any)["form-assistant-reply"].firstMatch.waitForExistence(timeout: 10), "the reopened panel has no transcript")
        XCTAssertEqual(input.value as? String ?? "", "", "展开 sent or restored text")
        keep(app, "reopened")

        app.buttons["form-assistant-collapse"].tap()
        XCTAssertTrue(expand.waitForExistence(timeout: 10))
        type(input, "住那霸")
        record(app, "collapsed-send", seconds: 3) { sendButton(app).tap() }
        XCTAssertTrue(app.buttons["form-assistant-collapse"].waitForExistence(timeout: 10), "sending from the collapsed row did not reopen the panel")
        XCTAssertTrue(app.buttons["停止生成"].waitForNonExistence(timeout: 120), "the third reply never finished")
    }

    func testPlanFormAIHighlightsTheFieldsItFills() throws {
        let session = try XCTUnwrap(env["E2E_SESSION"], "needs E2E_SESSION; run through scripts/sim-e2e.sh")
        let app = XCUIApplication()
        app.launchArguments = ["-debug-fresh", "-onboarded", "YES", "-relayBaseURL", env["E2E_RELAY"] ?? "http://127.0.0.1:3000", "-account-session", session]
        app.launch()
        createTrip(app, "大阪")
        let addPlan = app.descendants(matching: .any)["在这天添加行程"].firstMatch
        XCTAssertTrue(addPlan.waitForExistence(timeout: 10))
        addPlan.tap()
        let input = app.textViews["如「25 号晚上 7 点叙々苑，4 个人」"]
        XCTAssertFalse(app.staticTexts["form-assistant-title"].exists, "the plan panel shows a header before any conversation")
        type(input, "晚上 7 点吃叙々苑")
        sendButton(app).tap()
        let title = app.textFields.matching(NSPredicate(format: "placeholderValue == '标题' OR placeholderValue == '航班号、车次或标题'")).firstMatch
        record(app, "plan-reply", seconds: 2) {
            let filled = expectation(for: NSPredicate(format: "value CONTAINS '叙々苑'"), evaluatedWith: title)
            XCTAssertEqual(XCTWaiter.wait(for: [filled], timeout: 120), .completed, "the AI did not fill the plan title")
        }
        XCTAssertEqual(app.staticTexts["form-assistant-title"].label, "让饭团帮你填")
    }

    private func sendButton(_ app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(identifier: "发送给饭团").matching(NSPredicate(format: "isEnabled == true")).firstMatch
    }

    private func record(_ app: XCUIApplication, _ name: String, seconds: TimeInterval, _ action: () -> Void) {
        let start = Date()
        let frames = NSMutableArray()
        let done = DispatchSemaphore(value: 0)
        let lock = NSLock()
        nonisolated(unsafe) var finishedAt: Date?
        var finished: Date? { lock.withLock { finishedAt } }
        DispatchQueue.global(qos: .userInteractive).async {
            while finished.map({ Date().timeIntervalSince($0) < seconds }) ?? true {
                let elapsed = Date().timeIntervalSince(start)
                let screenshot = XCUIScreen.main.screenshot()
                if frames.count > 20 && finished == nil { frames.removeObject(at: 0) }
                frames.add((elapsed, screenshot))
            }
            done.signal()
        }
        action()
        let tapped = Date().timeIntervalSince(start)
        lock.withLock { finishedAt = Date() }
        done.wait()
        for case let (elapsed, screenshot) as (TimeInterval, XCUIScreenshot) in frames {
            let shot = XCTAttachment(screenshot: screenshot)
            shot.name = String(format: "%@-t%.2fs-actionReturned%.2fs", name, elapsed, tapped)
            shot.lifetime = .keepAlways
            add(shot)
        }
    }

    private func launch() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-debug-fresh", "-onboarded", "YES", "-account-signed-out", "-relayBaseURL", env["E2E_RELAY"] ?? "http://127.0.0.1:3000"]
        app.launch()
        return app
    }

    private func open(_ app: XCUIApplication, _ item: String) {
        let add = app.buttons["home-add"]
        XCTAssertTrue(add.waitForExistence(timeout: 20))
        add.tap()
        app.buttons[item].tap()
        XCTAssertTrue(app.textFields["create-name"].waitForExistence(timeout: 10))
    }

    private func createTrip(_ app: XCUIApplication, _ name: String) {
        open(app, "home-new-trip")
        type(app.textFields["create-name"], name)
        fillMyName(app)
        dismissKeyboard(app)
        app.buttons["date-start"].tap()
        app.buttons["date-end"].tap()
        app.buttons["create-confirm"].tap()
        XCTAssertTrue(app.textFields["create-name"].waitForNonExistence(timeout: 10), "the form stayed open")
        XCTAssertTrue(app.navigationBars[name].waitForExistence(timeout: 15), "the new trip did not open")
        let footprint = app.buttons["footprint-permission-continue"]
        if footprint.waitForExistence(timeout: 3) {
            app.buttons["不用了"].firstMatch.tap()
            XCTAssertTrue(footprint.waitForNonExistence(timeout: 5), "the footprint intro stayed open")
        }
        showJourney(app, name)
    }

    private func showJourney(_ app: XCUIApplication, _ name: String) {
        app.navigationBars[name].buttons.matching(NSPredicate(format: "label BEGINSWITH %@", name + ",")).firstMatch.tap()
        let travel = app.buttons.matching(NSPredicate(format: "label BEGINSWITH '旅行'")).firstMatch
        XCTAssertTrue(travel.waitForExistence(timeout: 5), "the trip title has no view menu")
        travel.tap()
        XCTAssertTrue(app.descendants(matching: .any)["在这天添加行程"].firstMatch.waitForExistence(timeout: 10), "the 旅行 view has no journey")
    }

    private func openSettings(_ app: XCUIApplication, _ title: String) {
        app.buttons["更多"].firstMatch.tap()
        app.buttons[title].firstMatch.tap()
        XCTAssertTrue(app.navigationBars[title].waitForExistence(timeout: 10))
    }

    private func pickDay(_ app: XCUIApplication, picker: String, daysFromToday offset: Int) {
        let target = Calendar.current.date(byAdding: .day, value: offset, to: Date())!
        app.datePickers[picker].firstMatch.tap()
        if !Calendar.current.isDate(target, equalTo: Date(), toGranularity: .month) {
            app.buttons.matching(NSPredicate(format: "label == 'Next Month' OR label == '下个月'")).firstMatch.tap()
        }
        let parts = Calendar.current.dateComponents([.month, .day], from: target)
        let english = DateFormatter()
        english.locale = Locale(identifier: "en_US_POSIX")
        let month = english.monthSymbols[parts.month! - 1]
        let day = app.buttons.matching(NSPredicate(format: "label CONTAINS %@ OR label ENDSWITH %@ OR label CONTAINS %@",
            ", \(parts.day!) \(month)", " \(month) \(parts.day!)", "\(parts.month!)月\(parts.day!)日")).firstMatch
        XCTAssertTrue(day.waitForExistence(timeout: 5), "no calendar day for \(target):\n\(app.debugDescription)")
        day.tap()
        app.navigationBars.staticTexts.firstMatch.tap()
        XCTAssertTrue(day.waitForNonExistence(timeout: 5), "the calendar stayed open")
    }

    private func currencyRow(_ app: XCUIApplication, _ title: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label == %@ OR label BEGINSWITH %@", title, title + ",")).firstMatch
    }

    private func label(_ app: XCUIApplication, _ id: String) -> String {
        let element = app.staticTexts[id]
        return element.waitForExistence(timeout: 5) ? element.label : ""
    }

    private func type(_ field: XCUIElement, _ text: String) {
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        field.typeText(text)
    }

    private func fillMyName(_ app: XCUIApplication) {
        let me = app.textFields["create-my-name"]
        if me.exists { type(me, "小林") }
    }

    private func dismissKeyboard(_ app: XCUIApplication) {
        if app.keyboards.firstMatch.exists { app.typeText("\n") }
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5), "the keyboard stayed up")
    }

    private func scrollTo(_ app: XCUIApplication, _ element: XCUIElement) {
        _ = element.waitForExistence(timeout: 3)
        for up in [true, true, true, true, false, false, false, false] where !(element.exists && element.isHittable) {
            up ? app.swipeUp() : app.swipeDown()
        }
        XCTAssertTrue(element.waitForExistence(timeout: 10))
    }

    private func keep(_ app: XCUIApplication, _ name: String) {
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = name
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }
}
