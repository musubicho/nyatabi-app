import XCTest

final class SandboxUITests: XCTestCase {
    private let marker = "RealLedger\(Int.random(in: 1000...9999))"
    private let base = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-onboarded", "YES", "-account-signed-out", "-relayBaseURL", "http://127.0.0.1:9"]

    override func setUp() {
        continueAfterFailure = false
    }

    func testTheSandboxShowsSampleLedgersAndLeavesTheRealDatabaseAlone() {
        let app = XCUIApplication()
        app.launchArguments = ["-debug-fresh", "-debug-create-ledger", "-debug-open", "open-ledger-chat:\(marker)"] + base
        app.launch()
        XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout: 20), "the real ledger was not created")
        app.terminate()

        app.launchArguments = base + ["-developer.sandbox", "YES"]
        app.launch()
        XCTAssertTrue(app.staticTexts["日本旅行 2026.09"].waitForExistence(timeout: 20), "the sample ledgers are missing")
        XCTAssertFalse(app.staticTexts[marker].exists, "the real ledger leaked into the sandbox")
        let brand = app.descendants(matching: .any)["brand-mark"].firstMatch
        XCTAssertEqual(brand.value as? String, "Sample", "the Home wordmark has no Sample chip")
        keep(app, "sandbox-home")

        for _ in 0..<5 { brand.tap() }
        let source = app.buttons["ai-source"].firstMatch
        XCTAssertTrue(source.waitForExistence(timeout: 10), "the Developer page did not open")
        XCTAssertTrue(source.label.contains("Local") || (source.value as? String) == "Local", "the AI source is \(source.label)")
        source.tap()
        XCTAssertTrue(app.buttons["Local"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Cloud"].exists, "Cloud is offered with sample data")
        keep(app, "sandbox-ai-source")
        app.terminate()

        app.launchArguments = base
        app.launch()
        XCTAssertTrue(app.staticTexts[marker].waitForExistence(timeout: 20), "the real ledger is gone")
        XCTAssertFalse(app.staticTexts["日本旅行 2026.09"].exists, "sample ledgers appeared in the real database")
        XCTAssertNotEqual(app.descendants(matching: .any)["brand-mark"].firstMatch.value as? String, "Sample")
    }

    private func keep(_ app: XCUIApplication, _ name: String) {
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = name
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }
}
