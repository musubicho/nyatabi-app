import XCTest

final class JourneyMapUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    @MainActor private func launch(route: String = "open-journey-map", extraArguments: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-debug-open", route, "-developer.sandbox", "YES",
                               "-onboarded", "YES", "-footprint.introShown", "YES", "-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-account-signed-out"]
        app.launchArguments += extraArguments
        app.launch()
        if route.hasPrefix("open-journey-map") { XCTAssertTrue(app.buttons["journey-day-map-2026-10-13"].waitForExistence(timeout: 20)) }
        return app
    }

    @MainActor func testDayMapDateLayersAndReturn() {
        let app = launch()
        let mini = app.buttons["journey-mini-open-2026-10-13"]
        XCTAssertTrue(mini.waitForExistence(timeout: 10))
        let position = mini.frame.minY
        keep(app, "journey-mini")
        mini.tap()
        let date = app.buttons["journey-map-date-2026-10-13"]
        XCTAssertTrue(date.waitForExistence(timeout: 10))
        XCTAssertTrue(date.isSelected)
        keep(app, "journey-full")
        app.buttons["journey-map-date-2026-10-14"].tap()
        XCTAssertTrue(app.buttons["journey-map-date-2026-10-14"].isSelected)
        app.buttons["journey-map-layers"].tap()
        app.buttons["Want to Go"].tap()
        let panel = app.otherElements["journey-map-panel"].firstMatch
        panel.swipeUp()
        let idea = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Want to visit'")).firstMatch
        for _ in 0..<5 where !idea.isHittable { panel.swipeUp() }
        XCTAssertTrue(idea.waitForExistence(timeout: 5))
        keep(app, "journey-ideas")
        closeMap(app)
        XCTAssertTrue(mini.waitForExistence(timeout: 10))
        XCTAssertEqual(mini.frame.minY, position, accuracy: 3)
    }

    @MainActor func testSelectionAndEditingUseTheSavedPlan() {
        let app = launch()
        app.buttons["journey-mini-open-2026-10-13"].tap()
        let pin = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'journey-pin-' AND label CONTAINS 'Bise Lunch'")).firstMatch
        XCTAssertTrue(pin.waitForExistence(timeout: 15))
        pin.tap()
        let choice = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'journey-choice-' AND label CONTAINS 'Bise Lunch'")).firstMatch
        if choice.waitForExistence(timeout: 3) { choice.tap() }
        XCTAssertTrue(app.buttons["Edit"].waitForExistence(timeout: 10))
        keep(app, "journey-selected")
        app.buttons["Edit"].tap()
        let field = app.textFields.matching(NSPredicate(format: "value == 'Bise Lunch'")).firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: "Bise Lunch".count) + "Bise Lunch Updated")
        app.navigationBars.buttons["Done"].firstMatch.tap()
        let updated = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'journey-event-' AND label CONTAINS 'Bise Lunch Updated'")).firstMatch
        XCTAssertTrue(updated.waitForExistence(timeout: 10))
        keep(app, "journey-edited")
        closeMap(app)
        let title = app.staticTexts["Bise Lunch Updated"]
        for _ in 0..<4 where !title.isHittable { app.swipeUp() }
        XCTAssertTrue(title.exists)
    }

    @MainActor func testDailyMapPreferenceSurvivesRelaunchAndKeepsDateEntry() {
        let app = launch()
        XCTAssertTrue(app.buttons["journey-mini-open-2026-10-13"].exists)
        app.buttons["journey-layers"].tap()
        app.buttons.matching(NSPredicate(format: "label == %@ AND identifier != %@", "Custom", "journey-layers")).firstMatch.tap()
        app.buttons["Daily Maps"].tap()
        XCTAssertFalse(app.buttons["journey-mini-open-2026-10-13"].exists)
        XCTAssertTrue(app.buttons["journey-day-map-2026-10-13"].exists)
        app.terminate()
        app.launchArguments += ["-debug.reuseFixture", "YES"]
        app.launch()
        XCTAssertTrue(app.buttons["journey-day-map-2026-10-13"].waitForExistence(timeout: 15))
        XCTAssertFalse(app.buttons["journey-mini-open-2026-10-13"].exists)
        app.buttons["journey-day-map-2026-10-13"].tap()
        XCTAssertTrue(app.buttons["journey-map-date-2026-10-13"].waitForExistence(timeout: 10))
        closeMap(app)
        app.buttons["journey-layers"].tap()
        app.buttons.matching(NSPredicate(format: "label == %@ AND identifier != %@", "Custom", "journey-layers")).firstMatch.tap()
        app.buttons["Daily Maps"].tap()
        XCTAssertTrue(app.buttons["journey-mini-open-2026-10-13"].waitForExistence(timeout: 10))
        keep(app, "journey-maps-restored")
    }

    @MainActor func testOverviewAndCrossDayArrival() {
        let app = launch()
        app.buttons["journey-mini-open-2026-10-13"].tap()
        for day in [14, 15] { app.buttons["journey-map-date-2026-10-\(day)"].tap() }
        let arrival = app.buttons["journey-map-date-2026-10-16"]
        XCTAssertTrue(arrival.isHittable)
        arrival.tap()
        let pin = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'journey-pin-' AND label CONTAINS 'Arrival'")).firstMatch
        XCTAssertTrue(pin.waitForExistence(timeout: 10))
        pin.tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Arrival'")).firstMatch.waitForExistence(timeout: 10))
        keep(app, "journey-arrival")
        let overview = app.buttons["journey-map-date-overview"]
        for day in [15, 14, 13, 12] { app.buttons["journey-map-date-2026-10-\(day)"].tap() }
        overview.tap()
        XCTAssertTrue(app.staticTexts["Whole trip"].waitForExistence(timeout: 10))
        keep(app, "journey-overview")
        closeMap(app)
    }

    @MainActor func testViewInJourneyRevealsSelectedArrival() {
        let app = launch()
        app.buttons["journey-mini-open-2026-10-13"].tap()
        for day in [14, 15, 16] { app.buttons["journey-map-date-2026-10-\(day)"].tap() }
        let pin = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'journey-pin-' AND label CONTAINS 'Arrival'")).firstMatch
        XCTAssertTrue(pin.waitForExistence(timeout: 10))
        pin.tap()
        let more = app.buttons["More actions"].firstMatch
        let panel = app.otherElements["journey-map-panel"].firstMatch
        if !more.isHittable { panel.swipeUp() }
        XCTAssertTrue(more.waitForExistence(timeout: 10))
        more.tap()
        let reveal = app.buttons["View in Journey"].firstMatch
        XCTAssertTrue(reveal.waitForExistence(timeout: 5))
        reveal.tap()
        XCTAssertTrue(app.staticTexts["Night train"].firstMatch.waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Night train"].firstMatch.isHittable)
        XCTAssertFalse(app.buttons["journey-mini-open-2026-10-13"].isHittable)
        keep(app, "journey-revealed-arrival")
    }

    @MainActor func testAccessibilityTextKeepsListAndCloseReachable() {
        let app = launch(extraArguments: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])
        app.buttons["journey-day-map-2026-10-13"].tap()
        let done = app.buttons["journey-map-done"]
        XCTAssertTrue(done.waitForExistence(timeout: 10))
        XCTAssertTrue(done.isHittable)
        let event = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'journey-event-' AND label CONTAINS 'Churaumi Aquarium'")).firstMatch
        XCTAssertTrue(event.waitForExistence(timeout: 10))
        XCTAssertTrue(event.isHittable)
        keep(app, "journey-accessibility-text")
        done.tap()
        XCTAssertTrue(app.buttons["journey-day-map-2026-10-13"].waitForExistence(timeout: 10))
    }

    @MainActor private func closeMap(_ app: XCUIApplication) {
        let close = app.buttons["journey-map-done"]
        if close.exists, close.isHittable { close.tap() } else { app.buttons["BackButton"].firstMatch.tap() }
    }

    @MainActor private func keep(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @MainActor func testScheduleIdeaWithoutInventingTime() {
        let app = launch()
        app.buttons["journey-mini-open-2026-10-13"].tap()
        app.buttons["journey-map-date-2026-10-14"].tap()
        app.buttons["journey-map-layers"].tap()
        app.buttons["Want to Go"].tap()
        let panel = app.otherElements["journey-map-panel"].firstMatch
        let idea = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Want to visit'")).firstMatch
        for _ in 0..<6 where !idea.isHittable { panel.swipeUp() }
        XCTAssertTrue(idea.isHittable)
        idea.tap()
        let schedule = app.buttons["Add to Day 3"]
        for _ in 0..<4 where !schedule.isHittable { panel.swipeUp() }
        XCTAssertTrue(schedule.isHittable)
        schedule.tap()
        closeMap(app)
        app.buttons["journey-day-map-2026-10-13"].tap()
        app.buttons["journey-map-date-2026-10-14"].tap()
        let saved = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'journey-event-' AND label CONTAINS 'Want to visit'")).firstMatch
        for _ in 0..<6 where !saved.isHittable { app.otherElements["journey-map-panel"].firstMatch.swipeUp() }
        XCTAssertTrue(saved.isHittable)
        XCTAssertTrue(saved.label.contains("Time not set"))
        keep(app, "journey-idea-scheduled")
    }

    @MainActor func testLinkedPrepaidExpenseOpensItsTripDate() {
        let app = launch()
        app.buttons["journey-mini-open-2026-10-13"].tap()
        let pin = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'journey-pin-' AND label CONTAINS 'Churaumi Aquarium'")).firstMatch
        XCTAssertTrue(pin.waitForExistence(timeout: 10))
        pin.tap()
        let choice = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'journey-choice-' AND label CONTAINS 'Churaumi Aquarium'")).firstMatch
        if choice.waitForExistence(timeout: 3) { choice.tap() }
        let tickets = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Aquarium tickets'")).firstMatch
        for _ in 0..<4 where !tickets.isHittable { app.otherElements["journey-map-panel"].firstMatch.swipeUp() }
        XCTAssertTrue(tickets.isHittable)
        tickets.tap()
        XCTAssertTrue(app.navigationBars["Expense Details"].waitForExistence(timeout: 10))
        let map = app.buttons["Show on Map"]
        for _ in 0..<5 where !map.isHittable { app.swipeUp() }
        XCTAssertTrue(map.isHittable)
        map.tap()
        let dates = app.buttons.matching(identifier: "journey-map-date-2026-10-13")
        XCTAssertTrue(dates.firstMatch.waitForExistence(timeout: 10))
        // The original map is still behind the expense detail's navigation stack.
        let date = dates.element(boundBy: dates.count - 1)
        XCTAssertTrue(date.isSelected)
        let panels = app.otherElements.matching(identifier: "journey-map-panel")
        let detail = panels.element(boundBy: panels.count - 1).buttons["Expense Details"]
        XCTAssertTrue(detail.waitForExistence(timeout: 10))
        XCTAssertTrue(detail.isHittable)
        keep(app, "journey-prepaid-expense")
    }

    @MainActor func testCancelPlanEditPreservesOriginal() {
        let app = launch()
        app.buttons["journey-mini-open-2026-10-13"].tap()
        let pin = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'journey-pin-' AND label CONTAINS 'Bise Lunch'")).firstMatch
        XCTAssertTrue(pin.waitForExistence(timeout: 10))
        pin.tap()
        let choice = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'journey-choice-' AND label CONTAINS 'Bise Lunch'")).firstMatch
        if choice.waitForExistence(timeout: 3) { choice.tap() }
        app.buttons["Edit"].tap()
        let field = app.textFields.matching(NSPredicate(format: "value == 'Bise Lunch'")).firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        field.typeText(" DO NOT SAVE")
        app.navigationBars.buttons["Cancel"].firstMatch.tap()
        let original = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'journey-event-' AND label CONTAINS 'Bise Lunch'")).firstMatch
        XCTAssertTrue(original.waitForExistence(timeout: 10))
        XCTAssertFalse(original.label.contains("DO NOT SAVE"))
        keep(app, "journey-edit-canceled")
    }

    @MainActor func testDailyLedgerStillUsesExpenseMap() {
        let app = launch(route: "open-daily-map-qa")
        XCTAssertTrue(app.navigationBars["Daily Map QA"].waitForExistence(timeout: 15))
        app.buttons["Map"].tap()
        XCTAssertTrue(app.navigationBars["Expense Map"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["journey-map-layers"].exists)
        keep(app, "daily-expense-map")
    }

    @MainActor func testProposalMapCachedModesRemainUsable() {
        let app = launch(route: "open-proposal-map-qa")
        let leg = app.otherElements["plan-route-leg-0-1"].firstMatch
        XCTAssertTrue(leg.waitForExistence(timeout: 15))
        XCTAssertTrue(app.buttons["15 min"].exists)
        leg.tap()
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Car'")).firstMatch.tap()
        XCTAssertTrue(app.buttons["4 min"].waitForExistence(timeout: 5))
        keep(app, "proposal-cached-mode")
    }

    @MainActor func testCachedJourneyModeSurvivesMapReopen() {
        let app = launch(route: "open-journey-map-cache")
        app.buttons["journey-mini-open-2026-10-13"].tap()
        let panel = app.otherElements["journey-map-panel"].firstMatch
        XCTAssertTrue(panel.waitForExistence(timeout: 10))
        let leg = panel.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'journey-leg-'")).firstMatch
        for _ in 0..<4 where !leg.isHittable { panel.swipeUp() }
        XCTAssertTrue(leg.waitForExistence(timeout: 10))
        let legID = leg.identifier
        leg.tap()
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Car'")).firstMatch.tap()
        XCTAssertTrue(leg.label.contains("4"))
        closeMap(app)
        app.buttons["journey-mini-open-2026-10-13"].tap()
        let reopenedPanel = app.otherElements["journey-map-panel"].firstMatch
        XCTAssertTrue(reopenedPanel.waitForExistence(timeout: 10))
        let reopened = app.buttons[legID]
        for _ in 0..<4 where !reopened.isHittable { reopenedPanel.swipeUp() }
        XCTAssertTrue(reopened.waitForExistence(timeout: 10))
        XCTAssertTrue(reopened.label.contains("4"))
        keep(app, "journey-cached-mode")
    }
}
