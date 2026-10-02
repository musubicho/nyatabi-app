import XCTest

final class LobeHubUITests: XCTestCase {
    private let env = ProcessInfo.processInfo.environment
    private var ledger: String { env["E2E_LEDGER"] ?? "LobeHub QA" }
    private var shop = ""
    private var lastSent: String?

    private func lunch() -> String {
        shop = "\(Int.random(in: 1000...9999))号小馆"
        return "刚在「\(shop)」吃了顿新的午饭，\(Int.random(in: 101...899)) 元我付的，就我自己吃"
    }
    private var longPrompt: String { "写一份旅行时怎么记账的完整指南，分十点，每点举两个例子，至少 2000 字" }

    override func setUp() {
        continueAfterFailure = false
    }

    private func launch(_ open: String, _ extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-relayBaseURL", env["E2E_RELAY"] ?? "http://inneismac-studio.local:3000",
                               "-ai.source", "lobehub", "-debug-create-ledger", "-debug-open", open] + extra
        if let token = env["E2E_LOBEHUB_TOKEN"] { app.launchArguments += ["-lobehub-access-token", token] }
        app.launch()
        return app
    }

    private func openChat(_ extra: [String] = []) -> XCUIApplication {
        let app = launch("open-ledger-chat:\(ledger)", extra)
        XCTAssertTrue(header(app).waitForExistence(timeout: 20), "the chat is not in LobeHub mode")
        return app
    }

    private func header(_ app: XCUIApplication) -> XCUIElement {
        app.staticTexts.containing(NSPredicate(format: "label BEGINSWITH 'LobeHub · '")).firstMatch
    }

    private func stop(_ app: XCUIApplication) -> XCUIElement { app.buttons["停止生成"] }
    private func cards(_ app: XCUIApplication) -> XCUIElementQuery { app.buttons.matching(identifier: "proposal-accept") }
    private func retries(_ app: XCUIApplication) -> XCUIElementQuery { app.buttons.matching(identifier: "重试") }
    private func bubbles(_ app: XCUIApplication) -> XCUIElementQuery { app.staticTexts.matching(identifier: "assistant-bubble") }

    private func send(_ app: XCUIApplication, _ text: String) {
        let input = app.textViews.firstMatch
        input.tap()
        input.typeText(text)
        lastSent = text
        app.buttons["发送给饭团"].tap()
        XCTAssertTrue(stop(app).waitForExistence(timeout: 20), "the turn did not start")
    }

    private func failedRowsSinceLastSend(_ app: XCUIApplication) -> [XCUIElement] {
        let sent = lastSent.map { app.staticTexts[$0] }
        let top = sent?.exists == true ? sent!.frame.minY : -.infinity
        return app.staticTexts.matching(identifier: "没能回复").allElementsBoundByIndex.filter { $0.frame.minY > top }
    }

    private func waitForReply(_ app: XCUIApplication, timeout: TimeInterval = 240) {
        let deadline = Date().addingTimeInterval(timeout)
        var quiet = 0
        while quiet < 3 {
            XCTAssertLessThan(Date(), deadline, "reply never finished")
            quiet = stop(app).exists ? 0 : quiet + 1
            sleep(1)
        }
        XCTAssertTrue(app.buttons["发送给饭团"].waitForExistence(timeout: 10))
        XCTAssertTrue(failedRowsSinceLastSend(app).isEmpty, "the reply failed: \(failureText(app))")
    }

    private func failureText(_ app: XCUIApplication) -> String {
        app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'LobeHub' OR label IN {'interrupted', 'Aborted', '已停止'} OR label CONTAINS 'timed out'"))
            .allElementsBoundByIndex.map { $0.label }.joined(separator: " / ")
    }

    private func letItStream(_ app: XCUIApplication) {
        sleep(4)
        XCTAssertTrue(stop(app).exists, "the reply finished before it could be interrupted")
    }

    private func scrollToBottom(_ app: XCUIApplication) {
        for _ in 0..<3 { app.collectionViews.firstMatch.swipeUp(velocity: .fast) }
    }

    private func retryNewest(_ app: XCUIApplication) {
        let retry = retries(app).allElementsBoundByIndex.last { $0.isHittable }
        XCTAssertNotNil(retry, "no tappable 重试")
        retry?.tap()
        XCTAssertFalse(app.alerts["没能重试"].waitForExistence(timeout: 3), "retry was refused")
        waitForReply(app)
    }

    private func acceptCard(_ app: XCUIApplication, showing shown: String) {
        let anchor = app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", shown)).allElementsBoundByIndex
            .last { $0.identifier != "assistant-bubble" && $0.label != lastSent }
        XCTAssertNotNil(anchor, "no card shows \(shown)")
        guard let top = anchor?.frame.minY else { return }
        let target = cards(app).allElementsBoundByIndex.filter { $0.frame.minY > top }.min { $0.frame.minY < $1.frame.minY }
        XCTAssertNotNil(target, "the card showing \(shown) has no 记账")
        target?.tap()
        let accepted = app.buttons.matching(NSPredicate(format: "label CONTAINS '已记账' AND label CONTAINS %@", shown)).firstMatch
        let alert = app.alerts.firstMatch
        XCTAssertTrue(accepted.waitForExistence(timeout: 20),
                      "the card was not accepted\(alert.exists ? ": " + alert.staticTexts.allElementsBoundByIndex.map { $0.label }.joined(separator: " ") : "")")
    }

    private func recordLunch(_ app: XCUIApplication) {
        send(app, lunch())
        waitForReply(app, timeout: 180)
        acceptCard(app, showing: shop)
    }

    private var receiptTotal: String {
        guard let total = env["E2E_RECEIPT_TOTAL"] else { XCTFail("E2E_RECEIPT_TOTAL is not set"); return "" }
        return "\(total).00"
    }

    func testALobeHubTurnRunsOnThePhoneAndItsCardIsAccepted() {
        let app = openChat()
        recordLunch(app)
        let reply = bubbles(app).allElementsBoundByIndex.last?.label ?? ""
        let han = reply.unicodeScalars.filter { (0x4E00...0x9FFF).contains($0.value) }.count
        let latin = reply.unicodeScalars.filter { CharacterSet.letters.contains($0) && $0.isASCII }.count
        XCTAssertGreaterThan(han, latin, "the reply is not in Chinese: \(reply)")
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

    func testAFollowUpChangesTheAmountOnANewCardAndAQuestionAddsNoCard() {
        let app = openChat()
        send(app, lunch())
        waitForReply(app, timeout: 180)
        XCTAssertTrue(app.staticTexts[shop].exists, "the first reply has no card")
        send(app, "金额改成 88")
        waitForReply(app, timeout: 180)
        acceptCard(app, showing: "88.00")
        send(app, "这本账目前一共花了多少？")
        waitForReply(app, timeout: 180)
        let answer = bubbles(app).allElementsBoundByIndex.last
        XCTAssertNotNil(answer, "the question got no answer")
        let below = cards(app).allElementsBoundByIndex.filter { $0.frame.minY > answer?.frame.minY ?? .infinity }
        XCTAssertTrue(below.isEmpty, "a question produced a card")
    }

    private func modelRow(_ app: XCUIApplication) -> XCUIElement {
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH '模型'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 20), "no model row in settings")
        return row
    }

    private func pickModel(_ name: String) {
        let app = launch("open-agent-settings")
        let item = app.buttons[name]
        modelRow(app).tap()
        if !item.waitForExistence(timeout: 3) { modelRow(app).tap() }
        XCTAssertTrue(item.waitForExistence(timeout: 5), "the model menu has no \(name)")
        item.tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH '模型' AND label CONTAINS %@", name)).firstMatch.waitForExistence(timeout: 5),
                      "picking \(name) did not update the row")
        app.terminate()
    }

    func testEachLobeHubModelRecordsAnExpense() {
        let app = launch("open-agent-settings")
        let row = modelRow(app)
        let original = row.label
        let shown = Set(app.buttons.allElementsBoundByIndex.map { $0.label })
        var names: [String] = []
        for _ in 0..<3 where names.isEmpty {
            row.tap()
            sleep(2)
            names = app.buttons.allElementsBoundByIndex.map { $0.label }.filter { !$0.isEmpty && !shown.contains($0) }
        }
        XCTAssertEqual(names.count, 3, "the model menu shows \(names)")
        app.terminate()
        for name in names {
            pickModel(name)
            let chat = openChat()
            XCTAssertEqual(header(chat).label, "LobeHub · \(name)", "the chat does not use \(name)")
            recordLunch(chat)
            chat.terminate()
        }
        if let first = names.first(where: { original.contains($0) }) { pickModel(first) }
    }

    func testStoppingMidReplyLeavesARetryableMessage() {
        let app = openChat()
        send(app, longPrompt)
        letItStream(app)
        stop(app).tap()
        XCTAssertTrue(app.staticTexts["没能回复"].waitForExistence(timeout: 15), "stopping left no failed row")
        XCTAssertTrue(app.staticTexts["已停止"].exists, "the failed row does not say 已停止")
        retryNewest(app)
    }

    func testKillMidReplyLeavesARetryableMessageAfterRelaunch() {
        var app = openChat()
        send(app, longPrompt)
        letItStream(app)
        app.terminate()
        app = openChat()
        XCTAssertFalse(stop(app).waitForExistence(timeout: 5), "a killed local turn claims to be running")
        scrollToBottom(app)
        XCTAssertTrue(app.staticTexts["没能回复"].waitForExistence(timeout: 15), "the killed turn left no failed row")
        retryNewest(app)
    }

    func testBackgroundMidReplyEndsFinishedOrRetryable() {
        let app = openChat()
        send(app, longPrompt)
        letItStream(app)
        XCUIDevice.shared.press(.home)
        sleep(UInt32(env["E2E_BACKGROUND_SECONDS"] ?? "15") ?? 15)
        app.activate()
        XCTAssertTrue(stop(app).waitForNonExistence(timeout: 300), "the reply is stuck streaming after returning")
        if !failedRowsSinceLastSend(app).isEmpty { retryNewest(app) }
    }

    func testAStagedPhotoWithTextIsRecorded() {
        let app = openChat(["-debug-stage-photo"])
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH '移除'")).firstMatch.waitForExistence(timeout: 10), "no staged chip")
        send(app, "这张小票我付的，就我自己")
        waitForReply(app, timeout: 240)
        acceptCard(app, showing: receiptTotal)
    }

    func testAStagedPhotoAloneIsSentAndRecorded() {
        let app = openChat(["-debug-stage-photo"])
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH '移除'")).firstMatch.waitForExistence(timeout: 10), "no staged chip")
        app.buttons["发送给饭团"].tap()
        XCTAssertTrue(stop(app).waitForExistence(timeout: 20), "a photo alone did not start a turn")
        waitForReply(app, timeout: 240)
        acceptCard(app, showing: receiptTotal)
    }

    func testTheNewLedgerAssistantFillsTheFormThroughLobeHub() {
        let app = XCUIApplication()
        app.launchArguments = ["-relayBaseURL", env["E2E_RELAY"] ?? "http://inneismac-studio.local:3000", "-ai.source", "lobehub"]
        if let token = env["E2E_LOBEHUB_TOKEN"] { app.launchArguments += ["-lobehub-access-token", token] }
        app.launch()
        app.buttons["home-add"].tap()
        app.buttons["home-new-trip"].tap()
        let input = app.textViews["说说这趟旅行，帮你填…"]
        XCTAssertTrue(input.waitForExistence(timeout: 10))
        input.tap()
        input.typeText("十月去冲绳玩 5 天，日元记账，人民币结算，和阿猫、小林一起")
        app.buttons.matching(identifier: "发送给饭团").matching(NSPredicate(format: "isEnabled == true")).firstMatch.tap()
        XCTAssertTrue(stop(app).waitForExistence(timeout: 20))
        XCTAssertTrue(stop(app).waitForNonExistence(timeout: 180))
        XCTAssertFalse(app.staticTexts.containing(NSPredicate(format: "label BEGINSWITH '未修改表单'")).firstMatch.exists, "the assistant failed")
        let name = app.textFields["create-name"]
        XCTAssertTrue(name.waitForExistence(timeout: 10))
        XCTAssertTrue((name.value as? String ?? "").contains("冲绳"), "form name is \(name.value ?? "nil")")
    }
}
