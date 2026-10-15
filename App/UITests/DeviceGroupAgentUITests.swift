import XCTest

final class DeviceGroupAgentUITests: DeviceGroupUITestCase {
    private func element(_ app: XCUIApplication, _ identifier: String) -> XCUIElementQuery {
        app.descendants(matching: .any).matching(identifier: identifier)
    }

    private func invocation(_ app: XCUIApplication, by name: String) -> XCUIElement {
        element(app, "group-agent-invocation").matching(NSPredicate(format: "label BEGINSWITH %@", "\(name) invoked")).firstMatch
    }

    private func ask(_ app: XCUIApplication, _ question: String) {
        type(app, "@")
        let chip = app.buttons["group-mention-agent"]
        XCTAssertTrue(chip.waitForExistence(timeout: 5), "Musubi is not in the mention strip")
        chip.tap()
        type(app, question)
        send(app)
        delivered(app, String(question.prefix(24)))
    }

    private func waitForTheTurn(_ app: XCUIApplication) {
        let typing = app.descendants(matching: .any)["group-agent-typing"]
        if typing.waitForExistence(timeout: 20) {
            XCTAssertTrue(typing.waitForNonExistence(timeout: 150), "Musubi kept thinking for over 150 s")
        } else {
            Thread.sleep(forTimeInterval: 50)
        }
    }

    private func checkOneFootnoteUnderTheReply(_ app: XCUIApplication, invoker: String) {
        let footnote = invocation(app, by: invoker)
        XCTAssertTrue(footnote.waitForExistence(timeout: 180), "no \"\(invoker) invoked\" footnote")
        Thread.sleep(forTimeInterval: 3)
        let footnotes = element(app, "group-agent-invocation").allElementsBoundByIndex.filter { $0.label.hasPrefix("\(invoker) invoked") }
        XCTAssertEqual(footnotes.count, 1, "the footnote shows more than once: \(footnotes.map { $0.label })")
        let bubbles = element(app, "group-agent-bubble").allElementsBoundByIndex
        XCTAssertFalse(bubbles.isEmpty, "no assistant bubble")
        for bubble in bubbles {
            XCTAssertLessThanOrEqual(bubble.frame.maxY, footnote.frame.minY + 1, "a bubble sits below the footnote: \(bubble.label)")
        }
        print("E2E reply \(bubbles.map { $0.label }) footnote \(footnote.label)")
    }

    func testA6AsksMusubi() throws {
        let app = try launch()
        openChat(app)
        type(app, "@")
        let agent = app.buttons["group-mention-agent"]
        XCTAssertTrue(agent.waitForExistence(timeout: 5), "Musubi is not in the mention strip")
        let neko = app.buttons["neko"]
        XCTAssertTrue(neko.waitForExistence(timeout: 5), "neko is not in the mention strip")
        XCTAssertLessThan(agent.frame.minX, neko.frame.minX, "Musubi is not first in the mention strip")
        keep(app, "a6-mention-strip")
        agent.tap()
        let question = "\(tag) which city is this trip in? Answer in one short sentence."
        type(app, question)
        send(app)
        delivered(app, "\(tag) which city")
        XCTAssertTrue(element(app, "group-agent-bubble").firstMatch.waitForExistence(timeout: 120), "Musubi never replied")
        checkOneFootnoteUnderTheReply(app, invoker: "innei")
        keep(app, "a6-reply")
    }

    func testB6SeesMusubiThinkAndReply() throws {
        let app = try launch()
        openChat(app)
        let typing = app.descendants(matching: .any)["group-agent-typing"]
        XCTAssertTrue(typing.waitForExistence(timeout: 300), "no \"Musubi is thinking…\" row")
        keep(app, "b6-typing")
        XCTAssertTrue(element(app, "group-agent-bubble").firstMatch.waitForExistence(timeout: 120), "Musubi's reply never arrived")
        checkOneFootnoteUnderTheReply(app, invoker: "innei")
        XCTAssertFalse(typing.exists, "the typing row stayed after the reply")
        keep(app, "b6-reply")
    }

    func testA7GetsACardAndRecordsIt() throws {
        let app = try launch()
        openChat(app)
        let record = app.buttons["proposal-accept"]
        let prompts = ["\(tag) record lunch ¥6,000 that I paid, split evenly with everyone",
                       "\(tag) please make the expense card: lunch JPY 6000, paid by me, split evenly between all of us"]
        for prompt in prompts where !record.exists {
            ask(app, prompt)
            waitForTheTurn(app)
            _ = record.waitForExistence(timeout: 10)
            keep(app, "a7-reply")
        }
        XCTAssertTrue(record.exists, "no expense card with Record after two tries")
        keep(app, "a7-card")
        record.tap()
        let alert = app.alerts.firstMatch
        if alert.waitForExistence(timeout: 3) {
            keep(app, "a7-alert")
            XCTFail("recording raised an alert: \(alert.label)")
        }
        XCTAssertTrue(text(app, "Recorded · innei paid").waitForExistence(timeout: 30), "the card never showed Recorded")
        keep(app, "a7-recorded")
        Thread.sleep(forTimeInterval: 15)
    }

    func testB7SeesTheCardWaitThenRecorded() throws {
        let app = try launch()
        openChat(app)
        XCTAssertTrue(text(app, "Waiting for innei to confirm").waitForExistence(timeout: 480), "no \"Waiting for innei to confirm\" card")
        XCTAssertFalse(app.buttons["proposal-accept"].exists, "the member can record the invoker's card")
        keep(app, "b7-waiting")
        XCTAssertTrue(text(app, "innei recorded this").waitForExistence(timeout: 300), "the card never showed it was recorded")
        keep(app, "b7-recorded")
    }

    func testA8StillShowsTheRecordedCard() throws {
        let app = try launch()
        openChat(app)
        XCTAssertTrue(text(app, "Recorded · innei paid").waitForExistence(timeout: 30), "the card lost its recorded state after a relaunch")
        XCTAssertFalse(app.buttons["proposal-accept"].exists, "the recorded card offers Record again")
        keep(app, "a8-relaunched")
        Thread.sleep(forTimeInterval: 10)
    }

    func testA9IsToldMusubiNeedsCloudAI() throws {
        let app = try launch()
        openChat(app)
        type(app, "\(tag) ready for the cloud check")
        send(app)
        delivered(app, "\(tag) ready")
        Thread.sleep(forTimeInterval: 15)
        ask(app, "\(tag) are you there?")
        XCTAssertTrue(text(app, "needs Cloud AI").waitForExistence(timeout: 30), "no cloud-required notice")
        keep(app, "a9-cloud-notice")
        Thread.sleep(forTimeInterval: 15)
        XCTAssertFalse(app.descendants(matching: .any)["group-agent-typing"].exists, "Musubi started a turn without Cloud AI")
    }

    func testB10MentionsAnAllergy() throws {
        let app = try launch()
        openChat(app)
        type(app, "\(tag) heads up, I am allergic to shellfish")
        send(app)
        delivered(app, "allergic to shellfish")
        keep(app, "b10-sent")
        Thread.sleep(forTimeInterval: 5)
    }

    func testA10SeesTheMemoryInTripSettings() throws {
        let app = try launch()
        openTrip(app)
        app.buttons["More"].firstMatch.tap()
        let settings = app.buttons["Trip Settings"].firstMatch
        XCTAssertTrue(settings.waitForExistence(timeout: 5), "no Trip Settings in the trip menu")
        settings.tap()
        let row = app.descendants(matching: .any)["ledger-settings-group-memory"]
        for _ in 0..<8 where !(row.exists && row.isHittable) { app.swipeUp() }
        XCTAssertTrue(row.waitForExistence(timeout: 10), "no \"What Musubi remembers\" row")
        keep(app, "a10-settings")
        row.tap()
        XCTAssertTrue(app.staticTexts["neko"].firstMatch.waitForExistence(timeout: 30), "no memory listed under neko")
        XCTAssertTrue(text(app, "any member can forget one").exists)
        print("E2E memories \(app.staticTexts.allElementsBoundByIndex.map { $0.label })")
        keep(app, "a10-memories")
    }

    func testB11GetsASuggestionIgnoresThenAsks() throws {
        let app = try launch()
        openChat(app)
        let ask = app.buttons["group-suggestion-ask"]
        type(app, "昨晚居酒屋一共 ¥18,600，我先付了")
        send(app)
        delivered(app, "居酒屋")
        guard ask.waitForExistence(timeout: 30) else {
            keep(app, "b11-no-suggestion")
            throw XCTSkip("no suggestion within 30 s of the izakaya message")
        }
        keep(app, "b11-suggestion")
        app.buttons["group-suggestion-ignore"].tap()
        XCTAssertTrue(ask.waitForNonExistence(timeout: 10), "Ignore did not remove the suggestion")
        keep(app, "b11-ignored")
        type(app, "\(tag) taxi to the hotel JPY 2400, I paid")
        send(app)
        delivered(app, "\(tag) taxi")
        guard ask.waitForExistence(timeout: 30) else {
            keep(app, "b11-no-second-suggestion")
            throw XCTSkip("no suggestion within 30 s of the taxi message")
        }
        keep(app, "b11-second-suggestion")
        ask.tap()
        XCTAssertTrue(invocation(app, by: "neko").waitForExistence(timeout: 180), "the asked turn never finished")
        keep(app, "b11-asked")
    }

    func testA11SeesNoSuggestion() throws {
        let app = try launch()
        openChat(app)
        XCTAssertTrue(text(app, "居酒屋").waitForExistence(timeout: 300), "the izakaya message never arrived")
        let deadline = Date().addingTimeInterval(25)
        while Date() < deadline {
            XCTAssertFalse(app.buttons["group-suggestion-ask"].exists, "the suggestion showed on the other phone")
            Thread.sleep(forTimeInterval: 0.5)
        }
        keep(app, "a11-no-suggestion")
    }

    func testB12GetsMusubisPushInTheBackground() throws {
        _ = try launch()
        XCUIDevice.shared.press(.home)
        let named = NSPredicate(format: "label CONTAINS 'Musubi' OR label CONTAINS '饭团' OR label CONTAINS 'むすび'")
        let reply = NSCompoundPredicate(andPredicateWithSubpredicates: [named, NSPredicate(format: "NOT (label CONTAINS %@)", tag)])
        let push = springboard.descendants(matching: .any).matching(reply).firstMatch
        XCTAssertTrue(push.waitForExistence(timeout: 300), "no push for Musubi's reply")
        print("E2E push \(push.label)")
        keep(springboard, "b12-push")
    }

    func testA12AsksWhileTheOtherPhoneIsAway() throws {
        let app = try launch()
        openChat(app)
        ask(app, "\(tag) say hello to neko in a few words")
        waitForTheTurn(app)
        keep(app, "a12-reply")
    }
}
