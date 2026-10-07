import XCTest

final class ClientHandoffUITests: XCTestCase {
    private let env = ProcessInfo.processInfo.environment
    override func setUp() { continueAfterFailure = false }

    private func launch(_ route: String = "open-home-chat", holdSync: Bool = false) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-debug-seed", "-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-relayBaseURL", env["E2E_RELAY"] ?? "http://127.0.0.1:3001", "-debug-open", route]
        if holdSync { app.launchArguments.append("-debug-hold-sync") }
        if let token = env["E2E_SESSION"] { app.launchArguments += ["-account-session", token] }
        if let receipt = env["E2E_RECEIPT_FILE"] { app.launchEnvironment["E2E_RECEIPT_FILE"] = receipt }
        app.launch()
        if !route.hasPrefix("scan-receipt:") { XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout: 25)) }
        return app
    }
    private func send(_ app: XCUIApplication, _ text: String, requireStreaming: Bool = true) {
        let field = app.textViews.firstMatch
        field.tap(); field.typeText(text)
        app.buttons["Send to Musubi"].tap()
        if requireStreaming { XCTAssertTrue(app.buttons["Stop"].waitForExistence(timeout: 20)) }
    }
    private func finish(_ app: XCUIApplication) {
        XCTAssertTrue(app.buttons["Stop"].waitForNonExistence(timeout: 180))
        XCTAssertFalse(app.buttons["Retry"].exists)
        XCTAssertTrue(app.staticTexts.matching(identifier: "assistant-bubble").firstMatch.waitForExistence(timeout: 10))
    }

    func testLedgerProposalReadsLocalFactsAndCanBeAccepted() {
        let app = launch("open-ledger-chat:日本旅行 2026.09")
        send(app, "Record a new lunch at Handoff Cafe, 1200 JPY, paid by innei, split equally among everyone.", requireStreaming: false)
        let accept = app.buttons["proposal-accept"].firstMatch
        XCTAssertTrue(accept.waitForExistence(timeout: 120))
        XCTAssertTrue(app.buttons["Stop"].waitForNonExistence(timeout: 120))
        accept.tap()
        XCTAssertTrue(accept.waitForNonExistence(timeout: 15))
        XCTAssertFalse(app.buttons["Retry"].exists)
    }
    func testReceiptRunsLocallyAndCanBeRecorded() {
        let app = launch("scan-receipt:日本旅行 2026.09")
        let accept = app.buttons["receipt-accept"]
        XCTAssertTrue(accept.waitForExistence(timeout: 150))
        accept.tap()
        XCTAssertTrue(app.descendants(matching: .any)["receipt-handled"].waitForExistence(timeout: 20))
    }
    func testEditingAndRetryingTheLastMessageReplaceItsReply() {
        let app = launch()
        send(app, "In one sentence, what is fun in Kyoto?", requireStreaming: false)
        finish(app)
        let kyoto = app.staticTexts["In one sentence, what is fun in Kyoto?"]
        XCTAssertTrue(kyoto.waitForExistence(timeout: 10))
        kyoto.press(forDuration: 1.2)
        app.buttons["Edit"].tap()
        XCTAssertTrue(app.staticTexts["Editing · Sending replaces the reply below"].waitForExistence(timeout: 5))
        let field = app.textViews.firstMatch
        field.tap()
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 40) + "In one sentence, what is fun in Osaka?")
        app.buttons["Send to Musubi"].tap()
        finish(app)
        let osaka = app.staticTexts["In one sentence, what is fun in Osaka?"]
        XCTAssertTrue(osaka.waitForExistence(timeout: 10))
        XCTAssertFalse(kyoto.exists, "the edited message still shows its old text")
        XCTAssertEqual(app.staticTexts.matching(NSPredicate(format: "label == %@", "In one sentence, what is fun in Osaka?")).count, 1)
        osaka.press(forDuration: 1.2)
        app.buttons["Retry"].tap()
        XCTAssertTrue(app.buttons["Stop"].waitForExistence(timeout: 20))
        finish(app)
        XCTAssertTrue(osaka.exists)
    }
}
