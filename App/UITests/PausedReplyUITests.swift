import XCTest

final class PausedReplyUITests: XCTestCase {
    private let env = ProcessInfo.processInfo.environment
    private var tag: String { env["E2E_TAG"] ?? "E2E" }
    private var round: String { env["E2E_ROUND"] ?? "1" }
    private var code: String { env["E2E_CODE"] ?? "4821" }
    override func setUp() { continueAfterFailure = false }

    private func launch(fresh: Bool, arguments: [String] = []) throws -> XCUIApplication {
        let session = try XCTUnwrap(env["E2E_SESSION"], "needs E2E_SESSION; run through scripts/pause-e2e.sh")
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

    private func finish(_ app: XCUIApplication, timeout: TimeInterval = 180) {
        let retries = app.buttons.matching(identifier: "Retry").count
        XCTAssertTrue(app.buttons["Stop"].waitForNonExistence(timeout: timeout), "the reply never finished")
        XCTAssertLessThanOrEqual(app.buttons.matching(identifier: "Retry").count, retries, "the reply failed")
    }

    private func text(_ app: XCUIApplication, containing value: String) -> XCUIElement {
        app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", value)).firstMatch
    }

    private func reply(_ app: XCUIApplication, containing value: String) -> XCUIElement {
        app.staticTexts.matching(NSPredicate(format: "identifier == 'assistant-bubble' AND label CONTAINS %@", value)).firstMatch
    }

    private func capture(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    private func continueButton(_ app: XCUIApplication) -> XCUIElement { app.buttons["paused-reply-continue"] }

    func testP1PausesWhenTheCloudNeedsEarlierMessages() throws {
        let note = "\(tag) note \(round): the booking number for our Kyoto ryokan is \(code)."
        if env["E2E_FRESH"] == "1" {
            // The first turn of a new chat copies existing messages into the transcript; warm up so the seeded note stays outside it.
            let warm = try launch(fresh: true)
            send(warm, "\(tag) hello")
            finish(warm)
            warm.terminate()
        }
        let app = try launch(fresh: false, arguments: ["-debug-no-continued-processing", "-debug-seed-history", note, "-debug-reply-delay", "8"])
        send(app, "\(tag) ask \(round): What was the booking number for our Kyoto ryokan from my note \(round) a few days ago? Check our earlier messages.")
        if !app.buttons["Stop"].waitForExistence(timeout: 3) { app.buttons["Send to Musubi"].tap() }
        XCTAssertTrue(app.buttons["Stop"].waitForExistence(timeout: 5), "the reply never started")
        XCUIDevice.shared.press(.home)
        Thread.sleep(forTimeInterval: 8)
        app.terminate()
        Thread.sleep(forTimeInterval: 45)
        let reopened = try launch(fresh: false)
        XCTAssertTrue(continueButton(reopened).waitForExistence(timeout: 60), "the paused reply never showed its card")
        XCTAssertTrue(text(reopened, containing: "Paused: needs this iPhone").exists)
        XCTAssertTrue(reopened.buttons["paused-reply-stop"].exists)
        capture(reopened, "paused-card")
    }

    func testP2KeepsThePauseAfterARestartAndContinues() throws {
        let app = try launch(fresh: false)
        let resume = continueButton(app)
        XCTAssertTrue(resume.waitForExistence(timeout: 20), "the card did not survive the restart")
        XCTAssertTrue(resume.isEnabled)
        resume.tap()
        XCTAssertTrue(resume.waitForNonExistence(timeout: 60), "the card never went away after Continue")
        finish(app)
        XCTAssertTrue(reply(app, containing: code).waitForExistence(timeout: 10), "the reply does not contain the code \(code)")
        capture(app, "continued-reply")
    }

    func testP3ContinueFailsWithAToast() throws {
        let app = try launch(fresh: false)
        let resume = continueButton(app)
        XCTAssertTrue(resume.waitForExistence(timeout: 20))
        resume.tap()
        let toast = text(app, containing: "continue this reply")
        XCTAssertTrue(toast.waitForExistence(timeout: 60), "no failure toast")
        capture(app, "continue-failed-toast")
        XCTAssertEqual(app.alerts.count, 0, "an alert showed instead of a toast")
        XCTAssertTrue(resume.waitForExistence(timeout: 5))
        XCTAssertTrue(resume.isEnabled, "Continue stayed disabled after the failure")
    }

    func testP4StopEndsThePausedReply() throws {
        let app = try launch(fresh: false)
        let stop = app.buttons["paused-reply-stop"]
        XCTAssertTrue(stop.waitForExistence(timeout: 20))
        stop.tap()
        XCTAssertTrue(continueButton(app).waitForNonExistence(timeout: 30), "the card stayed after Stop")
        XCTAssertTrue(app.buttons["Stop"].waitForNonExistence(timeout: 30), "the composer still shows Stop")
        capture(app, "stopped")
        let reopened = try launch(fresh: false)
        XCTAssertFalse(continueButton(reopened).waitForExistence(timeout: 10), "the card came back after a restart")
    }

    func testP5ExpiredPauseSendsTheQuestionAgain() throws {
        let app = try launch(fresh: false)
        let again = app.buttons["Send again"]
        XCTAssertTrue(again.waitForExistence(timeout: 60), "the expired pause never showed Send again")
        XCTAssertTrue(app.staticTexts["Reply expired"].exists)
        XCTAssertFalse(continueButton(app).exists)
        capture(app, "expired")
        again.tap()
        XCTAssertTrue(again.waitForNonExistence(timeout: 30))
        finish(app)
        XCTAssertTrue(reply(app, containing: code).waitForExistence(timeout: 10), "the new reply does not contain the code \(code)")
        capture(app, "sent-again")
    }
}
