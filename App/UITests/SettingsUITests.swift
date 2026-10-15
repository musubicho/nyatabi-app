import StoreKitTest
import XCTest

final class SettingsUITests: XCTestCase {
    @MainActor func testPreferencesAndNavigationSurviveReopeningSettings() {
        continueAfterFailure = false
        let app = launch()
        openSettings(app)
        let toggle = app.switches["ai-enabled"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        let previous = toggle.value as? String
        toggle.tap()
        XCTAssertNotEqual(toggle.value as? String, previous)
        let changed = toggle.value as? String

        let tripView = app.buttons["settings-trip-view"]
        scroll(app, to: tripView)
        tripView.tap()
        app.buttons["Overview"].tap()
        XCTAssertTrue(tripView.label.contains("Overview"))

        let widgets = app.buttons["settings-widgets"]
        scroll(app, to: widgets)
        widgets.tap()
        XCTAssertTrue(app.navigationBars["Widgets"].waitForExistence(timeout: 5))
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.005, dy: 0.5))
        let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5))
        start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.5)
        XCTAssertTrue(app.navigationBars["Widgets"].waitForExistence(timeout: 5), "Cancelling an interactive return must keep the child page open")
        app.navigationBars["Widgets"].buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 5))
        XCTAssertFalse(widgets.isSelected, "A completed return must clear the row selection")
        app.buttons["settings-close"].tap()
        XCTAssertTrue(app.buttons["home-profile"].waitForExistence(timeout: 5))

        openSettings(app)
        XCTAssertEqual(toggle.value as? String, changed)
        scroll(app, to: tripView)
        XCTAssertTrue(tripView.label.contains("Overview"))
        attach(app, "settings-preferences-persisted")
    }

    @MainActor func testSignInCancellationReturnsToSettingsAndCanReopen() {
        continueAfterFailure = false
        let app = launch()
        openSettings(app)
        let signIn = app.buttons["settings-login"]
        XCTAssertTrue(signIn.waitForExistence(timeout: 5))
        XCTAssertEqual(app.buttons.matching(identifier: "settings-login").count, 1)
        let hero = app.cells["settings-hero"]
        XCTAssertTrue(hero.buttons["settings-profile"].exists)
        XCTAssertTrue(hero.buttons["settings-pro"].exists)
        XCTAssertTrue(hero.buttons["ai-login"].exists)
        XCTAssertTrue(hero.buttons["settings-login"].exists)
        attach(app, "settings-hero-signed-out")
        for _ in 0..<2 {
            signIn.tap()
            XCTAssertTrue(app.staticTexts["login-title"].waitForExistence(timeout: 5))
            app.buttons["login-close"].tap()
            XCTAssertTrue(app.staticTexts["login-title"].waitForNonExistence(timeout: 5))
            XCTAssertTrue(signIn.isHittable)
        }
    }

    @MainActor func testLargeTextKeepsSettingsAndNavigationReachable() {
        continueAfterFailure = false
        let app = launch(extra: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])
        openSettings(app)
        XCTAssertTrue(app.buttons["settings-profile"].waitForExistence(timeout: 5))
        XCTAssertLessThan(app.buttons["settings-pro"].frame.minY, app.buttons["ai-login"].frame.minY, "Large text must stack the summary columns")
        attach(app, "settings-large-text-profile")
        let experiments = app.buttons["settings-experiments"]
        scroll(app, to: experiments)
        experiments.tap()
        XCTAssertTrue(app.navigationBars["Experimental Features"].waitForExistence(timeout: 5))
        app.navigationBars["Experimental Features"].buttons.element(boundBy: 0).tap()
        let licenses = app.buttons["settings-licenses"]
        scroll(app, to: licenses)
        XCTAssertTrue(licenses.isHittable)
        XCTAssertTrue(app.buttons["settings-close"].isHittable)
        attach(app, "settings-large-text-bottom")
    }

    @MainActor func testOfflineAccountShowsRetryAndKeepsMemoriesAvailable() {
        continueAfterFailure = false
        let app = launch(account: ["-account-session", "settings-offline-session", "-account-provider", "apple"])
        openSettings(app)
        XCTAssertTrue(app.buttons["settings-profile"].label.contains("Signed in with Apple"))
        XCTAssertFalse(app.buttons["ai-source"].exists)
        let retry = app.buttons["billing-retry"]
        scroll(app, to: retry)
        XCTAssertTrue(app.staticTexts["billing-refresh-error"].exists)
        retry.tap()
        let memories = app.buttons["Saved Memories"]
        scroll(app, to: memories)
        XCTAssertTrue(memories.isEnabled)
        attach(app, "settings-offline-account")
    }

    @MainActor func testDisconnectedLobeHubAccountOffersReconnect() {
        continueAfterFailure = false
        let app = launch(account: ["-account-session", "settings-offline-session", "-account-provider", "lobehub"])
        openSettings(app)
        XCTAssertTrue(app.buttons["settings-profile"].label.contains("Signed in with LobeHub"))
        XCTAssertFalse(app.buttons["ai-source"].exists)
        let reconnect = app.buttons["lobehub-reconnect"]
        scroll(app, to: reconnect)
        XCTAssertTrue(reconnect.label.contains("Not connected"))
        attach(app, "settings-lobehub-reconnect")
    }

    @MainActor func testLocalProKeepsItsEntitlementWithoutSigningIn() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SIMULATOR_DEVICE_NAME"]?.hasPrefix("Nyatabi Settings QA") == true)
        continueAfterFailure = false
        let store = try SKTestSession(configurationFileNamed: "Nyatabi")
        store.disableDialogs = true
        store.clearTransactions()
        defer { store.clearTransactions() }
        let app = launch()
        openSettings(app)
        let pro = app.buttons["settings-pro"]
        XCTAssertTrue(pro.label.contains("Free"))
        try await store.buyProduct(identifier: "dev.innei.musubicho.pro.local")
        let unlocked = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS %@", "One-time Pro"), object: pro)
        let result = await XCTWaiter.fulfillment(of: [unlocked], timeout: 15)
        XCTAssertEqual(result, .completed)
        XCTAssertTrue(app.buttons["ai-login"].label.contains("Not signed in"))
        app.buttons["settings-login"].tap()
        XCTAssertTrue(app.staticTexts["login-title"].waitForExistence(timeout: 5))
        app.buttons["login-close"].tap()
        XCTAssertTrue(app.staticTexts["login-title"].waitForNonExistence(timeout: 5))
        XCTAssertTrue(pro.label.contains("One-time Pro"))
        attach(app, "settings-local-pro-signed-out")
    }

    @MainActor func testLocalizedHeroKeepsItsActionsTogether() {
        continueAfterFailure = false
        for language in ["zh-Hans", "ja"] {
            let app = launch(language: language)
            openSettings(app)
            let hero = app.cells["settings-hero"]
            let pro = hero.buttons["settings-pro"]
            let cloud = hero.buttons["ai-login"]
            let signIn = hero.buttons["settings-login"]
            XCTAssertTrue(pro.isHittable && cloud.isHittable && signIn.isHittable)
            XCTAssertEqual(pro.frame.minY, cloud.frame.minY, accuracy: 1)
            XCTAssertLessThan(pro.frame.maxX, cloud.frame.minX)
            XCTAssertLessThan(cloud.frame.maxY, signIn.frame.minY)
            attach(app, "settings-hero-\(language)")
            app.terminate()
        }
    }

    @MainActor private func launch(account: [String] = ["-account-signed-out"], language: String = "en", extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-debug-fresh", "-onboarded", "YES", "-relayBaseURL", "http://127.0.0.1:9",
                               "-AppleLanguages", "(\(language))", "-AppleLocale", "en_US"] + account + extra
        app.launch()
        return app
    }

    @MainActor private func openSettings(_ app: XCUIApplication) {
        let profile = app.buttons["home-profile"]
        XCTAssertTrue(profile.waitForExistence(timeout: 15))
        profile.tap()
        XCTAssertTrue(app.collectionViews["settings-content"].waitForExistence(timeout: 5))
    }

    @MainActor private func scroll(_ app: XCUIApplication, to element: XCUIElement) {
        for _ in 0..<12 where !element.isHittable { app.collectionViews["settings-content"].swipeUp() }
        XCTAssertTrue(element.isHittable)
    }

    @MainActor private func attach(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
