import XCTest

final class SignInPanelUITests: XCTestCase {
    private let env = ProcessInfo.processInfo.environment
    private var relay: String { env["E2E_RELAY"] ?? "http://127.0.0.1:3000" }

    override func setUp() {
        continueAfterFailure = false
    }

    func testNoticeUsesFullLoginAndMessageUsesSheetWithManualContinuation() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SIMULATOR_DEVICE_NAME"]?.hasPrefix("Nyatabi Billing QA") == true)
        let app = launchSignedOut()
        let notice = app.buttons.matching(identifier: "composer-notice").matching(NSPredicate(format: "label != ''")).firstMatch
        XCTAssertTrue(notice.waitForExistence(timeout: 15))
        notice.tap()
        let full = app.staticTexts["login-title"]
        XCTAssertTrue(full.waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["sign-in-title"].exists)
        XCTAssertTrue(app.buttons["sign-in-apple"].isHittable)
        XCTAssertTrue(app.buttons["sign-in-lobehub"].isHittable)
        app.buttons["login-close"].tap()
        XCTAssertTrue(full.waitForNonExistence(timeout: 5))
        XCTAssertTrue(notice.isHittable)

        let sentence = "下个月和小周去京都三天"
        send(app, sentence)
        expectPanel(app, title: "登录后，饭团接着帮你", sentence: sentence)
        XCTAssertFalse(full.exists)
        app.buttons["sign-in-manual"].tap()
        XCTAssertTrue(app.staticTexts["sign-in-title"].waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.navigationBars["新旅行"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.textFields["create-name"].isHittable)
    }

    func testHomeSentenceOpensThePanelAndManualOpensTheNewTripForm() {
        let app = launchSignedOut()
        let notice = app.buttons["composer-notice"]
        XCTAssertTrue(notice.waitForExistence(timeout: 20), "the home composer has no sign-in notice")
        XCTAssertEqual(notice.label, "登录后用 AI · 每月有免费额度")
        XCTAssertEqual(notice.value as? String, "登录")
        keep(app, "home-notice")

        let sentence = "下个月和小周去京都三天"
        send(app, sentence)
        expectPanel(app, title: "登录后，饭团接着帮你", sentence: sentence)
        XCTAssertFalse(app.buttons["停止生成"].exists, "the sentence was sent while signed out")
        keep(app, "home-panel")

        app.buttons["sign-in-manual"].tap()
        XCTAssertTrue(app.navigationBars["新旅行"].waitForExistence(timeout: 10), "先自己填 did not open the new trip form")
        XCTAssertTrue(app.textFields["create-name"].exists)
    }

    func testLedgerSentenceOpensThePanelAndManualOpensTheExpenseForm() {
        let app = launchSignedOut()
        createLedger(app, "日常")
        let notice = app.buttons["composer-notice"]
        XCTAssertTrue(notice.waitForExistence(timeout: 10), "the ledger composer has no sign-in notice")
        XCTAssertEqual(notice.label, "登录后用 AI · 每月有免费额度")

        let sentence = "午饭 68 元"
        send(app, sentence)
        expectPanel(app, title: "登录后，饭团接着帮你", sentence: sentence)
        keep(app, "ledger-panel")

        app.buttons["sign-in-manual"].tap()
        XCTAssertTrue(app.staticTexts["记一笔"].waitForExistence(timeout: 10), "先自己填 did not open the expense form")
    }

    func testReceiptFromTheLibraryOpensThePreviewAndThePanelAndStaysUnrecognized() {
        let app = launchSignedOut()
        createLedger(app, "日常")
        app.buttons["添加小票"].firstMatch.tap()
        app.buttons["小票"].firstMatch.tap()
        let album = app.buttons["capture.album"]
        XCTAssertTrue(album.waitForExistence(timeout: 10), "小票 did not open the capture page")
        album.tap()
        let photo = app.images.matching(NSPredicate(format: "label BEGINSWITH 'Photo' OR label BEGINSWITH '照片,'")).firstMatch
        XCTAssertTrue(photo.waitForExistence(timeout: 15), "the photo picker shows no photos")
        photo.tap()
        let done = app.buttons.matching(NSPredicate(format: "label == '完成' OR label == '添加'")).firstMatch
        if done.waitForExistence(timeout: 3), done.isEnabled { done.tap() }

        let title = app.staticTexts["sign-in-title"]
        XCTAssertTrue(title.waitForExistence(timeout: 15), "no sign-in panel after picking a receipt")
        XCTAssertEqual(title.label, "小票已保存，登录后马上识别")
        expectButtons(app, apple: "通过 Apple 登录", lobehub: "通过 LobeHub 登录")
        XCTAssertTrue(app.navigationBars["小票"].exists, "the receipt page is not under the panel")
        keep(app, "receipt-panel")

        app.buttons["sign-in-manual"].tap()
        XCTAssertTrue(app.staticTexts["记一笔"].waitForExistence(timeout: 10), "先自己填 did not open the expense form")
        app.buttons["取消"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["记一笔"].waitForNonExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["receipt-notice"].waitForExistence(timeout: 10), "the receipt page shows no sign-in card")
        keep(app, "receipt-signed-out")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.staticTexts["待识别"].waitForExistence(timeout: 10), "the receipt is not listed as 待识别")
    }

    func testSignedInHomeSentenceGoesStraightToTheChat() throws {
        let session = try XCTUnwrap(env["E2E_SESSION"], "needs E2E_SESSION; run through scripts/sim-e2e.sh")
        let app = XCUIApplication()
        app.launchArguments = ["-debug-fresh", "-onboarded", "YES", "-relayBaseURL", relay, "-account-session", session]
        app.launch()
        let input = app.textViews.firstMatch
        XCTAssertTrue(input.waitForExistence(timeout: 20))
        XCTAssertFalse(app.buttons["composer-notice"].isHittable, "a signed-in home shows the sign-in notice")
        send(app, "下个月和小周去京都三天，先帮我想想住哪")
        XCTAssertTrue(app.buttons["停止生成"].waitForExistence(timeout: 30), "the sentence did not reach the chat")
        XCTAssertFalse(app.staticTexts["sign-in-title"].exists, "the sign-in panel opened while signed in")
        keep(app, "signed-in-chat")
        XCTAssertTrue(app.buttons["停止生成"].waitForNonExistence(timeout: 180), "reply never finished")
    }

    func testSigningInFromTheHomePanelSendsTheSentenceAndClearsTheNotice() throws {
        let app = try launchSignedOut(debugSession: XCTUnwrap(env["E2E_SESSION"], "needs E2E_SESSION; run through scripts/sim-e2e.sh"))
        let notice = app.buttons["composer-notice"]
        XCTAssertTrue(notice.waitForExistence(timeout: 20))
        XCTAssertTrue(notice.isHittable, "the signed-out home has no sign-in notice")
        let sentence = "下个月和小周去京都三天，先帮我想想住哪"
        send(app, sentence)
        expectPanel(app, title: "登录后，饭团接着帮你", sentence: sentence)

        app.buttons["signin-debug"].tap()
        XCTAssertTrue(app.staticTexts["sign-in-title"].waitForNonExistence(timeout: 20), "the panel stayed open after sign-in")
        XCTAssertTrue(app.staticTexts[sentence].waitForExistence(timeout: 20), "the chat does not show the kept sentence")
        let reply = app.descendants(matching: .any).matching(NSPredicate(format: "identifier == 'assistant-bubble' AND label != ''")).firstMatch
        XCTAssertTrue(reply.waitForExistence(timeout: 60), "no reply arrived for the kept sentence")
        XCTAssertTrue(app.buttons["停止生成"].waitForNonExistence(timeout: 180), "reply never finished")
        XCTAssertFalse(app.alerts.firstMatch.exists, "sending after sign-in raised an alert")
        keep(app, "home-auto-send-chat")

        app.buttons["BackButton"].firstMatch.tap()
        XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout: 10))
        expectGone(notice, "the home notice is still there after sign-in")
        keep(app, "home-after-sign-in")
    }

    func testSigningInFromTheLedgerNoticeClearsItInPlace() throws {
        let app = try launchSignedOut(debugSession: XCTUnwrap(env["E2E_SESSION"], "needs E2E_SESSION; run through scripts/sim-e2e.sh"))
        createLedger(app, "日常")
        let notice = app.buttons["composer-notice"]
        XCTAssertTrue(notice.waitForExistence(timeout: 10) && notice.isHittable, "the ledger composer has no sign-in notice")
        notice.tap()
        let heading = app.staticTexts["login-title"]
        XCTAssertTrue(heading.waitForExistence(timeout: 10), "tapping the notice did not open the full postcard")
        app.buttons["signin-debug"].tap()
        XCTAssertTrue(heading.waitForNonExistence(timeout: 20), "the postcard stayed open after sign-in")
        expectGone(notice, "the ledger notice did not clear itself after sign-in")
        keep(app, "ledger-after-sign-in")
    }

    func testNoticeCapsuleOnHomeLedgerAndChatInLightAndDark() {
        defer { XCUIDevice.shared.appearance = .light }
        for style in ["light", "dark"] {
            XCUIDevice.shared.appearance = style == "dark" ? .dark : .light
            let app = launchSignedOut()
            let notice = app.buttons["composer-notice"]
            XCTAssertTrue(notice.waitForExistence(timeout: 20))
            XCTAssertEqual(notice.label, "登录后用 AI · 每月有免费额度")
            keep(app, "notice-home-\(style)")
            createLedger(app, "日常")
            XCTAssertEqual(notice.label, "登录后用 AI · 每月有免费额度")
            keep(app, "notice-ledger-\(style)")
            app.buttons["添加小票"].firstMatch.tap()
            app.buttons["聊天记录"].firstMatch.tap()
            XCTAssertTrue(notice.waitForExistence(timeout: 10))
            XCTAssertEqual(notice.label, "登录后用 AI · 每月有免费额度")
            keep(app, "notice-chat-\(style)")
            app.terminate()
        }
    }

    func testCreateFormInlineCardDropsTheKeyboard() {
        let app = launchSignedOut()
        let add = app.buttons["home-add"]
        XCTAssertTrue(add.waitForExistence(timeout: 20))
        add.tap()
        app.buttons["home-new-trip"].tap()
        XCTAssertTrue(app.textFields["create-name"].waitForExistence(timeout: 10))
        send(app, "十月去冲绳玩 5 天", input: app.textViews["说说这趟旅行，帮你填…"])
        let heading = app.staticTexts["sign-in-title"]
        XCTAssertTrue(heading.waitForExistence(timeout: 10), "no inline sign-in card in the create form")
        XCTAssertEqual(heading.label, "登录后，饭团帮你填")
        XCTAssertEqual(app.staticTexts["form-assistant-title"].label, "让饭团帮你填")
        expectButtons(app, apple: "通过 Apple 登录", lobehub: "通过 LobeHub 登录")
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5), "the keyboard stayed up over the card")
        XCTAssertTrue(app.buttons["sign-in-manual"].isHittable, "the card's 先自己填 is covered")
        XCTAssertTrue(heading.isHittable, "the card's title is scrolled out of the panel")
        keep(app, "create-form-card")
    }

    func testPlanFormShowsTheCompactCard() {
        let app = launchSignedOut()
        createLedger(app, "京都", dated: true)
        app.navigationBars["京都"].buttons.matching(NSPredicate(format: "label BEGINSWITH '京都,'")).firstMatch.tap()
        let travel = app.buttons.matching(NSPredicate(format: "label BEGINSWITH '旅行'")).firstMatch
        XCTAssertTrue(travel.waitForExistence(timeout: 5), "the trip title has no view menu")
        travel.tap()
        let addPlan = app.descendants(matching: .any)["在这天添加行程"].firstMatch
        XCTAssertTrue(addPlan.waitForExistence(timeout: 10), "the trip has no journey")
        addPlan.tap()
        let input = app.textViews["如「25 号晚上 7 点叙々苑，4 个人」"]
        XCTAssertTrue(input.waitForExistence(timeout: 10), "the plan form did not open")
        let sentence = "晚上 7 点吃叙々苑"
        send(app, sentence, input: input)
        let heading = app.staticTexts["sign-in-title"]
        XCTAssertTrue(heading.waitForExistence(timeout: 10), "no compact sign-in card in the plan form")
        XCTAssertEqual(heading.label, "登录后，饭团帮你填这一项")
        XCTAssertEqual(app.staticTexts["form-assistant-title"].label, "让饭团帮你填")
        expectButtons(app, apple: "通过 Apple 登录", lobehub: "通过 LobeHub 登录")
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5), "the keyboard stayed up over the card")
        XCTAssertTrue(app.buttons["sign-in-manual"].isHittable, "the card's 先自己填 is covered")
        XCTAssertTrue(heading.isHittable, "the card's title is scrolled out of the panel")
        keep(app, "plan-compact-card")
        app.buttons["sign-in-manual"].tap()
        XCTAssertTrue(heading.waitForNonExistence(timeout: 5), "先自己填 did not fold the card")
        XCTAssertTrue(app.buttons["form-assistant-expand"].waitForExistence(timeout: 5), "先自己填 left no 展开 row over the input")
        XCTAssertEqual(input.value as? String, sentence, "先自己填 dropped the sentence from the input")
    }

    func testUnconfiguredLocalAIKeepsTheSettingsAlertInsteadOfThePanel() {
        let app = XCUIApplication()
        app.launchArguments = ["-debug-fresh", "-onboarded", "YES", "-account-signed-out", "-debug.aiSource", "local"]
        app.launch()
        send(app, "下个月和小周去京都三天")
        let allow = app.buttons["ai-consent-allow"]
        if allow.waitForExistence(timeout: 5) { allow.tap() }
        let alert = app.alerts["没能完成"]
        XCTAssertTrue(alert.waitForExistence(timeout: 10), "an unconfigured local AI raised no alert")
        XCTAssertFalse(app.staticTexts["sign-in-title"].exists, "the sign-in panel opened for the local AI")
        alert.buttons["设置"].tap()
        XCTAssertTrue(app.navigationBars["本地 AI"].waitForExistence(timeout: 10), "设置 did not open the local AI settings")
    }

    private func launchSignedOut(debugSession: String? = nil) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-debug-fresh", "-onboarded", "YES", "-account-signed-out", "-relayBaseURL", relay]
            + (debugSession.map { ["-debug-panel-session", $0] } ?? [])
        app.launch()
        return app
    }

    private func expectGone(_ element: XCUIElement, _ message: String) {
        let gone = expectation(for: NSPredicate(format: "hittable == false"), evaluatedWith: element)
        XCTAssertEqual(XCTWaiter.wait(for: [gone], timeout: 10), .completed, message)
    }

    private func createLedger(_ app: XCUIApplication, _ name: String, dated: Bool = false) {
        let add = app.buttons["home-add"]
        XCTAssertTrue(add.waitForExistence(timeout: 20))
        add.tap()
        app.buttons[dated ? "home-new-trip" : "home-new-ledger"].tap()
        let field = app.textFields["create-name"]
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        field.typeText(name)
        let me = app.textFields["create-my-name"]
        if me.exists {
            me.tap()
            me.typeText("小林")
        }
        if dated {
            if app.keyboards.firstMatch.exists { app.typeText("\n") }
            XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5), "the keyboard stayed up over the date rows")
            app.buttons["date-start"].tap()
            app.buttons["date-end"].tap()
        }
        app.buttons["create-confirm"].tap()
        XCTAssertTrue(app.buttons["添加小票"].waitForExistence(timeout: 15), "the new ledger did not open")
    }

    private func send(_ app: XCUIApplication, _ text: String, input: XCUIElement? = nil) {
        let input = input ?? app.textViews.firstMatch
        XCTAssertTrue(input.waitForExistence(timeout: 10), "no input")
        input.tap()
        if !app.keyboards.firstMatch.waitForExistence(timeout: 5) { input.tap() }
        input.typeText(text)
        app.buttons.matching(identifier: "发送给饭团").matching(NSPredicate(format: "isEnabled == true")).firstMatch.tap()
    }

    private func expectPanel(_ app: XCUIApplication, title: String, sentence: String) {
        let heading = app.staticTexts["sign-in-title"]
        XCTAssertTrue(heading.waitForExistence(timeout: 10), "no sign-in panel")
        XCTAssertEqual(heading.label, title)
        XCTAssertEqual(app.staticTexts["sign-in-pending-text"].label, sentence)
        expectButtons(app, apple: "通过 Apple 登录", lobehub: "通过 LobeHub 登录")
    }

    private func expectButtons(_ app: XCUIApplication, apple: String, lobehub: String) {
        XCTAssertEqual(app.buttons["sign-in-apple"].label, apple, "the postcard has no Apple button")
        XCTAssertEqual(app.buttons["sign-in-lobehub"].label, lobehub, "the postcard has no LobeHub button")
        XCTAssertTrue(app.buttons["sign-in-apple"].isHittable && app.buttons["sign-in-lobehub"].isHittable, "a sign-in button is covered")
    }

    private func keep(_ app: XCUIApplication, _ name: String) {
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = name
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }
}
