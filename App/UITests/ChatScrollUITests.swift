import XCTest

final class ChatScrollUITests: XCTestCase {
    @MainActor func testShortReplyCompletion() { check("short-reply") }
    @MainActor func testLongReplyCompletion() { check("long-reply") }
    @MainActor func testLongReplyCompletionWithUsage() { check("long-reply-usage") }
    @MainActor func testStreamingKeepsUserAtTop() { check("streaming-reply") }
    @MainActor func testCardDismissal() { check("dismiss-card") }
    @MainActor func testCardConfirmation() { check("card") }
    @MainActor func testScrolledCardConfirmation() { check("scrolled-card") }

    @MainActor private func check(_ scenario: String) {
        let app = XCUIApplication(bundleIdentifier: "dev.innei.musubicho")
        app.launchArguments = ["-debug-open", "open-chat-scroll:\(scenario)", "-onboarded", "YES"]
        app.launch()
        let probe = app.staticTexts["scroll-probe"]
        XCTAssertTrue(probe.waitForExistence(timeout: 15))
        XCTAssertTrue(wait(probe, "value == 'ready'"))
        let card = app.buttons[scenario == "dismiss-card" ? "proposal-dismiss" : "proposal-accept"]
        if scenario == "scrolled-card" {
            for _ in 0..<6 where !card.isHittable { app.collectionViews.firstMatch.swipeDown(velocity: .slow) }
        }
        if scenario.contains("card") { XCTAssertTrue(card.isHittable) }
        if scenario == "short-reply" || scenario == "streaming-reply" {
            let user = app.staticTexts["Keep this message in place"]
            XCTAssertTrue(user.isHittable)
            XCTAssertEqual(user.frame.minY, app.navigationBars.firstMatch.frame.maxY + 6, accuracy: 16)
        }
        app.buttons["Measure"].tap()
        if scenario.contains("card") { card.tap() }
        XCTAssertTrue(wait(probe, "value BEGINSWITH 'done:'"))
        let parts = (probe.value as? String ?? "").split(separator: ":")
        XCTAssertEqual(parts.count, 4)
        guard parts.count == 4, let drift = Double(parts[1]), let frames = Int(parts[2]) else { return }
        print("SCROLL_QA \(scenario) \(parts.joined(separator: ":"))")
        XCTAssertGreaterThan(frames, 20, "Must sample the actual transition")
        XCTAssertLessThanOrEqual(drift, 2, "\(scenario): the reading anchor moved \(drift) pt")
        if scenario.contains("card") {
            XCTAssertFalse(card.exists, "The real confirmation must complete")
            XCTAssertGreaterThan(Int(parts[3]) ?? 0, 1, "Card height must pass through intermediate frames")
        }
        if scenario == "long-reply-usage" { XCTAssertTrue(app.buttons["usage-strip"].exists) }
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = scenario
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }

    private func wait(_ element: XCUIElement, _ format: String) -> Bool {
        XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: format), object: element)], timeout: 10) == .completed
    }
}
