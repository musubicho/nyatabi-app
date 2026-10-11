import UIKit
import XCTest

final class ComposerPlacesUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    @MainActor private func open() -> XCUIApplication {
        let app = XCUIApplication(bundleIdentifier: "dev.innei.musubicho")
        app.launchArguments = ["-debug-open", "open-chat-regression", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        XCTAssertTrue(app.textViews["composer.input"].waitForExistence(timeout: 20), app.debugDescription)
        return app
    }

    @MainActor private func paste(_ text: String, into app: XCUIApplication) {
        #if targetEnvironment(simulator)
        UIPasteboard.general.string = text
        #else
        // On a device the runner can only write the pasteboard while it is frontmost.
        XCUIApplication(bundleIdentifier: Bundle.main.bundleIdentifier!).activate()
        UIPasteboard.general.string = text
        XCTAssertEqual(UIPasteboard.general.string, text)
        app.activate()
        #endif
        let input = app.textViews["composer.input"]
        input.tap()
        input.press(forDuration: 1.2)
        let paste = app.menuItems["Paste"].firstMatch
        XCTAssertTrue(paste.waitForExistence(timeout: 5), app.debugDescription)
        paste.tap()
        let allow = app.buttons["Allow Paste"]
        if allow.waitForExistence(timeout: 2) { allow.tap() }
    }

    @MainActor private func screenshot(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @MainActor func testPastedPlacesPreserveTextAndSendOneMapCard() {
        let app = open()
        paste("Compare https://maps.apple.com/place?name=Tokyo%20Station&coordinate=35.6812,139.7671 and https://maps.apple.com/place?name=Ueno%20Park&coordinate=35.7148,139.7730 tomorrow.", into: app)
        XCTAssertTrue(app.buttons["composer.attachment.Tokyo Station"].waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(app.buttons["composer.attachment.Ueno Park"].exists)
        XCTAssertEqual(app.textViews["composer.input"].value as? String, "Compare and tomorrow.")
        screenshot(app, "composer-two-places")
        app.buttons["composer.attachment.Tokyo Station"].tap()
        XCTAssertTrue(app.staticTexts["Coordinates: 35.681200, 139.767100"].waitForExistence(timeout: 5))
        app.buttons["Close"].tap()
        XCTAssertTrue(app.staticTexts["Coordinates: 35.681200, 139.767100"].waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons["composer.attachment.Tokyo Station"].waitForExistence(timeout: 5))
        app.buttons["Send to Musubi"].tap()
        XCTAssertTrue(app.buttons["chat.place.0"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["chat.place.1"].exists)
        let map = app.maps.firstMatch
        XCTAssertTrue(map.otherElements.matching(NSPredicate(format: "label CONTAINS %@", "Tokyo Station")).firstMatch.waitForExistence(timeout: 10))
        XCTAssertTrue(map.otherElements.matching(NSPredicate(format: "label CONTAINS %@", "Ueno Park")).firstMatch.exists)
        XCTAssertFalse(app.buttons["composer.attachment.Tokyo Station"].exists)
        screenshot(app, "message-two-places")
        app.buttons["chat.place.1"].tap()
        XCTAssertTrue(app.staticTexts["Coordinates: 35.714800, 139.773000"].waitForExistence(timeout: 5))
        screenshot(app, "place-details")
        app.buttons["Close"].tap()
    }

    @MainActor func testMapPickerBatchCancelAndDone() {
        let app = open()
        paste("https://maps.apple.com/place?name=QA%20Tokyo%20anchor&coordinate=35.6812,139.7671", into: app)
        XCTAssertTrue(app.buttons["composer.attachment.QA Tokyo anchor"].waitForExistence(timeout: 10))
        app.buttons["Add Attachment"].tap()
        app.buttons["Choose Places"].tap()
        let name = app.textFields["place-pin-name"]
        XCTAssertTrue(name.waitForExistence(timeout: 10))
        name.tap()
        let current = (name.value as? String) ?? ""
        name.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: current.count) + "QA selected point")
        app.buttons["place-use"].tap()
        XCTAssertTrue(app.buttons["place-selected-0"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["place-done"].isEnabled)
        screenshot(app, "picker-selected-point")
        app.buttons["place-close"].tap()
        XCTAssertFalse(app.buttons["composer.attachment.QA selected point"].exists)
        XCTAssertTrue(app.buttons["composer.attachment.QA Tokyo anchor"].exists)
        app.buttons["Add Attachment"].tap()
        app.buttons["Choose Places"].tap()
        XCTAssertTrue(name.waitForExistence(timeout: 10))
        name.tap()
        let previous = (name.value as? String) ?? ""
        name.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: previous.count) + "QA selected point")
        app.buttons["place-use"].tap()
        app.maps.firstMatch.swipeLeft()
        name.tap()
        let second = (name.value as? String) ?? ""
        name.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: second.count) + "QA second point")
        app.buttons["place-use"].tap()
        XCTAssertTrue(app.buttons["place-selected-1"].waitForExistence(timeout: 5))
        screenshot(app, "picker-two-points")
        app.buttons["place-done"].tap()
        XCTAssertTrue(app.buttons["composer.attachment.QA selected point"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["composer.attachment.QA second point"].exists)
        app.buttons["Remove place QA selected point"].tap()
        XCTAssertFalse(app.buttons["composer.attachment.QA selected point"].exists)
        app.buttons["Remove place QA second point"].tap()
    }
}
