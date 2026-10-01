import XCTest

final class LobeHubUITests: XCTestCase {
    private let env = ProcessInfo.processInfo.environment

    override func setUp() {
        continueAfterFailure = false
    }

    private func launch(_ open: String) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-relayBaseURL", env["E2E_RELAY"] ?? "http://inneismac-studio.local:3000",
                               "-debug.aiSource", "lobehub", "-debug-open", open]
        if let token = env["E2E_LOBEHUB_TOKEN"] { app.launchArguments += ["-lobehub-access-token", token] }
        app.launch()
        return app
    }

    private var ledger: String { env["E2E_LEDGER"] ?? "Sync QA 0929" }

    private func acceptNewestCard(_ app: XCUIApplication) {
        let accept = app.buttons["记账"]
        _ = accept.waitForExistence(timeout: 5)
        for _ in 0..<6 where !accept.exists { app.collectionViews.firstMatch.swipeDown() }
        XCTAssertTrue(accept.waitForExistence(timeout: 10), "no card")
        let accepted = app.buttons.matching(identifier: "已记账")
        let before = accepted.count
        var target = app.buttons.matching(identifier: "记账").allElementsBoundByIndex.first { $0.isHittable }
        for _ in 0..<4 where target == nil {
            app.collectionViews.firstMatch.swipeDown(velocity: .slow)
            target = app.buttons.matching(identifier: "记账").allElementsBoundByIndex.first { $0.isHittable }
        }
        XCTAssertNotNil(target, "no tappable card")
        target?.tap()
        let grew = XCTNSPredicateExpectation(predicate: NSPredicate(format: "count > %d", before), object: accepted)
        let result = XCTWaiter.wait(for: [grew], timeout: 20)
        let alert = app.alerts.firstMatch
        XCTAssertEqual(result, .completed, "the card was not accepted\(alert.exists ? ": " + alert.label + " " + alert.staticTexts.allElementsBoundByIndex.map { $0.label }.joined(separator: " ") : "")")
    }

    func testALobeHubTurnRunsOnThePhoneAndItsCardIsAccepted() {
        let app = launch("open-ledger-chat:\(ledger)")
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label BEGINSWITH 'LobeHub · '")).firstMatch.waitForExistence(timeout: 20),
                      "the chat is not in LobeHub mode")
        let input = app.textViews.firstMatch
        input.tap()
        input.typeText("刚在「\(Int.random(in: 1000...9999))号小馆」吃了顿新的午饭，\(Int.random(in: 101...899)) 元我付的，两个人平摊")
        app.buttons["发送给 AI"].tap()
        XCTAssertTrue(app.buttons["停止生成"].waitForExistence(timeout: 20))
        XCTAssertTrue(app.buttons["停止生成"].waitForNonExistence(timeout: 180), "reply never finished")
        XCTAssertFalse(app.buttons["重试"].exists, "a failed message is showing")
        acceptNewestCard(app)
    }

    func testAReceiptPhotoIsReadThroughLobeHub() {
        let app = launch("scan-receipt:\(ledger)")
        let accept = app.buttons["receipt-accept"]
        XCTAssertTrue(accept.waitForExistence(timeout: 120), "no result for the receipt")
        if let total = env["E2E_RECEIPT_TOTAL"] {
            XCTAssertTrue(app.staticTexts["receipt-amount"].label.contains(total), "amount is \(app.staticTexts["receipt-amount"].label)")
        }
        accept.tap()
        XCTAssertTrue(app.descendants(matching: .any)["receipt-handled"].waitForExistence(timeout: 20), "the receipt was not recorded")
    }
}
