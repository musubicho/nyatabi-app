import XCTest

final class LedgerPageUITests: XCTestCase {
    private let env = ProcessInfo.processInfo.environment

    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor func testComposerKeepsItsHeightAfterReturningFromChat() {
        let app = XCUIApplication()
        app.launchArguments = ["-debug-fresh", "-debug-seed", "-onboarded", "YES", "-account-signed-out", "-developer.sandbox", "YES", "-ai.source", "local", "-debug-open", "open-ledger:春节聚餐", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        let input = app.textViews["Ask about expenses and balances…"]
        XCTAssertTrue(input.waitForExistence(timeout: 20), app.debugDescription)
        let collapsedHeight = input.frame.height
        input.tap()
        let chat = app.buttons["春节聚餐"]
        XCTAssertTrue(chat.waitForExistence(timeout: 5), app.debugDescription)
        let expandedHeight = input.frame.height
        XCTAssertGreaterThan(expandedHeight, collapsedHeight)
        keep(app, "composer-before-chat")
        chat.tap()
        XCTAssertTrue(app.staticTexts["Local AI isn't set up. Tap to set it up."].waitForExistence(timeout: 5), app.debugDescription)
        app.buttons["composer-notice"].tap()
        XCTAssertTrue(app.navigationBars["Local AI"].waitForExistence(timeout: 5))
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.buttons["composer-notice"].waitForExistence(timeout: 5))
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Completed · Read-only analysis"].waitForExistence(timeout: 5))
        keep(app, "composer-returned")
        XCTAssertEqual(input.frame.height, collapsedHeight, accuracy: 1)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35)).tap()
        XCTAssertEqual(input.frame.height, collapsedHeight, accuracy: 1)
        keep(app, "composer-returned-collapsed")
        input.tap()
        XCTAssertTrue(chat.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertEqual(input.frame.height, expandedHeight, accuracy: 1)
        keep(app, "composer-returned-focused")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35)).tap()
        XCTAssertEqual(input.frame.height, collapsedHeight, accuracy: 1)
    }

    @MainActor func testCompletedTripKeepsAnalysisAndRestoresEditingWhenReopened() {
        let app = XCUIApplication()
        app.launchArguments = ["-debug-fresh", "-debug-seed", "-onboarded", "YES", "-account-signed-out", "-developer.sandbox", "YES", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        let trip = app.staticTexts["日本旅行 2026.09"].firstMatch
        XCTAssertTrue(trip.waitForExistence(timeout: 20), app.debugDescription)
        trip.press(forDuration: 1)
        let finish = app.buttons["Mark as Done"]
        XCTAssertTrue(finish.waitForExistence(timeout: 5), app.debugDescription)
        finish.tap()
        if app.alerts.firstMatch.waitForExistence(timeout: 2) { app.alerts.buttons["Mark as Done"].tap() }
        let done = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Done")).firstMatch
        for _ in 0..<5 where !done.isHittable { app.swipeUp() }
        XCTAssertTrue(done.waitForExistence(timeout: 5), app.debugDescription)
        done.tap()
        XCTAssertTrue(trip.waitForExistence(timeout: 5))
        trip.tap()
        let analysis = app.textViews["Ask about expenses and balances…"]
        XCTAssertTrue(analysis.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(analysis.isEnabled)
        XCTAssertFalse(app.buttons["Add Expense"].exists)
        XCTAssertFalse(app.buttons["Add Receipt"].isHittable)
        if app.buttons["Add Receipt"].exists { XCTAssertFalse(app.buttons["Add Receipt"].isEnabled) }
        app.buttons["More"].tap()
        XCTAssertFalse(app.buttons["Trip Settings"].isEnabled)
        XCTAssertTrue(app.buttons["Stats"].isEnabled)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.08, dy: 0.5)).tap()
        keep(app, "completed-readonly-trip")
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(trip.waitForExistence(timeout: 5))
        trip.press(forDuration: 1)
        XCTAssertTrue(app.buttons["Reopen"].waitForExistence(timeout: 5))
        app.buttons["Reopen"].tap()
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(trip.waitForExistence(timeout: 5))
        trip.tap()
        XCTAssertTrue(app.buttons["Add Expense"].waitForExistence(timeout: 5), app.debugDescription)
        keep(app, "reopened-editable-trip")
    }

    func testLedgerKeepsItsNavigationIdentityWhileTheHeaderScrolls() {
        let app = XCUIApplication()
        app.launchArguments = ["-debug-fresh", "-debug-seed", "-onboarded", "YES", "-account-signed-out", "-debug-open", "open-ledger"]
        app.launch()
        let navigation = app.navigationBars["日本旅行 2026.09"]
        XCTAssertTrue(navigation.waitForExistence(timeout: 20), "the faded title should still identify the screen for accessibility")
        XCTAssertTrue(any(app, "label CONTAINS %@", "去程航班").waitForExistence(timeout: 10), "the trip journey should open on day 1")
        keep(app, "navigation-header-visible")
        app.swipeUp()
        XCTAssertTrue(navigation.exists, "scrolling must not replace the navigation title")
        keep(app, "navigation-header-pinned")
        app.swipeDown()
        XCTAssertTrue(navigation.exists, "reversing the scroll must preserve the screen's navigation identity")
        keep(app, "navigation-header-returned")
    }

    func testBeforeDepartureTheTripShowsProgressNextStepsAndFoldsBlankDays() {
        let app = launch()
        createTrip(app, "石垣", member: "阿树")

        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH '出发前 · 还有 '")).firstMatch.waitForExistence(timeout: 10), "no 出发前 caption")
        for cell in ["框架", "想去", "机票 · 酒店", "每天安排"] {
            XCTAssertTrue(any(app, "label BEGINSWITH %@", cell).exists, "the grid has no \(cell)")
        }
        XCTAssertTrue(app.staticTexts["下一步"].exists, "no 下一步 section")
        XCTAssertTrue(item(app, "checklist-lodging").label.contains("还没加住宿"), "lodging row is \(item(app, "checklist-lodging").label)")
        XCTAssertTrue(item(app, "checklist-ideas").label.contains("加几个想去的地方"), "ideas row is \(item(app, "checklist-ideas").label)")
        XCTAssertTrue(item(app, "checklist-invite").label.contains("阿树还没加入"), "invite row is \(item(app, "checklist-invite").label)")
        let run = item(app, "journey-blank-run")
        XCTAssertTrue(run.label.contains("5 天还没安排"), "blank run is \(run.label)")
        XCTAssertFalse(addDay(app).exists, "a blank day is shown on its own")
        keep(app, "upcoming-folded")

        run.tap()
        XCTAssertTrue(addDay(app).waitForExistence(timeout: 5), "the run did not expand")
        XCTAssertTrue(gone(app, "journey-blank-run"), "the run stayed folded")
        keep(app, "upcoming-expanded")

        app.navigationBars.buttons.element(boundBy: 0).tap()
        let open = app.buttons["打开旅行"]
        XCTAssertTrue(open.waitForExistence(timeout: 10), "the home hero has no 打开旅行")
        open.tap()
        XCTAssertTrue(item(app, "journey-blank-run").label.contains("5 天还没安排"), "the run did not fold again on re-entry")

        item(app, "journey-blank-run").tap()
        XCTAssertTrue(addDay(app).waitForExistence(timeout: 5), "the run did not expand")
        addDay(app).tap()
        addPlan(app, "首里城")
        XCTAssertTrue(addDay(app, at: 1).waitForExistence(timeout: 5), "day 2 has no header")
        XCTAssertTrue(gone(app, "journey-blank-run"), "the rest of an opened run folded again after a plan landed on its first day")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(open.waitForExistence(timeout: 10))
        open.tap()

        item(app, "checklist-ideas").tap()
        addPlan(app, "美丽海水族馆")
        XCTAssertTrue(gone(app, "checklist-ideas"), "想去哪 stayed after adding an idea")

        app.buttons["更多"].firstMatch.tap()
        app.buttons["旅行设置"].firstMatch.tap()
        let newMember = app.textFields.matching(NSPredicate(format: "placeholderValue == '新成员名字'")).firstMatch
        for _ in 0..<5 where !newMember.isHittable { app.swipeUp() }
        type(newMember, "小雨")
        app.buttons["添加成员"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["小雨"].waitForExistence(timeout: 5), "the member was not added")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(waitFor(item(app, "checklist-invite"), "label CONTAINS '阿树、小雨还没加入'"), "invite row is \(item(app, "checklist-invite").label)")

        item(app, "checklist-invite").press(forDuration: 1.2)
        let dismiss = app.buttons["不需要"]
        XCTAssertTrue(dismiss.waitForExistence(timeout: 5), "no 不需要 in the long-press menu")
        dismiss.tap()
        XCTAssertTrue(gone(app, "checklist-invite"), "叫上同行人 stayed after 不需要")

        item(app, "checklist-lodging").tap()
        addPlan(app, "那霸住宿", kind: "住宿")
        XCTAssertTrue(item(app, "checklist-lodging").label.contains("那霸住宿 1 晚还没订"), "lodging row is \(item(app, "checklist-lodging").label)")
        let secondDay = addDay(app, at: 1)
        XCTAssertTrue(secondDay.waitForExistence(timeout: 5), "no 2nd day header")
        secondDay.tap()
        addPlan(app, "本部住宿", kind: "住宿")
        XCTAssertTrue(waitFor(item(app, "checklist-lodging"), "label CONTAINS '那霸住宿 1 晚、本部住宿 1 晚还没订'"), "lodging row is \(item(app, "checklist-lodging").label)")
        XCTAssertTrue(any(app, "label BEGINSWITH %@", "机票 · 酒店").label.contains("2 项未订"))
        let lastRun = app.descendants(matching: .any)["journey-blank-run"].firstMatch
        for _ in 0..<5 where !lastRun.exists { app.swipeUp() }
        XCTAssertTrue(lastRun.label.contains("2 天还没安排"), "the last two days did not fold")
        keep(app, "upcoming-two-stays")
        for _ in 0..<5 where !app.descendants(matching: .any)["checklist-lodging"].firstMatch.isHittable { app.swipeDown() }

        item(app, "checklist-lodging").tap()
        book(app, "A123")
        XCTAssertTrue(waitFor(item(app, "checklist-lodging"), "label CONTAINS '本部住宿 1 晚还没订' AND NOT label CONTAINS '那霸'"), "lodging row is \(item(app, "checklist-lodging").label)")
        item(app, "checklist-lodging").tap()
        book(app, "B456")
        XCTAssertTrue(gone(app, "checklist-lodging"), "订住宿 stayed after everything was booked")
        XCTAssertFalse(app.staticTexts["下一步"].exists, "下一步 stayed with nothing left")
        XCTAssertTrue(any(app, "label BEGINSWITH %@", "机票 · 酒店").label.contains("已订"))
        keep(app, "upcoming-all-done")
    }

    func testAskingWhereToGoOpensTheTripChatWithTheQuestionFilledIn() {
        let app = launch(signedIn: true)
        createTrip(app, "石垣", member: nil)
        let ideas = item(app, "checklist-ideas")
        XCTAssertTrue(ideas.label.contains("问 AI，或自己加"), "ideas row is \(ideas.label)")
        ideas.tap()
        let input = app.textViews.matching(NSPredicate(format: "value == '石垣还有哪些值得去？'")).firstMatch
        XCTAssertTrue(input.waitForExistence(timeout: 10), "the chat input is not prefilled")
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5), "the chat input is not focused")
        XCTAssertFalse(app.buttons["停止生成"].exists, "the question was sent")
        keep(app, "ideas-chat")
    }

    func testSoloLedgerHidesSplitControlsUntilAnotherParticipantIsAdded() {
        let app = launch()
        XCTAssertTrue(app.buttons["home-add"].waitForExistence(timeout: 20))
        app.buttons["home-add"].tap()
        app.buttons["home-new-ledger"].tap()
        type(app.textFields["create-name"], "日账")
        fillMyName(app)
        app.buttons["create-confirm"].tap()
        XCTAssertTrue(app.textViews["记一笔，比如「午饭 35」"].waitForExistence(timeout: 15))

        hittable(app.buttons.matching(NSPredicate(format: "label == '记一笔'"))).tap()
        let amount = app.textFields["金额"]
        XCTAssertTrue(amount.waitForExistence(timeout: 10))
        XCTAssertFalse(app.staticTexts["谁付的"].exists)
        XCTAssertFalse(app.staticTexts["谁分摊"].exists)
        type(amount, "199")
        type(app.textFields["商户或事项"], "优衣库")
        dismissKeyboard(app)
        hittable(app.buttons.matching(NSPredicate(format: "label == '更多'"))).tap()
        XCTAssertTrue(app.datePickers.firstMatch.waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["分摊方式"].exists)
        keep(app, "solo-expense-form")
        app.buttons["保存"].firstMatch.tap()
        XCTAssertTrue(amount.waitForNonExistence(timeout: 10))

        app.staticTexts["优衣库"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["消费详情"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.staticTexts["分账"].exists)
        XCTAssertFalse(any(app, "label CONTAINS %@", "应承担").exists)
        keep(app, "solo-expense-detail")
        app.navigationBars["消费详情"].buttons.element(boundBy: 1).tap()
        app.buttons["编辑"].tap()
        XCTAssertTrue(amount.waitForExistence(timeout: 10))
        XCTAssertFalse(app.staticTexts["谁付的"].exists)
        XCTAssertFalse(app.staticTexts["谁分摊"].exists)
        XCTAssertFalse(app.staticTexts["分摊方式"].exists)
        amount.tap()
        amount.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 3) + "299")
        app.buttons["保存"].firstMatch.tap()
        XCTAssertTrue(amount.waitForNonExistence(timeout: 10))
        XCTAssertTrue(any(app, "label CONTAINS %@", "299.00").exists)
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(item(app, "ledger-month-total").label.contains("299"))

        app.buttons["更多"].firstMatch.tap()
        app.buttons["账本设置"].tap()
        let member = app.textFields.matching(NSPredicate(format: "placeholderValue == '新成员名字'")).firstMatch
        for _ in 0..<5 where !member.isHittable { app.swipeUp() }
        type(member, "小雨")
        app.buttons["添加成员"].tap()
        XCTAssertTrue(app.staticTexts["小雨"].waitForExistence(timeout: 5))
        app.navigationBars.buttons.element(boundBy: 0).tap()

        app.staticTexts["优衣库"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["消费详情"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["分账"].exists, "a personal expense in a multi-person ledger still needs its ownership shown")
        XCTAssertTrue(any(app, "label CONTAINS %@", "应承担").exists)
        keep(app, "multi-person-expense-detail")
        app.navigationBars["消费详情"].buttons.element(boundBy: 1).tap()
        app.buttons["编辑"].tap()
        XCTAssertTrue(amount.waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["谁付的"].exists)
        XCTAssertTrue(app.staticTexts["谁分摊"].exists)
        keep(app, "multi-person-expense-form")
    }

    func testADailyLedgerShowsOneMonthAtATime() {
        let app = launch()
        let add = app.buttons["home-add"]
        XCTAssertTrue(add.waitForExistence(timeout: 20))
        add.tap()
        app.buttons["home-new-ledger"].tap()
        type(app.textFields["create-name"], "日常开销")
        fillMyName(app)
        app.buttons["create-confirm"].tap()
        XCTAssertTrue(app.textViews["记一笔，比如「午饭 35」"].waitForExistence(timeout: 15), "the ledger did not open")

        let now = Date()
        let month = Calendar.current.component(.month, from: now)
        let last = Calendar.current.component(.month, from: Calendar.current.date(byAdding: .month, value: -1, to: now)!)
        let label = app.staticTexts["ledger-month"]
        XCTAssertTrue(label.waitForExistence(timeout: 5), "no month switcher")
        XCTAssertTrue(label.label.hasSuffix("\(month)月"), "month is \(label.label)")
        XCTAssertFalse(app.buttons["month-next"].isEnabled, "next month is enabled on this month")
        XCTAssertFalse(any(app, "label CONTAINS %@", "分账").exists, "a one-person ledger shows 分账")

        writeExpense(app, "35", "午饭", lastMonth: false)
        writeExpense(app, "88", "上月房租", lastMonth: true)
        XCTAssertTrue(app.staticTexts["午饭"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.staticTexts["上月房租"].exists, "last month's expense shows in this month")
        XCTAssertTrue(item(app, "ledger-month-total").label.contains("1 笔"), "total is \(item(app, "ledger-month-total").label)")
        keep(app, "daily-this-month")

        app.buttons["month-previous"].tap()
        XCTAssertTrue(waitFor(label, "label ENDSWITH '\(last)月'"), "month is \(label.label)")
        XCTAssertTrue(app.staticTexts["上月房租"].waitForExistence(timeout: 5), "last month's list has no 上月房租")
        XCTAssertFalse(app.staticTexts["午饭"].exists, "this month's expense shows in last month")
        let total = item(app, "ledger-month-total").label
        XCTAssertTrue(total.contains("88") && total.contains("1 笔"), "total is \(total)")
        XCTAssertTrue(app.buttons["month-next"].isEnabled)
        keep(app, "daily-last-month")

        let search = app.descendants(matching: .any).matching(NSPredicate(format: "placeholderValue == '搜索商户、地点、成员' OR label == '搜索商户、地点、成员'")).firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 5), "no search field:\n\(app.debugDescription)")
        search.tap()
        search.typeText("午饭")
        XCTAssertTrue(app.staticTexts["午饭"].waitForExistence(timeout: 5), "search does not reach this month from last month")
        keep(app, "daily-search")
        app.buttons["清除"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["上月房租"].waitForExistence(timeout: 5), "clearing did not return to last month")
        XCTAssertFalse(app.staticTexts["午饭"].exists, "clearing did not return to last month")
        XCTAssertTrue(label.label.hasSuffix("\(last)月"))

        app.buttons["更多"].firstMatch.tap()
        let invite = app.buttons["邀请"]
        XCTAssertTrue(invite.waitForExistence(timeout: 5), "the menu has no 邀请")
        XCTAssertFalse(app.buttons["共享账本"].exists)
        invite.tap()
        XCTAssertTrue(app.navigationBars["邀请"].waitForExistence(timeout: 10), "the page title is not 邀请")
        keep(app, "invite")
    }

    func testTripPagesSayTripAndHomeAndNearbyUseTheCombinedWording() {
        let app = launch(signedIn: true)
        createTrip(app, "宫古岛", member: nil)

        app.buttons["更多"].firstMatch.tap()
        app.buttons["邀请"].firstMatch.tap()
        let leave = app.buttons["退出这趟旅行"].firstMatch
        for _ in 0..<5 where !leave.exists { app.swipeUp() }
        XCTAssertTrue(leave.exists, "the invite page leave button does not say 退出这趟旅行")
        XCTAssertFalse(app.buttons["退出这本账"].exists)
        app.navigationBars.buttons.element(boundBy: 0).tap()

        app.buttons["更多"].firstMatch.tap()
        app.buttons["旅行设置"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["旅行设置"].waitForExistence(timeout: 10), "the settings title does not say 旅行设置")
        let settlement = app.descendants(matching: .any)["结算币种"].firstMatch
        for _ in 0..<5 where !settlement.exists { app.swipeUp() }
        XCTAssertTrue(settlement.exists, "the settlement row is not 结算币种")
        app.navigationBars.buttons.element(boundBy: 0).tap()

        item(app, "checklist-ideas").tap()
        XCTAssertTrue(app.staticTexts["旅行对话"].waitForExistence(timeout: 10), "the trip chat subtitle is not 旅行对话")
        app.terminate()

        app.launchArguments = ["-onboarded", "YES", "-relayBaseURL", env["E2E_RELAY"] ?? "http://127.0.0.1:3000", "-debug-open", "open-home-chat"] + (env["E2E_SESSION"].map { ["-account-session", $0] } ?? [])
        app.launch()
        XCTAssertTrue(app.staticTexts["新旅行"].waitForExistence(timeout: 20), "the home chat subtitle is not 新旅行")
        app.terminate()

        app.launchArguments = ["-onboarded", "YES", "-account-signed-out", "-relayBaseURL", env["E2E_RELAY"] ?? "http://127.0.0.1:3000"]
        app.launch()
        let add = app.buttons["home-add"]
        XCTAssertTrue(add.waitForExistence(timeout: 20))
        add.tap()
        app.buttons["home-join-nearby"].tap()
        XCTAssertTrue(app.navigationBars["加入附近的旅行或账本"].waitForExistence(timeout: 10), "the nearby page title is not 加入附近的旅行或账本")
    }

    private func launch(signedIn: Bool = false) -> XCUIApplication {
        let app = XCUIApplication()
        let account = signedIn ? env["E2E_SESSION"].map { ["-account-session", $0] } ?? [] : ["-account-signed-out"]
        app.launchArguments = ["-debug-fresh", "-onboarded", "YES", "-relayBaseURL", env["E2E_RELAY"] ?? "http://127.0.0.1:3000"] + account
        app.launch()
        return app
    }

    private func createTrip(_ app: XCUIApplication, _ name: String, member: String?) {
        let add = app.buttons["home-add"]
        XCTAssertTrue(add.waitForExistence(timeout: 20))
        add.tap()
        app.buttons["home-new-trip"].tap()
        type(app.textFields["create-name"], name)
        fillMyName(app)
        if let member {
            type(app.textFields.matching(NSPredicate(format: "placeholderValue == '添加同行人'")).firstMatch, member + "\n")
        }
        dismissKeyboard(app)
        app.buttons["date-start"].tap()
        pickDay(app, picker: "date-start", daysFromToday: 3)
        app.buttons["date-end"].tap()
        pickDay(app, picker: "date-end", daysFromToday: 7)
        XCTAssertEqual(app.staticTexts["create-span"].label, "5 天 4 晚")
        app.buttons["create-confirm"].tap()
        XCTAssertTrue(app.textFields["create-name"].waitForNonExistence(timeout: 10), "the form stayed open")
        XCTAssertTrue(app.staticTexts[name].waitForExistence(timeout: 15), "the new trip did not open")
    }

    private func addPlan(_ app: XCUIApplication, _ title: String, kind: String? = nil) {
        let field = app.textFields.matching(NSPredicate(format: "placeholderValue == '标题' OR placeholderValue == '航班号、车次或标题'")).firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10), "the plan form did not open")
        if let kind { app.buttons[kind].firstMatch.tap() }
        type(field, title)
        app.buttons["添加"].firstMatch.tap()
        XCTAssertTrue(field.waitForNonExistence(timeout: 10), "the plan form stayed open")
    }

    private func book(_ app: XCUIApplication, _ number: String) {
        XCTAssertTrue(app.buttons["完成"].firstMatch.waitForExistence(timeout: 10), "the plan form did not open")
        let field = app.textFields.matching(NSPredicate(format: "placeholderValue == '订单号'")).firstMatch
        if !field.exists { hittable(app.buttons.matching(NSPredicate(format: "label == '更多'"))).tap() }
        for _ in 0..<3 where !field.isHittable { app.swipeUp() }
        type(field, number)
        app.buttons["完成"].firstMatch.tap()
        XCTAssertTrue(field.waitForNonExistence(timeout: 10), "the plan form stayed open")
    }

    private func writeExpense(_ app: XCUIApplication, _ amount: String, _ merchant: String, lastMonth: Bool) {
        hittable(app.buttons.matching(NSPredicate(format: "label == '记一笔'"))).tap()
        let amountField = app.textFields["金额"]
        XCTAssertTrue(amountField.waitForExistence(timeout: 10), "the expense form did not open")
        type(amountField, amount)
        type(app.textFields["商户或事项"], merchant)
        if lastMonth {
            dismissKeyboard(app)
            hittable(app.buttons.matching(NSPredicate(format: "label == '更多'"))).tap()
            let picker = app.datePickers.firstMatch
            XCTAssertTrue(picker.waitForExistence(timeout: 5), "no date picker")
            let dateButton = picker.buttons.firstMatch
            (dateButton.exists ? dateButton : picker).tap()
            hittable(app.buttons.matching(NSPredicate(format: "label == 'Previous Month' OR label == '上个月'"))).tap()
            let target = Calendar.current.date(byAdding: .month, value: -1, to: Date())!
            tapCalendarDay(app, Calendar.current.date(bySetting: .day, value: 15, of: target) ?? target)
            app.navigationBars.staticTexts["记一笔"].firstMatch.tap()
        }
        app.buttons["保存"].firstMatch.tap()
        XCTAssertTrue(amountField.waitForNonExistence(timeout: 10), "the expense form stayed open")
    }

    private func pickDay(_ app: XCUIApplication, picker: String, daysFromToday offset: Int) {
        let target = Calendar.current.date(byAdding: .day, value: offset, to: Date())!
        app.datePickers[picker].firstMatch.tap()
        if !Calendar.current.isDate(target, equalTo: Date(), toGranularity: .month) {
            app.buttons.matching(NSPredicate(format: "label == 'Next Month' OR label == '下个月'")).firstMatch.tap()
        }
        tapCalendarDay(app, target)
        app.navigationBars.staticTexts.firstMatch.tap()
    }

    private func tapCalendarDay(_ app: XCUIApplication, _ target: Date) {
        let parts = Calendar.current.dateComponents([.month, .day], from: target)
        let english = DateFormatter()
        english.locale = Locale(identifier: "en_US_POSIX")
        let month = english.monthSymbols[parts.month! - 1]
        let day = app.buttons.matching(NSPredicate(format: "label CONTAINS %@ OR label ENDSWITH %@ OR label CONTAINS %@",
            ", \(parts.day!) \(month)", " \(month) \(parts.day!)", "\(parts.month!)月\(parts.day!)日")).firstMatch
        XCTAssertTrue(day.waitForExistence(timeout: 5), "no calendar day for \(target):\n\(app.debugDescription)")
        day.tap()
    }

    private func addDay(_ app: XCUIApplication, at index: Int = 0) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: "在这天添加行程").element(boundBy: index)
    }

    private func item(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        let element = app.descendants(matching: .any)[id].firstMatch
        XCTAssertTrue(element.waitForExistence(timeout: 10), "no \(id)")
        return element
    }

    private func gone(_ app: XCUIApplication, _ id: String) -> Bool {
        app.descendants(matching: .any)[id].firstMatch.waitForNonExistence(timeout: 10)
    }

    private func any(_ app: XCUIApplication, _ format: String, _ value: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: format, value)).firstMatch
    }

    private func hittable(_ query: XCUIElementQuery) -> XCUIElement {
        let first = query.firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 10), "no element for \(query)")
        return query.allElementsBoundByIndex.last { $0.isHittable } ?? first
    }

    private func waitFor(_ element: XCUIElement, _ format: String) -> Bool {
        XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: format), object: element)], timeout: 10) == .completed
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
        if app.keyboards.firstMatch.exists, app.keyboards.buttons["Done"].exists { app.keyboards.buttons["Done"].tap() }
    }

    private func keep(_ app: XCUIApplication, _ name: String) {
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = name
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }
}
