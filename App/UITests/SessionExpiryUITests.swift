import XCTest

final class SessionExpiryUITests: XCTestCase {
    private let env = ProcessInfo.processInfo.environment

    @MainActor func testExpiredSessionAsksToSignInAgainFromChatAndSettings() throws {
        continueAfterFailure = false
        let relay = try XCTUnwrap(env["E2E_RELAY"].flatMap(URL.init(string:)), "run through scripts/sim-e2e.sh")
        let session = try XCTUnwrap(env["E2E_SESSION"])
        let app = launch(relay, ["-account-session", session, "-debug-open", "open-home-chat"])
        let input = app.textViews["composer.input"]
        XCTAssertTrue(input.waitForExistence(timeout: 25))
        // Let the launch sign-in bind the device before the server forgets the session.
        Thread.sleep(forTimeInterval: 5)
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let allow = springboard.buttons["Allow"]
        if allow.waitForExistence(timeout: 3) { allow.tap() }
        XCTAssertEqual(try endSession(session, relay: relay), 200)

        // Any call made with the dead session (billing refresh, a reply) flips the account to expired; an open chat then asks at once.
        let title = app.staticTexts["sign-in-title"]
        if !title.waitForExistence(timeout: 10) {
            input.tap()
            input.typeText("How much did we spend?")
            app.buttons["发送给饭团"].tap()
        }
        XCTAssertTrue(title.waitForExistence(timeout: 30), "the expired session didn't ask to sign in again")
        keep(app, "chat-sign-in-sheet")
        app.swipeDown(velocity: .fast)
        XCTAssertTrue(app.staticTexts["sign-in-title"].waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons["composer-notice"].waitForExistence(timeout: 5), "the composer doesn't show the expired sign-in")
        keep(app, "chat-expired-notice")

        app.terminate()
        let relaunched = launch(relay, [])
        let profile = relaunched.buttons["我的"]
        XCTAssertTrue(profile.waitForExistence(timeout: 20))
        profile.tap()
        let menu = relaunched.buttons["应用设置"]
        if menu.waitForExistence(timeout: 3) { menu.tap() }
        let account = relaunched.buttons.matching(NSPredicate(format: "label BEGINSWITH '个人资料'")).firstMatch
        XCTAssertTrue(account.waitForExistence(timeout: 10))
        account.tap()
        let again = relaunched.buttons["account-sign-in-again"]
        XCTAssertTrue(again.waitForExistence(timeout: 10), "Settings has no way to sign in again")
        keep(relaunched, "settings-sign-in-again")
        again.tap()
        XCTAssertTrue(relaunched.buttons["login-close"].waitForExistence(timeout: 10), "Sign In Again doesn't open the sign-in page")
        keep(relaunched, "settings-sign-in-page")
    }

    @MainActor private func launch(_ relay: URL, _ arguments: [String]) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-debug-seed", "-onboarded", "YES", "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN",
                               "-relayBaseURL", relay.absoluteString] + arguments
        app.launch()
        return app
    }

    private func endSession(_ session: String, relay: URL) throws -> Int {
        var request = URLRequest(url: relay.appending(path: "api/auth/sign-out"))
        request.httpMethod = "POST"
        request.httpBody = Data("{}".utf8)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(session)", forHTTPHeaderField: "Authorization")
        let done = expectation(description: "sign-out")
        nonisolated(unsafe) var status = 0
        URLSession.shared.dataTask(with: request) { _, response, _ in
            status = (response as? HTTPURLResponse)?.statusCode ?? 0
            done.fulfill()
        }.resume()
        wait(for: [done], timeout: 30)
        return status
    }

    private func keep(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
