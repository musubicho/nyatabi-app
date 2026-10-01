import XCTest

final class SignInPanelUITests: XCTestCase {
    private let env = ProcessInfo.processInfo.environment
    private var relay: String { env["E2E_RELAY"] ?? "http://127.0.0.1:3000" }

    override func setUp() {
        continueAfterFailure = false
    }

    func testHomeSentenceOpensThePanelAndManualOpensTheNewTripForm() {
        let app = launchSignedOut()
        let notice = app.buttons["composer-notice"]
        XCTAssertTrue(notice.waitForExistence(timeout: 20), "the home composer has no sign-in notice")
        XCTAssertEqual(notice.label, "登录后，AI 帮你排行程、记账 · 每月有免费额度")
        XCTAssertEqual(notice.value as? String, "登录")
        keep(app, "home-notice")

        let sentence = "下个月和小周去京都三天"
        send(app, sentence)
        expectPanel(app, title: "登录后，AI 接着帮你", sentence: sentence)
        XCTAssertFalse(app.buttons["停止生成"].exists, "the sentence was sent while signed out")
        keep(app, "home-panel")

        app.buttons["sign-in-manual"].tap()
        XCTAssertTrue(app.textFields["create-name"].waitForExistence(timeout: 10), "先自己填 did not open the new trip form")
    }

    func testLedgerSentenceOpensThePanelAndManualOpensTheExpenseForm() {
        let app = launchSignedOut()
        createLedger(app, "日常")
        let notice = app.buttons["composer-notice"]
        XCTAssertTrue(notice.waitForExistence(timeout: 10), "the ledger composer has no sign-in notice")
        XCTAssertEqual(notice.label, "登录后，AI 帮你记账 · 每月有免费额度")

        let sentence = "午饭 68 元"
        send(app, sentence)
        expectPanel(app, title: "登录后，AI 接着帮你", sentence: sentence)
        keep(app, "ledger-panel")

        app.buttons["sign-in-manual"].tap()
        XCTAssertTrue(app.staticTexts["记一笔"].waitForExistence(timeout: 10), "先自己填 did not open the expense form")
    }

    func testReceiptFromTheLibraryOpensThePreviewAndThePanelAndStaysUnrecognized() {
        let app = launchSignedOut()
        createLedger(app, "日常")
        app.buttons["添加小票"].firstMatch.tap()
        app.buttons["照片图库"].firstMatch.tap()
        let photo = app.images.matching(NSPredicate(format: "label BEGINSWITH 'Photo'")).firstMatch
        XCTAssertTrue(photo.waitForExistence(timeout: 15), "the photo picker shows no photos")
        photo.tap()

        let title = app.staticTexts["sign-in-title"]
        XCTAssertTrue(title.waitForExistence(timeout: 15), "no sign-in panel after picking a receipt")
        XCTAssertEqual(title.label, "小票已保存，登录后马上识别")
        XCTAssertTrue(app.navigationBars["待识别"].exists, "the receipt preview is not under the panel")
        keep(app, "receipt-panel")

        app.buttons["sign-in-manual"].tap()
        XCTAssertTrue(app.staticTexts["记一笔"].waitForExistence(timeout: 10), "先自己填 did not open the expense form")
        app.buttons["取消"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["记一笔"].waitForNonExistence(timeout: 10))
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.staticTexts["小票 · 待识别"].waitForExistence(timeout: 10), "the receipt is not listed as 待识别")
    }

    func testSignedInHomeSentenceGoesStraightToTheChat() throws {
        let session = try XCTUnwrap(env["E2E_SESSION"], "needs E2E_SESSION; run through scripts/sim-e2e.sh")
        let app = XCUIApplication()
        app.launchArguments = ["-debug-no-seed", "-relayBaseURL", relay, "-account-session", session]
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

    private func launchSignedOut() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-debug-no-seed", "-account-signed-out", "-relayBaseURL", relay]
        app.launch()
        return app
    }

    private func createLedger(_ app: XCUIApplication, _ name: String) {
        let add = app.buttons["home-add"]
        XCTAssertTrue(add.waitForExistence(timeout: 20))
        add.tap()
        app.buttons["home-new-ledger"].tap()
        let field = app.textFields["create-name"]
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        field.typeText(name)
        let me = app.textFields["你的名字"]
        if me.exists {
            me.tap()
            me.typeText("小林")
        }
        app.buttons["create-confirm"].tap()
        XCTAssertTrue(app.buttons["添加小票"].waitForExistence(timeout: 15), "the new ledger did not open")
    }

    private func send(_ app: XCUIApplication, _ text: String) {
        let input = app.textViews.firstMatch
        XCTAssertTrue(input.waitForExistence(timeout: 10), "no input")
        input.tap()
        if !app.keyboards.firstMatch.waitForExistence(timeout: 5) { input.tap() }
        input.typeText(text)
        app.buttons["发送给 AI"].tap()
    }

    private func expectPanel(_ app: XCUIApplication, title: String, sentence: String) {
        let heading = app.staticTexts["sign-in-title"]
        XCTAssertTrue(heading.waitForExistence(timeout: 10), "no sign-in panel")
        XCTAssertEqual(heading.label, title)
        XCTAssertEqual(app.staticTexts["sign-in-pending-text"].label, sentence)
    }

    private func keep(_ app: XCUIApplication, _ name: String) {
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = name
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }
}
