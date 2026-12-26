import XCTest

final class ChatScrollUITests: XCTestCase {
    @MainActor func testShortReplyCompletion() { check("short-reply") }
    @MainActor func testLongReplyCompletion() { check("long-reply") }
    @MainActor func testLongReplyCompletionWithUsage() { check("long-reply-usage") }
    @MainActor func testStreamingKeepsUserAtTop() { check("streaming-reply") }
    @MainActor func testStreamingFollowsWithoutJumping() { check("long-reply-growth") }
    @MainActor func testCardDismissal() { check("dismiss-card") }
    @MainActor func testCardConfirmation() { check("card") }
    @MainActor func testScrolledCardConfirmation() { check("scrolled-card") }
    @MainActor func testLongCardConfirmationKeepsTheCollapsedCardInView() { check("long-card") }

    @MainActor func testMemoryExpansionKeepsReadingPosition() {
        let app = XCUIApplication(bundleIdentifier: "dev.innei.musubicho")
        app.launchArguments = ["-debug-open", "open-chat-scroll:memory-card", "-onboarded", "YES"]
        app.launch()
        let probe = app.staticTexts["scroll-probe"]
        XCTAssertTrue(probe.waitForExistence(timeout: 15))
        XCTAssertTrue(wait(probe, "value == 'ready'"))
        let header = app.buttons["memory-card-toggle"]
        for _ in 0..<6 where !header.isHittable { app.collectionViews.firstMatch.swipeDown(velocity: .slow) }
        app.collectionViews.firstMatch.swipeUp(velocity: .slow)
        for _ in 0..<6 where !header.isHittable { app.collectionViews.firstMatch.swipeDown(velocity: .slow) }
        XCTAssertTrue(header.isHittable)
        for index in 0..<4 {
            app.buttons["Measure"].tap()
            if index < 2 { header.tap() } else { header.doubleTap() }
            XCTAssertTrue(wait(probe, "value BEGINSWITH 'done:'"))
            let parts = (probe.value as? String ?? "").split(separator: ":")
            XCTAssertEqual(parts.count, 5)
            guard parts.count == 5, let drift = Double(parts[1]), let frames = Int(parts[2]) else { return }
            print("MEMORY_SCROLL_QA \(parts.joined(separator: ":"))")
            XCTAssertGreaterThan(frames, 20)
            XCTAssertLessThanOrEqual(drift, 2, "Memory header moved during expansion/collapse")
        }
    }

    @MainActor private func check(_ scenario: String) {
        let app = XCUIApplication(bundleIdentifier: "dev.innei.musubicho")
        app.launchArguments = ["-debug-open", "open-chat-scroll:\(scenario)", "-onboarded", "YES"]
        app.launch()
        let probe = app.staticTexts["scroll-probe"]
        XCTAssertTrue(probe.waitForExistence(timeout: 15))
        XCTAssertTrue(wait(probe, "value == 'ready'"))
        let card = app.buttons[scenario == "dismiss-card" ? "proposal-dismiss" : "proposal-accept"]
        if scenario == "long-card" {
            XCTAssertTrue(app.staticTexts["Grocery item 1"].isHittable, "Show the start of the new card")
            let jump = app.buttons["chat-scroll-bottom"]
            XCTAssertTrue(jump.isHittable)
            if jump.isHittable { jump.tap() }
        }
        if scenario == "scrolled-card" || scenario == "long-card" {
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
        XCTAssertEqual(parts.count, 5)
        guard parts.count == 5, let drift = Double(parts[1]), let frames = Int(parts[2]), let gap = Double(parts[4]) else { return }
        print("SCROLL_QA \(scenario) \(parts.joined(separator: ":"))")
        XCTAssertGreaterThan(frames, 20, "Must sample the actual transition")
        if scenario == "long-reply-growth" {
            XCTAssertGreaterThan(gap, 90, "The viewport must follow all three new paragraphs")
            XCTAssertLessThan(drift, 25, "A single frame jumped by most of a paragraph")
        } else if scenario == "long-card" {
            XCTAssertLessThanOrEqual(drift, 0.2, "long-card: one frame carried \(drift) of the card's travel")
            XCTAssertLessThanOrEqual(gap, 0.05, "long-card: height and scroll position drifted \(gap) apart in progress")
        } else {
            XCTAssertLessThanOrEqual(drift, 2, "\(scenario): the reading anchor moved \(drift) pt")
        }
        if scenario == "long-card" {
            let recorded = app.buttons.containing(NSPredicate(format: "label BEGINSWITH 'Scroll QA Market'")).firstMatch
            XCTAssertTrue(recorded.exists && recorded.isHittable, "The collapsed card scrolled out of view")
        }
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
