import XCTest

final class ComposerRichTextUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    @MainActor private func screenshot(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @MainActor func testFullScreenFormatBarSendsAFormattedMessage() {
        let app = XCUIApplication(bundleIdentifier: "dev.innei.musubicho")
        app.launchArguments = ["-debug-open", "open-chat-regression", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        let input = app.textViews["composer.input"]
        XCTAssertTrue(input.waitForExistence(timeout: 20), app.debugDescription)
        input.tap()
        input.typeText("Osaka ")

        let grabber = app.descendants(matching: .any)["composer.grabber"]
        XCTAssertTrue(grabber.waitForExistence(timeout: 5), app.debugDescription)
        let bold = app.buttons["composer.format.bold"]
        XCTAssertFalse(bold.isHittable)
        grabber.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .press(forDuration: 0.1, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.15)))
        XCTAssertTrue(bold.waitForExistence(timeout: 5))
        XCTAssertTrue(bold.isHittable, app.debugDescription)

        bold.tap()
        input.typeText("budget")
        bold.tap()
        input.typeText(" 30k\n")
        app.buttons["composer.format.numberedList"].tap()
        input.typeText("Kuromon")
        screenshot(app, "composer-full-screen")

        app.buttons["Send to Musubi"].tap()
        let bubble = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Kuromon")).firstMatch
        XCTAssertTrue(bubble.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertFalse(bubble.label.contains("**"), bubble.label)
        XCTAssertTrue(bubble.label.contains("budget 30k"), bubble.label)
        XCTAssertFalse(bold.isHittable)
        screenshot(app, "formatted-bubble")
    }
}
