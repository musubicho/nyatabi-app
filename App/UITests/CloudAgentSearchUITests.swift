import XCTest

final class CloudAgentSearchUITests: XCTestCase {
    private let env = ProcessInfo.processInfo.environment
    private var ledger: String { env["E2E_LEDGER"] ?? "Cloud QA 冲绳" }
    private var replyStart = 0

    override func setUp() {
        continueAfterFailure = false
    }

    func testWebSearchAnswersWithRealNahaRestaurants() {
        let app = launch()
        send(app, "冲绳那霸国际通附近，评价好的冲绳料理店推荐 3 家，带地址")
        waitForReply(app)
        let reply = latestReply(app)
        keep(app, "web-search", reply)
        XCTAssertTrue(["国際通", "国际通", "那覇", "那霸"].contains { reply.contains($0) }, "reply is off topic: \(reply)")
        XCTAssertTrue(["丁目", "那覇市", "那霸市", "牧志", "松尾", "久茂地"].contains { reply.contains($0) }, "reply has no address: \(reply)")
    }

    func testAVagueReceiptIsLocatedByWebSearchThenRecorded() throws {
        let app = launch()
        let accepted = app.buttons.matching(identifier: "已记账")
        let before = accepted.count
        send(app, "又一张新小票，只看得清店名「むつみ橋かどや」，\(Int.random(in: 1_000...1_999)) 日元，我自己吃的")
        let accept = app.buttons.matching(identifier: "记账")
        XCTAssertTrue(accept.firstMatch.waitForExistence(timeout: 180), "no expense card")
        waitForReply(app)
        app.collectionViews.firstMatch.swipeUp()
        keep(app, "vague-receipt-card", latestReply(app))
        let place = try XCTUnwrap(app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH '📍'")).allElementsBoundByIndex.last, "the card has no place row")
        XCTAssertTrue(NSPredicate(format: "NOT (label CONTAINS '正在解析')").wait(for: place, timeout: 30), "place never resolved")
        let reply = latestReply(app)
        XCTAssertTrue(["那覇市牧志", "那霸市牧志"].contains { reply.contains($0) }, "the agent did not locate the shop: \(reply)")
        var chosen = place.label
        if place.label.contains("个候选") {
            place.tap()
            let menu = app.buttons.matching(NSPredicate(format: "NOT (label BEGINSWITH '📍') AND label CONTAINS ' · '"))
            XCTAssertTrue(menu.firstMatch.waitForExistence(timeout: 5), "the candidate menu did not open")
            let options = menu.allElementsBoundByIndex
            let labels = options.map { $0.label }
            keep(app, "vague-receipt-candidates", labels.joined(separator: "\n"))
            XCTAssertFalse(labels.isEmpty, "the candidate menu is empty")
            chosen = labels[0]
            options[0].tap()
        }
        keep(app, "vague-receipt", "\(reply)\n\n\(chosen)")
        XCTAssertFalse(["中国", "上海", "待确认"].contains { chosen.contains($0) }, "place did not resolve to Okinawa: \(chosen)")
        XCTAssertTrue(["那覇", "那霸", "沖縄", "冲绳", "Naha", "Okinawa"].contains { chosen.contains($0) }, "place is \(chosen)")
        accept.element(boundBy: accept.count - 1).tap()
        XCTAssertTrue(NSPredicate(format: "count > %d", before).wait(for: accepted, timeout: 20), "the card was not accepted")
        keep(app, "vague-receipt-recorded", chosen)
    }

    private func launch() -> XCUIApplication {
        ensureLedger()
        let app = XCUIApplication()
        app.launchArguments = ["-relayBaseURL", env["E2E_RELAY"] ?? "https://musubicho.innei.dev", "-debug-open", "open-ledger-chat:\(ledger)"]
        if let session = env["E2E_SESSION"] { app.launchArguments += ["-account-session", session] }
        app.launch()
        XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout: 20), "chat did not open")
        return app
    }

    private func ensureLedger() {
        let app = XCUIApplication()
        app.launchArguments = ["-relayBaseURL", env["E2E_RELAY"] ?? "https://musubicho.innei.dev"]
        app.launch()
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", ledger)).firstMatch
        let hero = app.staticTexts[ledger]
        guard !row.waitForExistence(timeout: 5), !hero.exists else { return }
        app.buttons["home-add"].tap()
        app.buttons["home-new-ledger"].tap()
        let name = app.textFields["create-name"]
        XCTAssertTrue(name.waitForExistence(timeout: 10))
        name.tap()
        name.typeText(ledger)
        app.buttons["create-confirm"].tap()
        XCTAssertTrue(app.staticTexts[ledger].waitForExistence(timeout: 15), "ledger was not created")
        app.terminate()
        app.launch()
        sleep(10)
    }

    private func send(_ app: XCUIApplication, _ text: String) {
        let input = app.textViews.firstMatch
        input.tap()
        if !app.keyboards.firstMatch.waitForExistence(timeout: 5) { input.tap() }
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5), "the keyboard never appeared")
        input.typeText(text)
        replyStart = bubbles(app).count
        app.buttons["发送给 AI"].tap()
        XCTAssertTrue(app.buttons["停止生成"].waitForExistence(timeout: 30), "the reply never started")
    }

    private func waitForReply(_ app: XCUIApplication, timeout: TimeInterval = 180) {
        XCTAssertTrue(app.buttons["停止生成"].waitForNonExistence(timeout: timeout), "reply never finished")
        XCTAssertFalse(app.buttons["重试"].exists, "a failed message is showing")
    }

    private func bubbles(_ app: XCUIApplication) -> XCUIElementQuery {
        app.descendants(matching: .any).matching(identifier: "assistant-bubble")
    }

    private func latestReply(_ app: XCUIApplication) -> String {
        bubbles(app).allElementsBoundByIndex.dropFirst(replyStart).map { $0.label }.joined(separator: "\n")
    }

    private func keep(_ app: XCUIApplication, _ name: String, _ text: String) {
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = name
        screenshot.lifetime = .keepAlways
        add(screenshot)
        let reply = XCTAttachment(string: text)
        reply.name = "\(name)-text"
        reply.lifetime = .keepAlways
        add(reply)
    }
}

private extension NSPredicate {
    func wait(for object: Any, timeout: TimeInterval) -> Bool {
        XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: self, object: object)], timeout: timeout) == .completed
    }
}
