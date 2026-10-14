import StoreKitTest
import XCTest

final class BillingUITests: XCTestCase {
    @MainActor func testLocalPurchaseFinishesWithoutSigningIn() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SIMULATOR_DEVICE_NAME"]?.hasPrefix("Nyatabi Billing QA") == true)
        continueAfterFailure = false
        let store = try SKTestSession(configurationFileNamed: "Nyatabi")
        store.disableDialogs = true
        store.clearTransactions()
        defer { store.clearTransactions() }
        let app = XCUIApplication()
        app.launchArguments = ["-debug-fresh", "-onboarded", "YES", "-account-signed-out", "-relayBaseURL", "http://127.0.0.1:9", "-debug-open", "open-pro"]
        app.launch()
        app.segmentedControls["paywall-purchase-type"].buttons["一次买断"].tap()
        let local = app.buttons["paywall-local"]
        scroll(app, above: local)
        local.tap()
        XCTAssertTrue(local.isSelected)
        let buy = app.buttons["paywall-buy"]
        XCTAssertTrue(buy.isEnabled)
        buy.tap()
        XCTAssertTrue(app.buttons["pro-close"].waitForNonExistence(timeout: 10), "A local StoreKit test purchase must finish the paywall flow")
        XCTAssertFalse(app.staticTexts["sign-in-title"].exists)
    }

    @MainActor func testSettingsPaywallKeepsItsSwiftUIPresentationAfterCancellingSignIn() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SIMULATOR_DEVICE_NAME"]?.hasPrefix("Nyatabi Billing QA") == true)
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-debug-fresh", "-onboarded", "YES", "-account-signed-out", "-relayBaseURL", "http://127.0.0.1:9"]
        app.launch()
        let profile = app.buttons["home-profile"]
        XCTAssertTrue(profile.waitForExistence(timeout: 15))
        profile.tap()
        let pro = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "喵旅 Pro")).firstMatch
        XCTAssertTrue(pro.waitForExistence(timeout: 15))
        for _ in 0..<6 where !pro.isHittable { app.swipeUp() }
        pro.tap()
        let buy = app.buttons["paywall-buy"]
        XCTAssertTrue(buy.waitForExistence(timeout: 10))
        buy.tap()
        let title = app.staticTexts["sign-in-title"]
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        dismissSignIn(app, title: title)
        XCTAssertTrue(title.waitForNonExistence(timeout: 5))
        XCTAssertTrue(buy.isHittable)
        app.buttons["pro-close"].tap()
        XCTAssertTrue(buy.waitForNonExistence(timeout: 5))
        XCTAssertTrue(pro.isHittable, "Closing the paywall must return to settings")
        pro.tap()
        XCTAssertTrue(buy.waitForExistence(timeout: 5), "The SwiftUI sheet can be opened again")
    }

    @MainActor func testPurchaseUsesSharedSignInAndCancellingKeepsTheSelection() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SIMULATOR_DEVICE_NAME"]?.hasPrefix("Nyatabi Billing QA") == true)
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-debug-fresh", "-onboarded", "YES", "-account-signed-out", "-relayBaseURL", "http://127.0.0.1:9", "-debug-open", "open-pro"]
        app.launch()
        cancelAppleAccountPrompt()
        let buy = app.buttons["paywall-buy"]
        XCTAssertTrue(buy.waitForExistence(timeout: 10))
        let weekly = app.buttons["paywall-weekly"]
        scroll(app, above: weekly)
        weekly.tap()
        XCTAssertTrue(weekly.isSelected)
        buy.tap()
        let title = app.staticTexts["sign-in-title"]
        XCTAssertTrue(title.waitForExistence(timeout: 5), "Purchase must present the shared sign-in sheet")
        XCTAssertTrue(app.buttons["sign-in-apple"].exists)
        XCTAssertTrue(app.buttons["sign-in-lobehub"].exists)
        XCTAssertTrue(app.buttons["sign-in-email"].exists)
        XCTAssertFalse(app.buttons["sign-in-manual"].exists)
        dismissSignIn(app, title: title)
        XCTAssertTrue(title.waitForNonExistence(timeout: 5))
        XCTAssertTrue(buy.isHittable)
        XCTAssertTrue(weekly.isSelected, "Cancelling sign-in must keep the chosen plan")
        buy.tap()
        XCTAssertTrue(title.waitForExistence(timeout: 5), "A cancelled sign-in can be reopened")
    }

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
        XCTAssertEqual(app.buttons["paywall-buy"].label, "登录并订阅")
        let yearly = app.buttons["paywall-yearly"]
        scroll(app, above: yearly)
        XCTAssertTrue(yearly.exists)
        app.segmentedControls["paywall-purchase-type"].buttons["一次买断"].tap()
        let lifetime = app.buttons["paywall-lifetime"]
        scroll(app, above: lifetime)
        XCTAssertTrue(lifetime.exists)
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
        XCTAssertTrue(app.navigationBars["喵旅 Pro"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.navigationBars["喵旅 Pro"].buttons["BackButton"].waitForNonExistence(timeout: 3), "cross-selling back to the root kind pops instead of pushing")
        app.buttons["pro-close"].tap()
        XCTAssertTrue(app.buttons["pro-close"].waitForNonExistence(timeout: 5))
    }

    @MainActor func testPlanGroupsAlignAndPreserveEachSelection() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SIMULATOR_DEVICE_NAME"]?.hasPrefix("Nyatabi Billing QA") == true)
        continueAfterFailure = false
        let store = try SKTestSession(configurationFileNamed: "Nyatabi")
        store.disableDialogs = true
        store.clearTransactions()
        defer { store.clearTransactions() }
        let app = XCUIApplication()
        app.launchArguments = ["-debug-fresh", "-onboarded", "YES", "-account-signed-out", "-relayBaseURL", "http://127.0.0.1:9",
                               "-debug-open", "open-pro", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        let monthly = app.buttons["paywall-monthly"]
        scroll(app, above: monthly)
        let yearly = app.buttons["paywall-yearly"]
        let weekly = app.buttons["paywall-weekly"]
        XCTAssertTrue(monthly.isSelected)
        XCTAssertEqual(monthly.frame.minY, yearly.frame.minY, accuracy: 1)
        XCTAssertEqual(monthly.frame.height, yearly.frame.height, accuracy: 1)
        XCTAssertEqual(monthly.frame.height, weekly.frame.height, accuracy: 1)
        XCTAssertFalse(app.buttons["paywall-local"].exists)
        yearly.tap()
        XCTAssertTrue(yearly.isSelected)
        let modes = app.segmentedControls["paywall-purchase-type"]
        modes.buttons["Buy Once"].tap()
        XCTAssertFalse(monthly.exists)
        let local = app.buttons["paywall-local"]
        XCTAssertTrue(local.isSelected)
        let bundle = app.buttons["paywall-lifetime"]
        XCTAssertEqual(local.frame.height, bundle.frame.height, accuracy: 1)
        bundle.tap()
        XCTAssertTrue(bundle.isSelected)
        modes.buttons["Subscription"].tap()
        XCTAssertTrue(yearly.isSelected)
        weekly.tap()
        XCTAssertTrue(weekly.isSelected)
        modes.buttons["Buy Once"].tap()
        XCTAssertTrue(bundle.isSelected)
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
        for _ in 0..<4 where !buy.isHittable { app.collectionViews["paywall-content"].swipeUp() }
        XCTAssertTrue(buy.isHittable)
        XCTAssertTrue(app.buttons["pro-close"].isHittable)
        XCTAssertGreaterThan(app.collectionViews["paywall-content"].frame.height, buy.frame.height, "Large text must leave room to read and choose plans")
        let close = app.buttons["pro-close"]
        XCTAssertGreaterThanOrEqual(close.frame.width, 36)
        XCTAssertGreaterThanOrEqual(close.frame.height, 36)
        XCTAssertEqual(close.frame.width, close.frame.height, accuracy: 1)
        let capture = XCTAttachment(screenshot: app.screenshot())
        capture.name = "pro-sheet-accessibility"
        capture.lifetime = .keepAlways
        add(capture)
        app.buttons["pro-close"].tap()
        XCTAssertTrue(app.buttons["pro-close"].waitForNonExistence(timeout: 5))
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
        let ledgerIntro = app.staticTexts["或者先完成一本账本"]
        scroll(app, above: ledgerIntro)
        XCTAssertTrue(ledgerIntro.exists)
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

    @MainActor private func dismissSignIn(_ app: XCUIApplication, title: XCUIElement) {
        title.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: -0.5))
            .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.99)))
    }

    @MainActor private func scroll(_ app: XCUIApplication, above element: XCUIElement) {
        let bar = app.buttons["paywall-buy"]
        for _ in 0..<12 where !(element.exists && element.isHittable && element.frame.maxY < bar.frame.minY) {
            app.collectionViews["paywall-content"].swipeUp()
        }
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
