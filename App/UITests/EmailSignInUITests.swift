import XCTest

final class EmailSignInUITests: XCTestCase {
    private let email = "review-sim@example.com"
    private let password = "sim-review-password-2026"

    override func setUp() {
        continueAfterFailure = false
        XCUIDevice.shared.appearance = .light
        addUIInterruptionMonitor(withDescription: "Password saving") { interruption in
            let notNow = interruption.buttons["Not Now"]
            guard notNow.exists else { return false }
            notNow.tap()
            return true
        }
    }

    func testPrecreatedEmailAccountCanSignInSignOutAndDelete() throws {
        let env = ProcessInfo.processInfo.environment
        let relay = try XCTUnwrap(env["E2E_RELAY"], "Run with SIM_E2E_EMAIL_ACCOUNT=1 SIM_E2E_NO_BIND=1 scripts/sim-e2e.sh")
        XCTAssertEqual(env["E2E_NO_BIND"], "1", "Email login must bind the actual account, without the auto-binding fixture")
        let app = XCUIApplication()
        app.launchArguments = ["-debug-fresh", "-onboarded", "YES", "-relayBaseURL", relay, "-account-signed-out"]
        app.launch()
        openSettings(app)
        app.buttons["settings-login"].tap()
        let entry = app.buttons["sign-in-email"]
        XCTAssertTrue(entry.waitForExistence(timeout: 10))
        XCTAssertGreaterThan(entry.frame.minY, app.buttons["sign-in-apple"].frame.minY)
        keep(app, "email-secondary-entry")
        tapWhenReady(entry)
        XCTAssertTrue(app.buttons["email-sign-in-submit"].waitForExistence(timeout: 5))
        XCTAssertGreaterThan(app.navigationBars["邮箱登录"].frame.minY, app.frame.height * 0.3)
        keep(app, "email-half-sheet")
        XCTAssertFalse(app.buttons["email-sign-in-submit"].isEnabled)
        fill(app, password: "incorrect-password")
        app.secureTextFields["email-sign-in-password"].typeText("\n")
        XCTAssertTrue(app.staticTexts["email-sign-in-error"].waitForExistence(timeout: 10))
        keep(app, "email-invalid-credentials")
        app.buttons["取消"].firstMatch.tap()
        dismissPasswordPrompt(app)
        tapWhenReady(entry)
        fill(app, password: password)
        app.secureTextFields["email-sign-in-password"].typeText("\n")
        XCTAssertTrue(app.staticTexts["已使用邮箱登录"].waitForExistence(timeout: 15))
        dismissPasswordPrompt(app)
        XCTAssertFalse(app.buttons["ai-source"].exists)
        keep(app, "email-signed-in")

        openAccount(app)
        app.buttons["退出登录"].tap()
        XCTAssertTrue(app.buttons["account-login"].waitForExistence(timeout: 15))
        app.buttons["account-login"].tap()
        XCTAssertTrue(entry.waitForExistence(timeout: 10))
        tapWhenReady(entry)
        fill(app, password: password)
        app.secureTextFields["email-sign-in-password"].typeText("\n")
        XCTAssertTrue(app.buttons["注销账号"].waitForExistence(timeout: 15))
        dismissPasswordPrompt(app)
        app.buttons["注销账号"].tap()
        app.alerts.buttons["删除"].tap()
        fill(app, email: "review-other@example.com", password: password)
        app.secureTextFields["email-sign-in-password"].typeText("\n")
        XCTAssertTrue(app.staticTexts["email-sign-in-error"].waitForExistence(timeout: 10))
        XCTAssertEqual(app.staticTexts["email-sign-in-error"].label, "请使用当前已登录的邮箱账号")
        app.buttons["取消"].firstMatch.tap()
        dismissPasswordPrompt(app)
        app.buttons["注销账号"].tap()
        app.alerts.buttons["删除"].tap()
        fill(app, password: password)
        keep(app, "email-delete-confirmation")
        app.secureTextFields["email-sign-in-password"].typeText("\n")
        XCTAssertTrue(app.buttons["account-login"].waitForExistence(timeout: 15))
    }

    func testHeroViewportSurvivesEmailSheet() {
        for backdrop in ["japan", "shanghai", "world"] {
            let app = XCUIApplication()
            app.launchArguments = ["-debug-fresh", "-onboarded", "YES", "-account-signed-out", "-debug.loginBackdrop", backdrop]
            app.launch()
            openSettings(app)
            app.buttons["settings-login"].tap()
            let entry = app.buttons["sign-in-email"]
            XCTAssertTrue(entry.waitForExistence(timeout: 10))
            tapWhenReady(entry)
            XCTAssertTrue(app.buttons["email-sign-in-submit"].waitForExistence(timeout: 5))
            keep(app, "hero-\(backdrop)-email-sheet")
            app.buttons["取消"].firstMatch.tap()
            XCTAssertTrue(app.buttons["email-sign-in-submit"].waitForNonExistence(timeout: 5))
            let title = app.staticTexts["login-title"]
            let titleBefore = title.frame
            let entryBefore = entry.frame
            XCTAssertGreaterThan(titleBefore.minY, 180, "The illustration must retain visible space above the card")
            XCTAssertTrue(app.frame.contains(entryBefore))
            XCTAssertTrue(app.buttons["sign-in-apple"].isHittable)
            keep(app, "hero-\(backdrop)-settled")
            tapWhenReady(entry)
            XCTAssertTrue(app.buttons["email-sign-in-submit"].waitForExistence(timeout: 5))
            app.buttons["取消"].firstMatch.tap()
            XCTAssertTrue(app.buttons["email-sign-in-submit"].waitForNonExistence(timeout: 5))
            XCTAssertEqual(title.frame.minY, titleBefore.minY, accuracy: 1)
            XCTAssertEqual(entry.frame.minY, entryBefore.minY, accuracy: 1)
            keep(app, "hero-\(backdrop)-restored")
            app.terminate()
        }
    }

    private func fill(_ app: XCUIApplication, email addressValue: String? = nil, password: String) {
        let address = app.textFields["email-sign-in-address"]
        XCTAssertTrue(address.waitForExistence(timeout: 5))
        tapWhenReady(address)
        address.typeText((addressValue ?? email) + "\n")
        let secret = app.secureTextFields["email-sign-in-password"]
        secret.typeText(password)
    }

    private func dismissPasswordPrompt(_ app: XCUIApplication) {
        let notNow = app.buttons["Not Now"]
        guard notNow.waitForExistence(timeout: 3) else { return }
        // The password service is hosted in a separate window; use its observed screen frame. A tap during its entrance animation is dropped, so retry.
        for _ in 0..<3 where notNow.exists {
            let frame = notNow.frame
            app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: frame.midX, dy: frame.midY)).tap()
            _ = notNow.waitForNonExistence(timeout: 3)
        }
        XCTAssertFalse(notNow.exists, "the Save Password prompt stayed open")
    }

    private func tapWhenReady(_ element: XCUIElement) {
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hittable == true"), object: element)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 5), .completed)
        element.tap()
    }

    private func openSettings(_ app: XCUIApplication) {
        let profile = app.buttons["我的"]
        XCTAssertTrue(profile.waitForExistence(timeout: 20))
        profile.tap()
        let menu = app.buttons["应用设置"]
        if menu.waitForExistence(timeout: 3) { menu.tap() }
        XCTAssertTrue(app.navigationBars["设置"].waitForExistence(timeout: 10))
    }

    private func openAccount(_ app: XCUIApplication) {
        let profile = app.buttons.matching(NSPredicate(format: "label BEGINSWITH '个人资料' OR label BEGINSWITH 'Profile,'")).firstMatch
        XCTAssertTrue(profile.waitForExistence(timeout: 5))
        profile.tap()
        XCTAssertTrue(app.buttons["退出登录"].waitForExistence(timeout: 10))
    }

    private func keep(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
