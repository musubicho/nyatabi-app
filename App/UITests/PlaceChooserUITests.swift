import XCTest

final class PlaceChooserUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    @MainActor func testPinModeHandsTheNamedSpotBackToThePlanForm() {
        let app = XCUIApplication()
        app.launchArguments = ["-debug-open", "open-journey-map", "-developer.sandbox", "YES",
                               "-onboarded", "YES", "-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-account-signed-out"]
        app.launch()
        let mini = app.buttons["journey-mini-open-2026-10-13"]
        XCTAssertTrue(mini.waitForExistence(timeout: 20))
        mini.tap()
        app.buttons["journey-map-date-2026-10-14"].tap()

        let panel = app.otherElements["journey-map-panel"].firstMatch
        let addLocation = app.buttons["Add location"].firstMatch
        for _ in 0..<4 where !addLocation.isHittable { panel.swipeUp() }
        XCTAssertTrue(addLocation.isHittable)
        addLocation.tap()

        let placeRow = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Place'")).firstMatch
        XCTAssertTrue(placeRow.waitForExistence(timeout: 10))
        placeRow.tap()

        XCTAssertTrue(app.textFields["place-search"].waitForExistence(timeout: 10))
        let pinMode = app.buttons["place-pin-mode"]
        XCTAssertTrue(pinMode.waitForExistence(timeout: 30))
        pinMode.tap()

        let name = app.textFields["place-pin-name"]
        XCTAssertTrue(name.waitForExistence(timeout: 10))
        name.tap()
        let current = (name.value as? String) ?? ""
        name.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: current.count) + "Pinned Test Spot")
        app.buttons["place-use"].tap()

        XCTAssertTrue(app.buttons["Place, Pinned Test Spot"].waitForExistence(timeout: 10))
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "place-chooser-pinned"
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
