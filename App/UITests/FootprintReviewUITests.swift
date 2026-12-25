import XCTest

final class FootprintReviewUITests: XCTestCase {
    private func launch(_ route: String) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-debug-open", route, "-developer.sandbox", "YES", "-onboarded", "YES", "-footprint.introShown", "YES",
                               "-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-account-signed-out", "-debug-no-continued-processing"]
        app.launch()
        return app
    }

    @MainActor func testReviewDayOpensMapWithPresets() {
        continueAfterFailure = false
        let app = launch("open-footprint-review")
        XCTAssertTrue(app.collectionViews["footprint-review"].waitForExistence(timeout: 20))
        app.buttons["footprint-review-more"].tap()
        app.buttons["Show All Days"].tap()
        let day = app.cells.matching(NSPredicate(format: "identifier BEGINSWITH 'footprint-review-day-'")).firstMatch
        XCTAssertTrue(day.waitForExistence(timeout: 15))
        day.tap()
        let kind = app.buttons["footprint-day-kind-type"]
        XCTAssertTrue(kind.waitForExistence(timeout: 15))
        keep(app, "map-day")
        kind.tap()
        for title in ["Regular Place", "Trip", "Passing Through", "Let Nyatabi Decide"] {
            XCTAssertTrue(app.buttons[title].waitForExistence(timeout: 5), title)
        }
        keep(app, "map-day-presets")
        app.buttons["Regular Place"].tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS 'Undo'")).firstMatch.waitForExistence(timeout: 5))
        keep(app, "map-day-corrected")
    }

    // Needs verification/footprint-classification/prepare-ui.py to place classification-test.gpx in the sandbox first.
    @MainActor func testImportShowsProgressAsksOnceAndSkipsDuplicates() throws {
        continueAfterFailure = false
        let app = launch("import-footprint:classification-test.gpx")
        XCTAssertTrue(app.collectionViews["footprint-settings"].waitForExistence(timeout: 20))
        let openMap = app.buttons["footprint-import-open-map"]
        XCTAssertTrue(openMap.waitForExistence(timeout: 60))
        keep(app, "import-result")
        let trip = app.buttons["footprint-import-trip"]
        if trip.exists {
            trip.tap()
            XCTAssertFalse(trip.waitForExistence(timeout: 2))
        }
        app.buttons["footprint-import-close"].tap()
        app.terminate()
        app.launch()
        XCTAssertTrue(openMap.waitForExistence(timeout: 60))
        XCTAssertFalse(trip.exists)
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'duplicates skipped'")).firstMatch.exists)
        keep(app, "import-duplicate")
    }

    @MainActor private func keep(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
