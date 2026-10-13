import XCTest

final class BillingUITests: XCTestCase {
    @MainActor func testPointsPackKeepsUsagePresented() throws {
        let env = ProcessInfo.processInfo.environment
        let session = try XCTUnwrap(env["E2E_SESSION"], "Run with scripts/sim-e2e.sh")
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-onboarded", "YES", "-account-session", session,
                               "-relayBaseURL", env["E2E_RELAY"] ?? "http://127.0.0.1:3000",
                               "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        let profile = app.buttons["home-profile"]
        XCTAssertTrue(profile.waitForExistence(timeout: 15))
        profile.tap()
        let usage = app.buttons["settings-usage"]
        XCTAssertTrue(usage.waitForExistence(timeout: 15))
        for _ in 0..<4 where !usage.isHittable { app.swipeUp() }
        usage.tap()
        let points = app.buttons.containing(.staticText, identifier: "Buy AI Points").firstMatch
        XCTAssertTrue(points.waitForExistence(timeout: 15))
        for _ in 0..<2 {
            points.tap()
            let close = app.buttons["pro-close"]
            XCTAssertTrue(close.waitForExistence(timeout: 5))
            XCTAssertFalse(close.waitForNonExistence(timeout: 3), "Opening a pack must not dismiss the presentation stack")
            close.tap()
            XCTAssertTrue(close.waitForNonExistence(timeout: 5))
            XCTAssertTrue(app.navigationBars["Usage"].exists)
            XCTAssertTrue(points.isHittable, "Closing the pack must return to Usage")
        }
    }

    @MainActor func testSwitchingBetweenProAndPoints() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SIMULATOR_DEVICE_NAME"]?.hasPrefix("Nyatabi Billing QA") == true)
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-debug-fresh", "-onboarded", "YES", "-account-signed-out", "-relayBaseURL", "http://127.0.0.1:9", "-debug-open", "open-pro"]
        app.launch()
        cancelAppleAccountPrompt()
        XCTAssertTrue(app.staticTexts["下一趟，也一起出发"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["不限自建账本"].exists)
        XCTAssertEqual(app.buttons["paywall-buy"].label, "登录并订阅")
        XCTAssertTrue(app.buttons["paywall-yearly"].exists)
        XCTAssertTrue(app.buttons["paywall-lifetime"].exists)
        let points = app.buttons["billing-show-points"]
        scroll(app, above: points)
        points.tap()
        XCTAssertTrue(app.staticTexts["单次购买，不自动续费"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.buttons["paywall-buy"].label, "登录并购买")
        let capture = XCTAttachment(screenshot: app.screenshot())
        capture.name = "points-pack-sheet"
        capture.lifetime = .keepAlways
        add(capture)
        let pro = app.buttons["billing-show-pro"]
        scroll(app, above: pro)
        pro.tap()
        XCTAssertTrue(app.staticTexts["不限自建账本"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.navigationBars["喵旅 Pro"].buttons["BackButton"].waitForNonExistence(timeout: 3), "cross-selling back to the root kind pops instead of pushing")
        app.buttons["pro-close"].tap()
        XCTAssertTrue(app.staticTexts["下一趟，也一起出发"].waitForNonExistence(timeout: 5))
    }

    @MainActor func testProSheetWithAccessibilityText() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SIMULATOR_DEVICE_NAME"]?.hasPrefix("Nyatabi Billing QA") == true)
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-debug-fresh", "-onboarded", "YES", "-account-signed-out", "-relayBaseURL", "http://127.0.0.1:9",
                               "-debug-open", "open-pro", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        app.launch()
        cancelAppleAccountPrompt()
        XCTAssertTrue(app.staticTexts["下一趟，也一起出发"].waitForExistence(timeout: 10))
        let buy = app.buttons["paywall-buy"]
        for _ in 0..<4 where !buy.isHittable { app.swipeUp() }
        XCTAssertTrue(buy.isHittable)
        XCTAssertTrue(app.buttons["pro-close"].isHittable)
        let close = app.buttons["pro-close"]
        XCTAssertGreaterThanOrEqual(close.frame.width, 36)
        XCTAssertGreaterThanOrEqual(close.frame.height, 36)
        XCTAssertEqual(close.frame.width, close.frame.height, accuracy: 1)
        let capture = XCTAttachment(screenshot: app.screenshot())
        capture.name = "pro-sheet-accessibility"
        capture.lifetime = .keepAlways
        add(capture)
        app.buttons["pro-close"].tap()
        XCTAssertTrue(app.staticTexts["下一趟，也一起出发"].waitForNonExistence(timeout: 5))
    }

    @MainActor func testLedgerLimitAndCompletingALedgerReleaseTheSlot() throws {
        // This test resets only its dedicated simulator, never a personal device or the shared development simulator.
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SIMULATOR_DEVICE_NAME"]?.hasPrefix("Nyatabi Billing QA") == true)
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-debug-fresh", "-onboarded", "YES", "-account-signed-out", "-relayBaseURL", "http://127.0.0.1:9"]
        app.launch()
        createLedger(app, name: "Billing QA 日常")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        createLedger(app, name: "Billing QA 旅行")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        addLedger(app)
        cancelAppleAccountPrompt()
        XCTAssertTrue(app.staticTexts["账本数量已达上限"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["paywall-buy"].exists)
        XCTAssertTrue(app.staticTexts["或者先完成一本账本"].exists)
        XCTAssertFalse(app.textFields["create-name"].exists)
        let capture = XCTAttachment(screenshot: app.screenshot())
        capture.name = "ledger-limit"
        capture.lifetime = .keepAlways
        add(capture)
        let done = app.buttons["完成Billing QA 日常"]
        scroll(app, above: done)
        done.tap()
        app.buttons["完成「Billing QA 日常」"].tap()
        XCTAssertTrue(app.staticTexts["账本数量已达上限"].waitForNonExistence(timeout: 5))
        createLedger(app, name: "Billing QA 第三本")
        XCTAssertTrue(app.staticTexts["Billing QA 第三本"].exists)
    }

    @MainActor private func scroll(_ app: XCUIApplication, above element: XCUIElement) {
        let bar = app.buttons["paywall-buy"]
        for _ in 0..<6 where !(element.isHittable && element.frame.maxY < bar.frame.minY) { app.swipeUp() }
    }

    // Product loading on a simulator without a StoreKit configuration asks for an Apple Account; cancelling leaves the sheet in its offline state.
    @MainActor private func cancelAppleAccountPrompt() {
        let cancel = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Cancel"]
        if cancel.waitForExistence(timeout: 5) { cancel.tap() }
    }

    @MainActor private func addLedger(_ app: XCUIApplication) {
        XCTAssertTrue(app.buttons["home-add"].waitForExistence(timeout: 15))
        app.buttons["home-add"].tap()
        app.buttons["home-new-ledger"].tap()
    }

    @MainActor private func createLedger(_ app: XCUIApplication, name: String) {
        addLedger(app)
        let field = app.textFields["create-name"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText(name)
        let me = app.textFields["create-my-name"]
        if me.exists { me.tap(); me.typeText("QA") }
        app.buttons["create-confirm"].tap()
        XCTAssertTrue(field.waitForNonExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts[name].waitForExistence(timeout: 10))
    }
}
