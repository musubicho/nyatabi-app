import XCTest

final class LoginUITests: XCTestCase {
    private let env = ProcessInfo.processInfo.environment
    private var relay: String { env["E2E_RELAY"] ?? "http://127.0.0.1:3000" }

    override func setUp() {
        continueAfterFailure = false
    }

    override func tearDown() {
        XCUIDevice.shared.appearance = .light
    }

    func testSigningInWithLobeHubFromThePanelMakesALobeHubAccount() throws {
        let app = launch(["-account-signed-out", "-debug-panel-session", try session(), "-account-provider", "lobehub",
                          "-lobehub-access-token", "debug-lobehub-token"])
        let notice = app.buttons["composer-notice"]
        XCTAssertTrue(notice.waitForExistence(timeout: 20))
        notice.tap()
        XCTAssertTrue(app.staticTexts["login-title"].waitForExistence(timeout: 10), "the notice did not open the full postcard")
        app.buttons["signin-debug"].tap()
        XCTAssertTrue(app.staticTexts["login-title"].waitForNonExistence(timeout: 20), "the postcard stayed open after sign-in")
        openSettings(app)
        XCTAssertTrue(app.buttons["settings-profile"].label.contains("已使用 LobeHub 登录"), "the account card does not say LobeHub")
        XCTAssertTrue(app.buttons["已保存的记忆"].waitForExistence(timeout: 10), "the LobeHub account has no Nyatabi Cloud section")
    }

    private func session() throws -> String {
        try XCTUnwrap(env["E2E_SESSION"], "needs E2E_SESSION; run through scripts/sim-e2e.sh")
    }

    private func launch(_ arguments: [String]) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-debug-fresh", "-onboarded", "YES", "-relayBaseURL", relay] + arguments
        app.launch()
        return app
    }

    private func openSettings(_ app: XCUIApplication) {
        let profile = app.buttons["我的"]
        XCTAssertTrue(profile.waitForExistence(timeout: 20), "the home has no 我的 button")
        profile.tap()
        let menuItem = app.buttons["应用设置"]
        if menuItem.waitForExistence(timeout: 3) { menuItem.tap() }
        XCTAssertTrue(app.navigationBars["设置"].waitForExistence(timeout: 10), "我的 did not open the settings")
    }

    private func expectButtons(_ app: XCUIApplication, apple: String, lobehub: String) {
        let appleButton = app.buttons["sign-in-apple"]
        let lobehubButton = app.buttons["sign-in-lobehub"]
        XCTAssertTrue(appleButton.waitForExistence(timeout: 5) && appleButton.isHittable, "no Apple button")
        XCTAssertTrue(lobehubButton.isHittable, "no LobeHub button")
        XCTAssertEqual(appleButton.label, apple)
        XCTAssertEqual(lobehubButton.label, lobehub)
        XCTAssertEqual(appleButton.frame.size, lobehubButton.frame.size, "the two buttons are not the same size")
    }

    private func send(_ app: XCUIApplication, _ text: String, input: XCUIElement) {
        XCTAssertTrue(input.waitForExistence(timeout: 10), "no input")
        input.tap()
        if !app.keyboards.firstMatch.waitForExistence(timeout: 5) { input.tap() }
        input.typeText(text)
        app.buttons.matching(identifier: "发送给饭团").matching(NSPredicate(format: "isEnabled == true")).firstMatch.tap()
    }

    private func keep(_ app: XCUIApplication, _ name: String) {
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = name
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }
}
