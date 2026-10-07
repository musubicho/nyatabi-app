import XCTest

final class CloudCapsuleUITests: XCTestCase {
    private let env = ProcessInfo.processInfo.environment
    override func setUp() { continueAfterFailure = false }

    private func launch(fresh: Bool) throws -> XCUIApplication {
        let session = try XCTUnwrap(env["E2E_SESSION"], "needs E2E_SESSION; run through scripts/sim-e2e.sh")
        let app = XCUIApplication()
        app.launchArguments = ["-onboarded", "YES", "-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-relayBaseURL", env["E2E_RELAY"] ?? "http://127.0.0.1:3001",
                               "-account-session", session, "-debug-open", "open-home-chat"] + (fresh ? ["-debug-fresh"] : [])
        app.launch()
        XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout: 25))
        return app
    }

    func testReplyFinishesOnTheServerAfterTheAppIsClosedMidReply() throws {
        let app = try launch(fresh: true)
        let field = app.textViews.firstMatch
        field.tap()
        field.typeText("In about 400 words, describe a relaxed day trip to Nara, hour by hour.")
        app.buttons["Send to Musubi"].tap()
        XCTAssertTrue(app.buttons["Stop"].waitForExistence(timeout: 30), "the reply never started")
        XCUIDevice.shared.press(.home)
        Thread.sleep(forTimeInterval: 2.5)
        app.terminate()
        Thread.sleep(forTimeInterval: 30)

        let reopened = try launch(fresh: false)
        let reply = reopened.staticTexts.matching(identifier: "assistant-bubble").firstMatch
        XCTAssertTrue(reply.waitForExistence(timeout: 60), "the server's reply never reached the chat")
        XCTAssertTrue(reopened.buttons["Stop"].waitForNonExistence(timeout: 60))
        XCTAssertFalse(reopened.buttons["Retry"].exists, "the turn was interrupted instead of handed off")
        XCTAssertTrue(reply.label.localizedCaseInsensitiveContains("Nara"), "unexpected reply: \(reply.label)")
    }
}
