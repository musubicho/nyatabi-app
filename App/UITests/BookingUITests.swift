import XCTest

final class BookingUITests: XCTestCase {
    private let env = ProcessInfo.processInfo.environment
    private var relay: String { env["E2E_RELAY"] ?? "https://api.nyatabi.app" }
    private var session: [String] { env["E2E_SESSION"].map { ["-account-session", $0] } ?? [] }

    override func setUp() {
        continueAfterFailure = false
    }

    func testAPaidHotelScreenshotFillsTheStayAndPutsThePrepaymentUnderIt() {
        let app = sendScreenshot("booking-hotel.png")
        let plan = app.descendants(matching: .any)["booking-plan"]
        XCTAssertTrue(plan.label.contains("那霸住宿 → "), "the booking card does not fill 那霸住宿: \(plan.label)")
        let payment = app.descendants(matching: .any)["booking-payment"]
        XCTAssertTrue(payment.exists && payment.label.contains("预付"), "the booking card has no prepayment row")
        keep(app, "booking-card")

        accept(app, paid: true)
        let row = openJourney(app)
        let linked = app.descendants(matching: .any)["journey-linked-expense"].firstMatch
        XCTAssertTrue(linked.waitForExistence(timeout: 10), "Journey shows no prepayment under the stay")
        XCTAssertTrue(row.frame.minY < linked.frame.minY, "the prepayment is not under the stay in Journey")
        keep(app, "journey-booked")
    }

    func testAPayAtTheHotelScreenshotOnlyFillsTheStayAndLeavesNoReceipt() {
        let app = sendScreenshot("booking-hotel-unpaid.png")
        let plan = app.descendants(matching: .any)["booking-plan"]
        XCTAssertTrue(plan.label.contains("那霸住宿 → "), "the booking card does not fill 那霸住宿: \(plan.label)")
        XCTAssertFalse(app.descendants(matching: .any)["booking-payment"].exists, "a pay-at-the-hotel booking got a prepayment row")
        keep(app, "booking-card-unpaid")

        accept(app, paid: false)
        _ = openJourney(app)
        XCTAssertFalse(app.descendants(matching: .any)["journey-linked-expense"].exists, "an unpaid booking recorded an expense")
        let receipt = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH '小票 · '")).firstMatch
        XCTAssertFalse(receipt.exists, "a screenshot sent in the chat was listed as a receipt: 「\(receipt.label)」")
        keep(app, "journey-booked-unpaid")
    }

    private func sendScreenshot(_ file: String) -> XCUIApplication {
        let name = "QA预订\(Int.random(in: 1000...9999))"
        let app = XCUIApplication()
        app.launchArguments = ["-debug-fresh", "-onboarded", "YES", "-relayBaseURL", relay, "-debug-open", "seed-booking-trip:\(name)"] + session
        app.launch()
        XCTAssertTrue(journeyPlan(app, "那霸住宿").waitForExistence(timeout: 20), "the trip with 那霸住宿 was not created")

        app.terminate()
        let fixture = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../Packages/Harness/evals/fixtures/\(file)").standardized
        app.launchEnvironment["E2E_RECEIPT_FILE"] = fixture.path
        app.launchArguments = ["-onboarded", "YES", "-relayBaseURL", relay, "-debug-open", "open-ledger-chat:\(name)", "-debug-stage-photo"] + session
        app.launch()
        let input = app.textViews.firstMatch
        XCTAssertTrue(input.waitForExistence(timeout: 25), "the chat did not open")
        input.tap()
        input.typeText("订好了")
        app.buttons["发送给饭团"].tap()
        XCTAssertTrue(app.buttons["booking-accept"].waitForExistence(timeout: 180), "no booking card for \(file)")
        XCTAssertTrue(app.buttons["停止生成"].waitForNonExistence(timeout: 180), "the reply never finished")
        return app
    }

    private func accept(_ app: XCUIApplication, paid: Bool) {
        let confirm = app.buttons["booking-accept"]
        let chat = app.collectionViews.firstMatch
        if app.keyboards.firstMatch.exists {
            chat.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3))
                .press(forDuration: 0.1, thenDragTo: chat.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.99)))
        }
        for _ in 0..<8 where !confirm.isHittable {
            let start = chat.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            start.press(forDuration: 0.1, thenDragTo: start.withOffset(CGVector(dx: 0, dy: confirm.frame.midY < app.frame.midY ? 200 : -200)))
        }
        let hittable = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hittable == true"), object: confirm)
        XCTAssertEqual(XCTWaiter.wait(for: [hittable], timeout: 10), .completed, "the booking card's 确认 is not on screen")
        confirm.tap()
        let accepted = app.descendants(matching: .any)["booking-accepted"]
        XCTAssertTrue(accepted.waitForExistence(timeout: 20), "the booking was not accepted")
        XCTAssertEqual(accepted.label.contains("已记"), paid, "accepted as \(accepted.label)")
        keep(app, "booking-accepted")
    }

    private func openJourney(_ app: XCUIApplication) -> XCUIElement {
        app.buttons["booking-open"].tap()
        let row = app.descendants(matching: .any).matching(identifier: "journey-plan")
            .matching(NSPredicate(format: "label CONTAINS '入住' AND label CONTAINS '订单'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 20), "Journey does not show the stay as booked")
        XCTAssertFalse(journeyPlan(app, "那霸住宿").exists, "Journey still shows the unbooked 那霸住宿")
        return row
    }

    private func journeyPlan(_ app: XCUIApplication, _ title: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: "journey-plan").matching(NSPredicate(format: "label CONTAINS %@", title)).firstMatch
    }

    private func keep(_ app: XCUIApplication, _ name: String) {
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = name
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }
}
