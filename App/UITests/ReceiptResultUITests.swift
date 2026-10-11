import XCTest

final class ReceiptResultUITests: XCTestCase {
    private let env = ProcessInfo.processInfo.environment
    private var relay: String { env["E2E_RELAY"] ?? "http://127.0.0.1:3000" }
    private var session: [String] { env["E2E_SESSION"].map { ["-account-session", $0] } ?? [] }

    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor func testCatalogReceiptAndExpenseDetailEntries() {
        let app = XCUIApplication()
        app.launchArguments = ["-onboarded", "YES", "-account-signed-out", "-debug-open", "open-ui-catalog",
                               "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        XCTAssertTrue(app.navigationBars["UI Catalog"].waitForExistence(timeout: 20))
        let scan = app.buttons["open-scan-receipt"]
        reveal(app, scan)
        scan.tap()
        XCTAssertTrue(app.staticTexts["receipt-recognizing"].waitForExistence(timeout: 10))
        app.buttons["State"].tap()
        app.buttons["Ready"].tap()
        XCTAssertTrue(app.buttons["receipt-accept"].waitForExistence(timeout: 5))
        app.buttons["receipt-accept"].tap()
        XCTAssertTrue(app.buttons["receipt-open-expense"].waitForExistence(timeout: 5))
        app.navigationBars["Scan Receipt"].buttons.element(boundBy: 0).tap()

        let detail = app.buttons["open-expense-detail"]
        reveal(app, detail)
        detail.tap()
        XCTAssertTrue(app.navigationBars["Expense Details"].waitForExistence(timeout: 10))
        let receipt = app.buttons["View Receipt"]
        reveal(app, receipt)
        receipt.tap()
        XCTAssertTrue(app.images["Receipt"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertFalse(app.images["Receipt"].firstMatch.waitForNonExistence(timeout: 3))
        XCTAssertFalse(app.buttons["Done"].exists)
        XCTAssertEqual(app.staticTexts["media-viewer-page"].label, "1 / 2")
        app.images["Receipt"].firstMatch.swipeLeft()
        XCTAssertEqual(app.staticTexts["media-viewer-page"].label, "2 / 2")
        let originalWidth = app.images["Receipt"].firstMatch.frame.width
        app.images["Receipt"].firstMatch.doubleTap()
        XCTAssertGreaterThan(app.images["Receipt"].firstMatch.frame.width, originalWidth)
        XCTAssertTrue(app.buttons["media-viewer-more"].exists)
        app.buttons["media-viewer-close"].tap()
        XCTAssertTrue(app.navigationBars["Expense Details"].exists)
        receipt.tap()
        XCTAssertTrue(app.images["Receipt"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts["media-viewer-page"].label, "1 / 2")
        keep(app, "receipt-fullscreen")
        app.buttons["media-viewer-more"].tap()
        app.buttons["Share…"].firstMatch.tap()
        XCTAssertTrue(app.otherElements["ActivityListView"].waitForExistence(timeout: 5))
        keep(app, "receipt-share")
    }

    @MainActor func testExpenseReceiptStaysOpenOnFirstTapAndCanReopen() {
        let app = XCUIApplication()
        app.launchArguments = ["-debug-fresh", "-debug-seed", "-debug-open", "open-detail-receipt",
                               "-developer.sandbox", "YES", "-onboarded", "YES", "-account-signed-out",
                               "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        XCTAssertTrue(app.navigationBars["Expense Details"].waitForExistence(timeout: 20))
        let receipt = app.buttons["View Receipt"].firstMatch
        for _ in 0..<6 where !receipt.isHittable { app.swipeUp() }
        XCTAssertTrue(receipt.isHittable)
        for _ in 0..<2 {
            receipt.tap()
            let image = app.images["Receipt"].firstMatch
            XCTAssertTrue(image.waitForExistence(timeout: 10))
            XCTAssertFalse(image.waitForNonExistence(timeout: 3), "The receipt dismissed itself")
            app.buttons["media-viewer-close"].tap()
            XCTAssertTrue(image.waitForNonExistence(timeout: 5))
            XCTAssertTrue(receipt.isHittable)
        }
    }

    func testAReceiptIsReadOnItsOwnPageAndRecordedWithOneTap() {
        let app = scan("receipt.jpg")
        let recognizing = app.staticTexts["receipt-recognizing"]
        let shown = NSPredicate(format: "exists == true")
        XCTAssertTrue(recognizing.exists || app.buttons["receipt-accept"].exists
                      || XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: shown, object: recognizing)], timeout: 10) == .completed,
                      "the page shows neither recognizing nor a result")
        XCTAssertFalse(app.textViews.firstMatch.exists, "the chat opened instead of the receipt page")
        if recognizing.exists { keep(app, "recognizing") }

        waitForResult(app)
        XCTAssertTrue(app.staticTexts["receipt-amount"].label.contains("175"), "amount is \(app.staticTexts["receipt-amount"].label)")
        XCTAssertEqual(app.staticTexts["receipt-payer"].label, "小明")
        XCTAssertFalse(app.staticTexts["receipt-split"].label.isEmpty, "no 分摊 row")
        XCTAssertTrue(app.buttons["receipt-edit"].exists && app.buttons["receipt-revise"].exists)
        keep(app, "result")

        app.buttons["receipt-accept"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["receipt-handled"].waitForExistence(timeout: 30), "the page did not turn to 已记账")
        XCTAssertTrue(app.buttons["receipt-open-expense"].exists, "no 查看这笔 after recording")
        keep(app, "handled")

        let merchant = app.staticTexts["receipt-merchant"].label
        app.navigationBars["小票"].buttons.element(boundBy: 0).tap()
        let expense = app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", merchant)).firstMatch
        XCTAssertTrue(expense.waitForExistence(timeout: 10), "the recorded expense is not in the ledger")
        XCTAssertFalse(app.staticTexts["识别好了，等你确认"].exists, "the receipt is still waiting for confirmation")
        keep(app, "ledger-after-record")
    }

    func testReviseOpensTheChatAndTheFormSavesTheReceiptWithAChangedSplit() {
        let app = scan("receipt.jpg")
        waitForResult(app)

        app.buttons["receipt-revise"].tap()
        let input = app.textViews.firstMatch
        XCTAssertTrue(input.waitForExistence(timeout: 10), "让 AI 改一下 did not open the chat")
        XCTAssertEqual(input.value as? String, "改一下：")
        keep(app, "revise-chat")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.buttons["receipt-edit"].waitForExistence(timeout: 10), "back from the chat did not return to the receipt page")

        let splitBefore = app.staticTexts["receipt-split"].label
        app.buttons["receipt-edit"].tap()
        let amount = app.textFields["金额"]
        XCTAssertTrue(amount.waitForExistence(timeout: 10), "在表单里改 did not open the form")
        XCTAssertTrue((amount.value as? String ?? "").contains("175"), "the form amount is \(amount.value ?? "nil")")
        XCTAssertTrue(app.staticTexts["记一笔"].exists, "the prefilled form is titled as an edit")
        keep(app, "form-prefilled")
        let friend = app.buttons.matching(NSPredicate(format: "label == '小周'")).element(boundBy: 1)
        reveal(app, friend)
        friend.tap()
        app.buttons["保存"].firstMatch.tap()
        XCTAssertTrue(amount.waitForNonExistence(timeout: 10), "the form stayed open")

        XCTAssertTrue(app.descendants(matching: .any)["receipt-handled"].waitForExistence(timeout: 10), "the page did not turn to 已记账 after the form")
        XCTAssertNotEqual(app.staticTexts["receipt-split"].label, splitBefore, "the split did not change")
        XCTAssertFalse(app.buttons["receipt-accept"].exists, "记下 is still offered")
        keep(app, "form-handled")
    }

    func testAPhotoWithNothingOnItSaysItWasNotRecognized() throws {
        let blank = URL(filePath: NSTemporaryDirectory()).appending(path: "blank-receipt.png")
        let image = UIGraphicsImageRenderer(size: CGSize(width: 600, height: 800)).pngData { context in
            UIColor(white: 0.93, alpha: 1).setFill()
            context.fill(CGRect(x: 0, y: 0, width: 600, height: 800))
        }
        try image.write(to: blank)
        let app = scan(blank.path)
        XCTAssertTrue(app.staticTexts["没认出来"].waitForExistence(timeout: 180), "no 没认出来 card for a blank photo")
        XCTAssertTrue(app.buttons["receipt-retry"].exists && app.buttons["receipt-manual"].exists)
        keep(app, "failed")
        app.buttons["receipt-manual"].tap()
        XCTAssertTrue(app.textFields["金额"].waitForExistence(timeout: 10), "自己填 did not open the form")
    }

    func testSomeoneElsesReceiptSaysThePhotoIsOnTheirDevice() {
        let app = scan("receipt.jpg", hook: "remote-receipt")
        XCTAssertTrue(app.descendants(matching: .any)["receipt-remote"].waitForExistence(timeout: 10), "no 图片在其他成员的设备上 state")
        XCTAssertFalse(app.buttons["receipt-retry"].exists, "a receipt without its photo offers 重新识别")
        XCTAssertTrue(app.buttons["receipt-manual"].exists, "no 自己填 for a receipt without its photo")
        keep(app, "remote")
        XCUIDevice.shared.appearance = .dark
        defer { XCUIDevice.shared.appearance = .light }
        keep(app, "remote-dark")
    }

    private func scan(_ file: String, hook: String = "scan-receipt") -> XCUIApplication {
        let name = "QA小票\(Int.random(in: 1000...9999))"
        let app = XCUIApplication()
        app.launchArguments = ["-debug-fresh", "-onboarded", "YES", "-relayBaseURL", relay, "-debug-open", "seed-booking-trip:\(name)"] + session
        app.launch()
        XCTAssertTrue(app.buttons["添加小票"].firstMatch.waitForExistence(timeout: 20), "the trip was not created")
        app.terminate()

        let path = file.hasPrefix("/") ? file
            : URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../Packages/Harness/evals/fixtures/\(file)").standardized.path
        app.launchEnvironment["E2E_RECEIPT_FILE"] = path
        app.launchArguments = ["-onboarded", "YES", "-relayBaseURL", relay, "-debug-open", "\(hook):\(name)"] + session
        app.launch()
        XCTAssertTrue(app.navigationBars["小票"].waitForExistence(timeout: 20), "the receipt page did not open after the scan")
        return app
    }

    private func waitForResult(_ app: XCUIApplication) {
        XCTAssertTrue(app.buttons["receipt-accept"].waitForExistence(timeout: 180), "no result on the receipt page")
    }

    private func reveal(_ app: XCUIApplication, _ element: XCUIElement) {
        for _ in 0..<6 where !(element.exists && element.isHittable) { app.swipeUp() }
        XCTAssertTrue(element.exists && element.isHittable, "\(element) is not on screen")
    }

    private func keep(_ app: XCUIApplication, _ name: String) {
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = name
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }
}
