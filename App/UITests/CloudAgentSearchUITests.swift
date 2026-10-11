import XCTest

@MainActor final class CloudAgentSearchUITests: XCTestCase {
    private let env = ProcessInfo.processInfo.environment
    private var ledger: String { env["E2E_LEDGER"] ?? "Cloud QA 冲绳" }
    private var earlierReplies: Set<String> = []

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
        let accepted = app.buttons.matching(NSPredicate(format: "label CONTAINS '已记账'"))
        let before = accepted.count
        send(app, "又一张新小票，只看得清店名和分店「ステーキハウス88 国際通り店」和电话 098-866-3760，没有地址，\(Int.random(in: 3_000...3_999)) 日元，我自己吃的")
        let accept = app.buttons.matching(identifier: "proposal-accept")
        XCTAssertTrue(accept.firstMatch.waitForExistence(timeout: 180), "no expense card")
        waitForReply(app)
        app.collectionViews.firstMatch.swipeUp()
        keep(app, "vague-receipt-card", latestReply(app))
        let places = app.descendants(matching: .any).matching(identifier: "proposal-place")
        XCTAssertTrue(places.firstMatch.waitForExistence(timeout: 30), "the card has no place row, or the place never resolved")
        let place = places.element(boundBy: places.count - 1)
        let reply = latestReply(app)
        XCTAssertTrue(["那覇市牧志", "那霸市牧志"].contains { reply.contains($0) }, "the agent did not locate the shop: \(reply)")
        XCTAssertEqual(place.elementType, .button, "the place has no candidates: \(place.label)")
        place.tap()
        let menu = app.buttons.matching(NSPredicate(format: "identifier != 'proposal-place' AND label CONTAINS ' · '"))
        XCTAssertTrue(menu.firstMatch.waitForExistence(timeout: 5), "the candidate menu did not open")
        let options = menu.allElementsBoundByIndex
        let labels = options.map { $0.label }
        keep(app, "vague-receipt-candidates", labels.joined(separator: "\n"))
        XCTAssertFalse(labels.isEmpty, "the candidate menu is empty")
        let chosen = labels[0]
        options[0].tap()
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
        app.launchArguments = ["-relayBaseURL", env["E2E_RELAY"] ?? "https://api.nyatabi.app", "-debug-open", "open-ledger-chat:\(ledger)"]
        if let session = env["E2E_SESSION"] { app.launchArguments += ["-account-session", session] }
        app.launch()
        XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout: 20), "chat did not open")
        return app
    }

    private func ensureLedger() {
        let app = XCUIApplication()
        app.launchArguments = ["-onboarded", "YES", "-relayBaseURL", env["E2E_RELAY"] ?? "https://api.nyatabi.app"]
        if let session = env["E2E_SESSION"] { app.launchArguments += ["-account-session", session] }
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
        let me = app.textFields["create-my-name"]
        if me.exists { me.tap(); me.typeText("QA") }
        if app.keyboards.firstMatch.exists { app.typeText("\n") }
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
        earlierReplies = Set(bubbleLabels(app))
        app.buttons["发送给饭团"].tap()
        XCTAssertTrue(app.buttons["停止生成"].waitForExistence(timeout: 30), "the reply never started")
    }

    private func waitForReply(_ app: XCUIApplication, timeout: TimeInterval = 180) {
        XCTAssertTrue(app.buttons["停止生成"].waitForNonExistence(timeout: timeout), "reply never finished")
        XCTAssertFalse(app.buttons["重试"].exists, "a failed message is showing")
    }

    private func bubbleLabels(_ app: XCUIApplication) -> [String] {
        guard let root = try? app.snapshot() else { return [] }
        var labels: [String] = []
        func walk(_ node: XCUIElementSnapshot) {
            if node.identifier == "assistant-bubble" { labels.append(node.label) }
            node.children.forEach(walk)
        }
        walk(root)
        return labels
    }

    private func latestReply(_ app: XCUIApplication) -> String {
        bubbleLabels(app).filter { !earlierReplies.contains($0) }.joined(separator: "\n")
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
