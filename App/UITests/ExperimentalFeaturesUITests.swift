import XCTest

final class ExperimentalFeaturesUITests: XCTestCase {
    @MainActor func testWatchExperimentTogglePersistsAndShowsPhoneFallback() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-debug-seed", "-onboarded", "YES", "-AppleLanguages", "(zh-Hans)", "-debug-open", "open-agent-settings"]
        app.launch()
        let entry = app.buttons["settings-experiments"]
        XCTAssertTrue(entry.waitForExistence(timeout: 15))
        entry.tap()
        let toggle = app.switches["experiment-watch-footprints"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        func tapToggle() {
            if toggle.switches.firstMatch.exists { toggle.switches.firstMatch.tap() }
            else { toggle.tap() }
        }
        if toggle.value as? String == "1" { tapToggle() }
        XCTAssertEqual(toggle.value as? String, "0")
        tapToggle()
        XCTAssertEqual(toggle.value as? String, "1")
        let source = app.descendants(matching: .any)["experiment-location-source"].firstMatch
        XCTAssertTrue(source.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(source.label.contains("iPhone") || source.value as? String == "iPhone", app.debugDescription)
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "watch-experiment-enabled"
        screenshot.lifetime = .keepAlways
        add(screenshot)
        app.terminate()
        app.launch()
        XCTAssertTrue(entry.waitForExistence(timeout: 15))
        entry.tap()
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        XCTAssertEqual(toggle.value as? String, "1")
        tapToggle()
        XCTAssertEqual(toggle.value as? String, "0")
        XCTAssertFalse(source.exists)
    }
}
