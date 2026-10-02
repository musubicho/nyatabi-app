import XCTest

final class BookingUITests: XCTestCase {
    private let env = ProcessInfo.processInfo.environment
    private var relay: String { env["E2E_RELAY"] ?? "https://musubicho.innei.dev" }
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
        XCTAssertTrue(app.staticTexts["行程"].exists && app.staticTexts["记账"].exists, "the receipt page does not show 行程 and 记账")
        XCTAssertFalse(app.buttons["receipt-edit"].exists, "a booking offers 在表单里改")
        keep(app, "booking-card")

        accept(app, expecting: "已记")
        let row = openJourney(app)
        let linked = app.descendants(matching: .any)["journey-linked-expense"].firstMatch
        XCTAssertTrue(linked.waitForExistence(timeout: 10), "Journey shows no prepayment under the stay")
        XCTAssertTrue(row.frame.minY < linked.frame.minY, "the prepayment is not under the stay in Journey")
        keep(app, "journey-booked")
    }

    func testAPayAtTheHotelScreenshotOnlyFillsTheStayAndClosesItsReceipt() {
        let app = sendScreenshot("booking-hotel-unpaid.png")
        let plan = app.descendants(matching: .any)["booking-plan"]
        XCTAssertTrue(plan.label.contains("那霸住宿 → "), "the booking card does not fill 那霸住宿: \(plan.label)")
        XCTAssertFalse(app.descendants(matching: .any)["booking-payment"].exists, "a pay-at-the-hotel booking got a prepayment row")
        keep(app, "booking-card-unpaid")

        accept(app, expecting: nil)
        _ = openJourney(app)
        XCTAssertFalse(app.descendants(matching: .any)["journey-linked-expense"].exists, "an unpaid booking recorded an expense")
        let receipt = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH '小票 · '")).firstMatch
        XCTAssertFalse(receipt.exists, "the handled receipt is still listed as 「\(receipt.label)」")
        keep(app, "journey-booked-unpaid")
    }

    private func sendScreenshot(_ file: String) -> XCUIApplication {
        let name = "QA预订\(Int.random(in: 1000...9999))"
        let app = XCUIApplication()
        app.launchArguments = ["-debug-fresh", "-debug-no-seed", "-onboarded", "YES", "-relayBaseURL", relay, "-debug-open", "seed-booking-trip:\(name)"] + session
        app.launch()
        XCTAssertTrue(journeyPlan(app, "那霸住宿").waitForExistence(timeout: 20), "the trip with 那霸住宿 was not created")

        app.terminate()
        let fixture = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../Packages/Harness/evals/fixtures/\(file)").standardized
        app.launchEnvironment["E2E_RECEIPT_FILE"] = fixture.path
        app.launchArguments = ["-debug-no-seed", "-onboarded", "YES", "-relayBaseURL", relay, "-debug-open", "scan-receipt:\(name)"] + session
        app.launch()
        XCTAssertTrue(app.navigationBars["小票"].waitForExistence(timeout: 20), "the receipt page did not open")
        XCTAssertTrue(app.buttons["receipt-accept"].waitForExistence(timeout: 180), "no booking result for \(file)")
        XCTAssertTrue(app.descendants(matching: .any)["booking-plan"].exists, "the result is not a booking")
        return app
    }

    private func accept(_ app: XCUIApplication, expecting paid: String?) {
        app.buttons["receipt-accept"].tap()
        let accepted = app.descendants(matching: .any)["receipt-handled"]
        XCTAssertTrue(accepted.waitForExistence(timeout: 20), "the booking was not accepted")
        XCTAssertEqual(accepted.label, paid == nil ? "已更新行程" : "已记账")
        XCTAssertTrue(app.buttons[paid == nil ? "receipt-open-plan" : "receipt-open-expense"].exists, "no way to open what was recorded")
        keep(app, "booking-accepted")
    }

    private func openJourney(_ app: XCUIApplication) -> XCUIElement {
        app.navigationBars["小票"].buttons.element(boundBy: 0).tap()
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
