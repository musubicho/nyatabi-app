import XCTest

final class ReleaseSafetyUITests: XCTestCase {
    @MainActor func testOldDevelopmentPreferencesDoNotExposeDeveloperOrSandboxControls() throws {
        #if DEBUG
        throw XCTSkip("Run this test with -configuration Release")
        #else
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-onboarded", "YES", "-AppleLanguages", "(en)",
                               "-developer.enabled", "YES", "-developer.sandbox", "YES", "-developer.syncResetPending", "YES",
                               "-relayBaseURL", "http://127.0.0.1:9", "-debug.aiSource", "local"]
        app.launch()
        let profile = app.buttons["home-profile"]
        XCTAssertTrue(profile.waitForExistence(timeout: 15))
        let brand = app.descendants(matching: .any)["brand-mark"].firstMatch
        for _ in 0..<5 { brand.tap() }
        XCTAssertFalse(app.switches["developer-mode"].waitForExistence(timeout: 2))
        XCTAssertTrue(profile.exists, "five taps must not leave Home in a non-TestFlight Release build")
        profile.tap()
        XCTAssertTrue(app.buttons["settings-privacy"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["settings-developer"].exists)
        XCTAssertTrue(app.buttons["ai-login"].exists, "the Release AI choice should be Cloud, even with an old forced Local preference")
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "release-settings-with-stale-development-preferences"
        screenshot.lifetime = .keepAlways
        add(screenshot)
        #endif
    }
}
