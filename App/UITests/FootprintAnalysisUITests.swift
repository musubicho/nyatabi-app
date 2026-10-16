import XCTest

final class FootprintAnalysisUITests: XCTestCase {
    @MainActor func testNavigationSelectionClearsAfterReturningAndSurvivesCancelledBack() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-debug-open", "open-footprint-settings", "-developer.sandbox", "YES", "-onboarded", "YES",
                               "-footprint.introShown", "YES", "-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-account-signed-out"]
        app.launch()
        XCTAssertTrue(app.collectionViews["footprint-settings"].waitForExistence(timeout: 20))
        let trips = app.buttons["footprint-trips-menu"]
        for _ in 0..<5 where !trips.isHittable { app.swipeUp() }
        XCTAssertTrue(trips.isHittable)
        let original = trips.value as? String ?? "Battery Saver"
        trips.tap()
        XCTAssertTrue(app.buttons["Fine"].waitForExistence(timeout: 5))
        keep(app, "recording-trip-menu")
        app.buttons["Fine"].tap()
        XCTAssertEqual(trips.value as? String, "Fine")
        trips.tap()
        app.buttons[original].tap()
        let everyday = app.buttons["footprint-everyday-menu"]
        let everydayValue = everyday.value as? String ?? "Off"
        everyday.tap()
        XCTAssertTrue(app.buttons["Off"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Battery Saver"].exists)
        XCTAssertTrue(app.buttons["Fine"].exists)
        keep(app, "recording-everyday-menu")
        app.buttons[everydayValue].tap()
        keep(app, "recording-menu-rows")
        let row = app.cells["footprint-reanalyze"]
        for _ in 0..<8 where !row.isHittable { app.swipeUp() }
        XCTAssertTrue(row.isHittable)
        row.tap()
        XCTAssertTrue(app.tables["footprint-analysis"].waitForExistence(timeout: 10))
        let notNow = app.alerts.buttons["Not Now"]
        if notNow.waitForExistence(timeout: 2) { notNow.tap() }
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.005, dy: 0.5))
        let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.5))
        start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.5)
        XCTAssertTrue(app.navigationBars["Reanalyze Footprints"].exists)
        keep(app, "analysis-cancelled-back")
        app.navigationBars["Reanalyze Footprints"].buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.collectionViews["footprint-settings"].waitForExistence(timeout: 5))
        XCTAssertFalse(row.isSelected)
        keep(app, "settings-return-selection-cleared")
        row.tap()
        XCTAssertTrue(app.tables["footprint-analysis"].waitForExistence(timeout: 5))
        if notNow.waitForExistence(timeout: 2) { notNow.tap() }
        let group = app.cells.containing(.staticText, identifier: "2025-01-01 · Everyday · Regular Activity").firstMatch
        XCTAssertTrue(group.waitForExistence(timeout: 10))
        group.tap()
        XCTAssertTrue(app.navigationBars["Correct Activity"].waitForExistence(timeout: 5))
        app.navigationBars["Correct Activity"].buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.tables["footprint-analysis"].waitForExistence(timeout: 5))
        XCTAssertFalse(group.isSelected)
    }

    @MainActor func testAmbiguousImportAsksOnceAndDuplicateImportKeepsItsContext() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-debug-open", "import-footprint:classification-test.gpx", "-developer.sandbox", "YES", "-onboarded", "YES",
                               "-footprint.introShown", "YES", "-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-account-signed-out"]
        app.launch()
        let choice = app.alerts.buttons["A Trip or Business Trip"]
        XCTAssertTrue(choice.waitForExistence(timeout: 20))
        keep(app, "import-ambiguous")
        choice.tap()
        let apply = app.buttons["footprint-analysis-apply"]
        XCTAssertTrue(apply.waitForExistence(timeout: 10))
        let enabled = NSPredicate(format: "enabled == true")
        expectation(for: enabled, evaluatedWith: apply)
        waitForExpectations(timeout: 10)
        apply.tap()
        XCTAssertTrue(app.staticTexts["Analysis applied"].waitForExistence(timeout: 10))
        keep(app, "import-classified")
        app.terminate()
        app.launch()
        XCTAssertTrue(app.alerts["Import finished"].waitForExistence(timeout: 20))
        XCTAssertFalse(app.alerts.buttons["A Trip or Business Trip"].exists)
        XCTAssertTrue(app.alerts.staticTexts.matching(NSPredicate(format: "label CONTAINS '17 duplicate points'")).firstMatch.exists)
        keep(app, "import-idempotent")
    }

    @MainActor func testPreviewCorrectionApplyAndReanalysis() throws {
        continueAfterFailure = false
        XCUIDevice.shared.appearance = .light
        let app = XCUIApplication()
        app.launchArguments = ["-debug-open", "open-footprint-analysis", "-developer.sandbox", "YES", "-onboarded", "YES",
                               "-footprint.introShown", "YES", "-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-account-signed-out"]
        app.launch()
        XCTAssertTrue(app.tables["footprint-analysis"].waitForExistence(timeout: 20))
        let notNow = app.alerts.buttons["Not Now"]
        if notNow.waitForExistence(timeout: 5) { notNow.tap() }
        let row = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Temporary Stay'")).firstMatch
        for _ in 0..<8 where !row.isHittable { app.swipeUp() }
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        keep(app, "analysis-preview")
        row.tap()
        XCTAssertTrue(app.navigationBars["Correct Activity"].waitForExistence(timeout: 5))
        keep(app, "correction-light")
        app.staticTexts["Activity Type"].tap()
        app.alerts.buttons["Trip"].tap()
        app.buttons["footprint-correction-save"].tap()
        XCTAssertTrue(app.tables["footprint-analysis"].waitForExistence(timeout: 5))
        let apply = app.buttons["footprint-analysis-apply"]
        XCTAssertTrue(apply.waitForExistence(timeout: 10))
        apply.tap()
        let applied = app.staticTexts["Analysis applied"]
        for _ in 0..<8 where !applied.isHittable { app.swipeDown() }
        XCTAssertTrue(applied.waitForExistence(timeout: 10))
        keep(app, "analysis-applied")
        app.cells["footprint-analysis-run"].tap()
        XCTAssertTrue(app.staticTexts["Classification changes on 0 days"].waitForExistence(timeout: 10))
        keep(app, "analysis-idempotent")
        app.terminate()
        XCUIDevice.shared.appearance = .dark
        defer { XCUIDevice.shared.appearance = .light }
        app.launch()
        XCTAssertTrue(app.tables["footprint-analysis"].waitForExistence(timeout: 20))
        if notNow.waitForExistence(timeout: 2) { notNow.tap() }
        for _ in 0..<8 where !row.isHittable { app.swipeUp() }
        row.tap()
        XCTAssertTrue(app.navigationBars["Correct Activity"].waitForExistence(timeout: 5))
        keep(app, "correction-requested-dark")
    }

    @MainActor private func keep(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
