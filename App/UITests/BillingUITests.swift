import XCTest

final class BillingUITests: XCTestCase {
    @MainActor func testSwitchingBetweenSubscriptionAndCredits() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SIMULATOR_DEVICE_NAME"]?.hasPrefix("Musubicho Billing QA") == true)
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-debug-fresh", "-debug-no-seed", "-onboarded", "YES", "-account-signed-out", "-relayBaseURL", "http://127.0.0.1:9", "-debug-open", "open-pro"]
        app.launch()
        XCTAssertTrue(app.staticTexts["下一趟，也一起出发"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["不限自建账本"].exists)
        let credits = app.buttons["billing-show-credits"]
        for _ in 0..<4 where !credits.isHittable { app.swipeUp() }
        credits.tap()
        XCTAssertTrue(app.staticTexts["单次购买，不自动续费"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["不限自建账本"].exists)
        for _ in 0..<4 where !app.buttons["sign-in-apple"].isHittable { app.swipeUp() }
        XCTAssertTrue(app.buttons["sign-in-apple"].isHittable)
        XCTAssertTrue(app.buttons["sign-in-lobehub"].isHittable)
        XCTAssertGreaterThan(app.buttons["sign-in-apple"].frame.minY, app.buttons["pro-close"].frame.maxY)
        let capture = XCTAttachment(screenshot: app.screenshot())
        capture.name = "credits-sheet"
        capture.lifetime = .keepAlways
        add(capture)
        let subscription = app.buttons["billing-show-subscription"]
        for _ in 0..<4 where !subscription.isHittable { app.swipeDown() }
        subscription.tap()
        XCTAssertTrue(app.staticTexts["不限自建账本"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["不限自建账本"].exists)
        app.buttons["pro-close"].tap()
        XCTAssertTrue(app.staticTexts["下一趟，也一起出发"].waitForNonExistence(timeout: 5))
    }

    @MainActor func testProSheetWithAccessibilityText() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SIMULATOR_DEVICE_NAME"]?.hasPrefix("Musubicho Billing QA") == true)
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-debug-fresh", "-debug-no-seed", "-onboarded", "YES", "-account-signed-out", "-relayBaseURL", "http://127.0.0.1:9",
                               "-debug-open", "open-pro", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        app.launch()
        XCTAssertTrue(app.staticTexts["下一趟，也一起出发"].waitForExistence(timeout: 10))
        for _ in 0..<4 where !app.buttons["sign-in-apple"].isHittable { app.swipeUp() }
        XCTAssertTrue(app.buttons["sign-in-apple"].isHittable)
        XCTAssertTrue(app.buttons["sign-in-lobehub"].isHittable)
        XCTAssertGreaterThan(app.buttons["sign-in-lobehub"].frame.minY, app.buttons["sign-in-apple"].frame.maxY)
        XCTAssertTrue(app.buttons["pro-close"].isHittable)
        let close = app.buttons["pro-close"]
        XCTAssertGreaterThanOrEqual(close.frame.width, 40)
        XCTAssertGreaterThanOrEqual(close.frame.height, 40)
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
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SIMULATOR_DEVICE_NAME"]?.hasPrefix("Musubicho Billing QA") == true)
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-debug-fresh", "-debug-no-seed", "-onboarded", "YES", "-account-signed-out", "-relayBaseURL", "http://127.0.0.1:9"]
        app.launch()
        createLedger(app, name: "Billing QA 日常")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        createLedger(app, name: "Billing QA 旅行")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        addLedger(app)
        XCTAssertTrue(app.staticTexts["账本数量已达上限"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["billing-upgrade"].exists)
        XCTAssertFalse(app.textFields["create-name"].exists)
        let capture = XCTAttachment(screenshot: app.screenshot())
        capture.name = "ledger-limit"
        capture.lifetime = .keepAlways
        add(capture)
        app.buttons["billing-upgrade"].tap()
        XCTAssertTrue(app.staticTexts["下一趟，也一起出发"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["sign-in-apple"].exists)
        XCTAssertTrue(app.buttons["sign-in-lobehub"].exists)
        let proCapture = XCTAttachment(screenshot: app.screenshot())
        proCapture.name = "pro-sheet"
        proCapture.lifetime = .keepAlways
        add(proCapture)
        app.buttons["pro-close"].tap()
        app.buttons["完成Billing QA 日常"].tap()
        app.buttons["完成「Billing QA 日常」"].tap()
        XCTAssertTrue(app.buttons["完成Billing QA 日常"].waitForNonExistence(timeout: 5))
        app.buttons["billing-close"].tap()
        createLedger(app, name: "Billing QA 第三本")
        XCTAssertTrue(app.staticTexts["Billing QA 第三本"].exists)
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
