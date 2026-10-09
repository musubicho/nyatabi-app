import XCTest

final class DeviceRelayUITests: XCTestCase {
    private let env = ProcessInfo.processInfo.environment
    private var tag: String { env["E2E_TAG"] ?? "E2E" }
    override func setUp() { continueAfterFailure = false }

    private func launch(fresh: Bool, arguments: [String] = []) throws -> XCUIApplication {
        let session = try XCTUnwrap(env["E2E_SESSION"], "needs E2E_SESSION; run through scripts/device-e2e.sh")
        let app = XCUIApplication()
        app.launchArguments = ["-onboarded", "YES", "-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-relayBaseURL", try XCTUnwrap(env["E2E_RELAY"]),
                               "-account-session", session, "-debug-open", "open-home-chat"] + (fresh ? ["-debug-fresh"] : []) + arguments
        app.launch()
        XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout: 30))
        return app
    }

    private func send(_ app: XCUIApplication, _ text: String) {
        let field = app.textViews.firstMatch
        field.tap()
        field.typeText(text)
        app.buttons["Send to Musubi"].tap()
    }

    private func finish(_ app: XCUIApplication) {
        XCTAssertTrue(app.buttons["Stop"].waitForNonExistence(timeout: 180), "the reply never finished")
        XCTAssertFalse(app.buttons["Retry"].exists, "the reply failed")
    }

    // Chat cells scrolled off screen are not in the accessibility tree, so look further up after the newest messages.
    private func shows(_ app: XCUIApplication, _ prefix: String, timeout: TimeInterval) -> Bool {
        let bubble = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", prefix)).firstMatch
        if bubble.waitForExistence(timeout: timeout) { return true }
        for _ in 0..<6 {
            app.collectionViews.firstMatch.swipeDown()
            if bubble.waitForExistence(timeout: 2) { return true }
        }
        return false
    }

    private func declineTransfer(_ app: XCUIApplication) {
        let alert = app.alerts["Send your chats to your new device?"]
        if alert.waitForExistence(timeout: 20) { alert.buttons["Not Now"].tap() }
    }

    func testB0JoinsTheAccount() throws {
        _ = try launch(fresh: true)
        Thread.sleep(forTimeInterval: 5)
    }

    func testA1SendsACloudTurn() throws {
        let app = try launch(fresh: true)
        send(app, "\(tag) one: In five words, why visit Nara?")
        finish(app)
    }

    func testB1SeesTheTurnAndReplies() throws {
        let app = try launch(fresh: false)
        declineTransfer(app)
        XCTAssertTrue(shows(app, "\(tag) one", timeout: 90), "the turn from the other phone never arrived")
        send(app, "\(tag) two: And Kyoto, in five words?")
        finish(app)
    }

    func testA2SeesTheOtherPhonesReply() throws {
        let app = try launch(fresh: false)
        XCTAssertTrue(shows(app, "\(tag) two", timeout: 90), "the other phone's turn never arrived")
    }

    func testA3FinishesTheReplyOnTheServerAfterTheAppIsClosed() throws {
        let app = try launch(fresh: false, arguments: ["-debug-no-continued-processing"])
        send(app, "\(tag) three: In about 400 words, plan a relaxed day in Nara, hour by hour.")
        XCTAssertTrue(app.buttons["Stop"].waitForExistence(timeout: 30), "the reply never started")
        XCUIDevice.shared.press(.home)
        Thread.sleep(forTimeInterval: 2.5)
        app.terminate()
        Thread.sleep(forTimeInterval: 40)
        let reopened = try launch(fresh: false)
        XCTAssertTrue(shows(reopened, "\(tag) three", timeout: 10))
        finish(reopened)
        XCTAssertGreaterThanOrEqual(reopened.staticTexts.matching(identifier: "assistant-bubble").count, 3)
    }

    func testA5FinishesTheReplyOnThePhoneInTheBackground() throws {
        let app = try launch(fresh: false)
        send(app, "\(tag) five: In about 400 words, plan a relaxed day in Kyoto, hour by hour.")
        XCTAssertTrue(app.buttons["Stop"].waitForExistence(timeout: 30), "the reply never started")
        XCUIDevice.shared.press(.home)
        Thread.sleep(forTimeInterval: 60)
        app.activate()
        XCTAssertFalse(app.buttons["Stop"].waitForExistence(timeout: 3), "the reply did not finish in the background")
        XCTAssertFalse(app.buttons["Retry"].exists, "the reply failed")
        let stopped = app.staticTexts.matching(NSPredicate(format: "label == 'Stopped' OR label BEGINSWITH 'The reply'")).firstMatch
        XCTAssertFalse(stopped.exists, "the reply was stopped or interrupted")
        XCTAssertTrue(shows(app, "\(tag) five", timeout: 10))
    }

    func testB2ReceivesTheHistoryAsANewDevice() throws {
        let app = try launch(fresh: true)
        XCTAssertTrue(shows(app, "\(tag) one", timeout: 240), "the history never arrived")
        XCTAssertTrue(shows(app, "\(tag) three", timeout: 30))
    }

    func testA4SendsTheHistoryWhenAsked() throws {
        let app = try launch(fresh: false)
        let alert = app.alerts["Send your chats to your new device?"]
        XCTAssertTrue(alert.waitForExistence(timeout: 180), "the new device never asked for the history")
        alert.buttons["Send"].tap()
        XCTAssertTrue(alert.waitForNonExistence(timeout: 10))
        Thread.sleep(forTimeInterval: 20)
    }
}
