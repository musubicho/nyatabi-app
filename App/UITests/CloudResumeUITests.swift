import XCTest

final class CloudResumeUITests: XCTestCase {
    private let env = ProcessInfo.processInfo.environment
    private let city = ["函馆", "清迈", "槟城", "岘港", "济州", "花莲", "伊斯坦布尔", "里斯本", "开普敦", "雷克雅未克"].randomElement()!
    private var longPrompt: String { "写一份去\(city)旅行时怎么记账的完整指南，分十点，每点举两个当地的例子，至少 3000 字" }

    override func setUp() {
        continueAfterFailure = false
    }

    private func launch() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-relayBaseURL", env["E2E_RELAY"] ?? "http://inneismac-studio.local:3000",
                               "-debug-open", "open-ledger-chat:\(env["E2E_LEDGER"] ?? "Sync QA 0929")"]
        if let session = env["E2E_SESSION"] { app.launchArguments += ["-account-session", session] }
        app.launch()
        XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout: 20), "chat did not open")
        return app
    }

    private func send(_ app: XCUIApplication, _ text: String) {
        let input = app.textViews.firstMatch
        input.tap()
        input.typeText(text)
        app.buttons["发送给饭团"].tap()
    }

    private func stop(_ app: XCUIApplication) -> XCUIElement { app.buttons["停止生成"] }

    private func waitForReply(_ app: XCUIApplication, timeout: TimeInterval = 240) {
        XCTAssertTrue(stop(app).waitForNonExistence(timeout: timeout), "reply never finished")
        XCTAssertTrue(app.buttons["发送给饭团"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["重试"].exists, "a failed message is showing")
    }

    func testAReplyArrivesAsSeveralBubblesWithoutTheMarker() {
        let app = XCUIApplication()
        app.launchArguments = ["-relayBaseURL", env["E2E_RELAY"] ?? "http://inneismac-studio.local:3000", "-debug-open", "open-home-chat"]
        if let session = env["E2E_SESSION"] { app.launchArguments += ["-account-session", session] }
        app.launch()
        XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout: 20), "chat did not open")
        let bubbles = app.staticTexts.matching(identifier: "assistant-bubble")
        let before = bubbles.count
        send(app, "在吗？简单说说你能帮我做什么")
        waitForReply(app)
        XCTAssertGreaterThanOrEqual(bubbles.count - before, 2, "the reply was not split into bubbles")
        for index in before..<bubbles.count {
            XCTAssertFalse(bubbles.element(boundBy: index).label.contains("<next/>"), "a bubble shows the marker")
        }
    }

    func testAReceiptPhotoIsReadByTheCloudAgentAndItsCardAccepted() {
        let app = XCUIApplication()
        app.launchArguments = ["-relayBaseURL", env["E2E_RELAY"] ?? "http://inneismac-studio.local:3000",
                               "-debug-open", "scan-receipt:\(env["E2E_LEDGER"] ?? "Sync QA 0929")"]
        if let session = env["E2E_SESSION"] { app.launchArguments += ["-account-session", session] }
        app.launch()
        XCTAssertTrue(app.buttons["receipt-accept"].waitForExistence(timeout: 120), "no result for the receipt")
        app.buttons["receipt-accept"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["receipt-handled"].waitForExistence(timeout: 20), "the receipt was not recorded")
    }

    func testTheNewLedgerAssistantFillsTheFormFromTheCloud() {
        let app = XCUIApplication()
        app.launchArguments = ["-relayBaseURL", env["E2E_RELAY"] ?? "http://inneismac-studio.local:3000"]
        if let session = env["E2E_SESSION"] { app.launchArguments += ["-account-session", session] }
        app.launch()
        app.buttons["home-add"].tap()
        app.buttons["home-new-trip"].tap()
        let input = app.textViews["说说这趟旅行，帮你填…"]
        XCTAssertTrue(input.waitForExistence(timeout: 10))
        input.tap()
        input.typeText("十月去冲绳玩 5 天，日元记账，人民币结算，和阿猫、小林一起")
        app.buttons.matching(identifier: "发送给饭团").matching(NSPredicate(format: "isEnabled == true")).firstMatch.tap()
        XCTAssertTrue(stop(app).waitForExistence(timeout: 20))
        XCTAssertTrue(stop(app).waitForNonExistence(timeout: 120))
        let name = app.textFields["create-name"]
        XCTAssertTrue(name.waitForExistence(timeout: 10))
        XCTAssertTrue((name.value as? String ?? "").contains("冲绳"), "form name is \(name.value ?? "nil")")
    }
}
