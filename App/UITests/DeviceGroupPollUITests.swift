import XCTest

final class DeviceGroupPollUITests: DeviceGroupUITestCase {
    private func cards(_ app: XCUIApplication) -> XCUIElementQuery {
        app.descendants(matching: .any).matching(identifier: "group-poll-card")
    }

    private func card(_ app: XCUIApplication, containing fragment: String) -> XCUIElement {
        cards(app).containing(NSPredicate(format: "label CONTAINS %@", fragment)).firstMatch
    }

    // The member poll has two options and Musubi is asked for three, so the third option tells its card apart.
    private func musubisCard(_ app: XCUIApplication) -> XCUIElement {
        cards(app).containing(.any, identifier: "group-poll-option-o3").firstMatch
    }

    private func option(_ card: XCUIElement, _ id: String) -> XCUIElement {
        card.descendants(matching: .any)["group-poll-option-\(id)"]
    }

    private func fill(_ app: XCUIApplication, _ identifier: String, _ value: String) {
        let field = app.textFields[identifier]
        XCTAssertTrue(field.waitForExistence(timeout: 10), "no \(identifier) field")
        field.tap()
        field.typeText(value)
    }

    private func waitForClosed(_ card: XCUIElement, timeout: TimeInterval) -> Bool {
        card.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Closed'")).firstMatch.waitForExistence(timeout: timeout)
    }

    func testP1AStartsAPollAndVotes() throws {
        let app = try launch()
        openChat(app)
        let attach = app.buttons["Add Attachment"]
        XCTAssertTrue(attach.waitForExistence(timeout: 10), "no + button in the composer")
        attach.tap()
        let item = app.buttons["Poll"]
        XCTAssertTrue(item.waitForExistence(timeout: 5), "no Poll item in the + menu")
        keep(app, "p1a-plus-menu")
        item.tap()
        let question = "\(tag) dinner tonight?"
        fill(app, "group-poll-question", question)
        fill(app, "group-poll-option-0", "Ramen")
        fill(app, "group-poll-option-1", "Sushi")
        keep(app, "p1a-composer")
        let send = app.buttons["group-poll-send"]
        XCTAssertTrue(send.isEnabled, "Send stays disabled with a question and two options")
        send.tap()
        let poll = card(app, containing: question)
        XCTAssertTrue(poll.waitForExistence(timeout: 20), "the poll card never appeared")
        XCTAssertTrue(poll.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Poll by innei'")).firstMatch.exists, "no author in the header")
        keep(app, "p1a-posted")
        option(poll, "o1").tap()
        XCTAssertTrue(poll.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS '1/2 voted'")).firstMatch.waitForExistence(timeout: 15),
                      "the vote did not register")
        keep(app, "p1a-voted")
        XCTAssertTrue(waitForClosed(poll, timeout: 300), "the poll never closed after the other member voted")
        keep(app, "p1a-closed")
    }

    func testP1BVotesAndClosesThePoll() throws {
        let app = try launch()
        openChat(app)
        let poll = card(app, containing: "\(tag) dinner tonight?")
        XCTAssertTrue(poll.waitForExistence(timeout: 300), "the poll never reached this phone")
        let voted = poll.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS '1/2 voted'")).firstMatch
        XCTAssertTrue(voted.waitForExistence(timeout: 120), "the owner's vote never arrived")
        keep(app, "p1b-before-vote")
        option(poll, "o1").tap()
        XCTAssertTrue(waitForClosed(poll, timeout: 30), "the poll did not close when everyone had voted")
        XCTAssertTrue(poll.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS '2 voted'")).firstMatch.exists)
        keep(app, "p1b-closed")
    }

    func testP2AAsksMusubiForAPoll() throws {
        let app = try launch()
        openChat(app)
        type(app, "@")
        let chip = app.buttons["group-mention-agent"]
        XCTAssertTrue(chip.waitForExistence(timeout: 5), "Musubi is not in the mention strip")
        chip.tap()
        type(app, "\(tag) we can't agree on dinner. Make a poll with ramen, sushi and curry.")
        send(app)
        delivered(app, "\(tag) we can't agree")
        let poll = musubisCard(app)
        guard poll.waitForExistence(timeout: 240) else {
            keep(app, "p2a-no-poll")
            return XCTFail("Musubi never posted a poll with three options")
        }
        keep(app, "p2a-musubi-poll")
        XCTAssertTrue(text(app, "innei invoked").waitForExistence(timeout: 30), "no invocation footnote under Musubi's poll")
        option(poll, "o1").tap()
        XCTAssertTrue(waitForClosed(poll, timeout: 300), "Musubi's poll never closed after both members voted")
        keep(app, "p2a-closed")
    }

    func testP2BVotesOnMusubisPoll() throws {
        let app = try launch()
        openChat(app)
        let first = card(app, containing: "\(tag) dinner tonight?")
        XCTAssertTrue(first.waitForExistence(timeout: 60), "the first poll is missing")
        let poll = musubisCard(app)
        guard poll.waitForExistence(timeout: 300) else {
            keep(app, "p2b-no-poll")
            return XCTFail("Musubi's poll never reached this phone")
        }
        let voted = poll.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS '1/2 voted'")).firstMatch
        XCTAssertTrue(voted.waitForExistence(timeout: 300), "the asker's vote never arrived")
        keep(app, "p2b-before-vote")
        option(poll, "o1").tap()
        XCTAssertTrue(waitForClosed(poll, timeout: 30), "Musubi's poll did not close when everyone had voted")
        keep(app, "p2b-closed")
    }
}
