import XCTest

final class DiagnosticsUITests: XCTestCase {
    @MainActor func testExportAndClearDiagnostics() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SIMULATOR_DEVICE_NAME"]?.hasPrefix("Nyatabi Diagnostics QA") == true)
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-debug-fresh", "-debug-seed", "-onboarded", "YES", "-account-signed-out", "-relayBaseURL", "http://127.0.0.1:9", "-debug-open", "open-agent-settings", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        let entry = app.buttons["settings-diagnostics"]
        for _ in 0..<6 where !entry.isHittable { app.swipeUp() }
        XCTAssertTrue(entry.waitForExistence(timeout: 10))
        entry.tap()
        let export = app.buttons["diagnostics-export"]
        XCTAssertTrue(export.waitForExistence(timeout: 5))
        let capture = XCTAttachment(screenshot: app.screenshot())
        capture.name = "diagnostics-settings"
        capture.lifetime = .keepAlways
        add(capture)
        export.tap()
        XCTAssertTrue(app.otherElements["ActivityListView"].waitForExistence(timeout: 10), app.debugDescription)
        app.swipeDown()
        if app.buttons["Close"].exists { app.buttons["Close"].tap() }
        let clear = app.buttons["diagnostics-clear"]
        for _ in 0..<4 where !clear.isHittable { app.swipeUp() }
        XCTAssertTrue(clear.isHittable)
        clear.tap()
        let confirm = app.alerts.buttons["Clear"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        confirm.tap()
        XCTAssertTrue(app.staticTexts["Diagnostics cleared."].waitForExistence(timeout: 5))
    }

    @MainActor func testDiagnosticsWithAccessibilityText() throws {
        continueAfterFailure = false
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SIMULATOR_DEVICE_NAME"]?.hasPrefix("Nyatabi Diagnostics QA") == true)
        let app = XCUIApplication()
        app.launchArguments = ["-debug-seed", "-onboarded", "YES", "-account-signed-out", "-relayBaseURL", "http://127.0.0.1:9", "-debug-open", "open-agent-settings", "-AppleLanguages", "(en)", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        app.launch()
        let entry = app.buttons["settings-diagnostics"]
        for _ in 0..<12 where !entry.isHittable { app.swipeUp() }
        XCTAssertTrue(entry.isHittable)
        entry.tap()
        let export = app.buttons["diagnostics-export"]
        for _ in 0..<8 where !export.isHittable { app.swipeUp() }
        XCTAssertTrue(export.isHittable)
        XCTAssertGreaterThanOrEqual(export.frame.height, 44)
        let capture = XCTAttachment(screenshot: app.screenshot())
        capture.name = "diagnostics-accessibility"
        capture.lifetime = .keepAlways
        add(capture)
    }
}
