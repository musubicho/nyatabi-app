import XCTest

final class ExpensePlanUITests: XCTestCase {
    private let env = ProcessInfo.processInfo.environment
    private var relay: String { env["E2E_RELAY"] ?? "https://api.nyatabi.app" }
    private var session: [String] { env["E2E_SESSION"].map { ["-account-session", $0] } ?? [] }

    override func setUp() {
        continueAfterFailure = false
    }

    func testATripExpenseCardLinksAPlanAndThePickerMovesItInJourney() throws {
        let name = "QA旅行\(Int.random(in: 1000...9999))"
        let aquarium = "美ら海水族館"
        let walk = "国际通散步"
        let app = XCUIApplication()
        app.launchArguments = ["-debug-fresh", "-onboarded", "YES", "-relayBaseURL", relay] + session
        app.launch()

        createTodayTrip(app, name: name)
        addPlan(app, title: aquarium, timed: true)
        addPlan(app, title: walk, timed: false)
        keep(app, "journey-plans")

        relaunch(app, "open-ledger-chat:\(name)")
        XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout: 20), "the trip chat did not open")
        send(app, "今天上午十点在\(aquarium)买了门票 180 元，我付的")
        let accept = app.buttons["proposal-accept"]
        XCTAssertTrue(accept.waitForExistence(timeout: 180), "no expense card")
        waitForReply(app)
        let picker = app.buttons["proposal-plan"]
        XCTAssertTrue(picker.waitForExistence(timeout: 5), "the expense card has no 行程 row")
        reveal(app, picker)
        print("expense-plan-ui: model linked 「\(picker.label)」")
        keep(app, "expense-card")

        picker.tap()
        let choice = app.buttons.matching(NSPredicate(format: "label == %@", walk)).firstMatch
        XCTAssertTrue(choice.waitForExistence(timeout: 5), "the 行程 menu does not list 「\(walk)」")
        XCTAssertTrue(app.buttons["proposal-plan-none"].exists, "the 行程 menu has no 不关联行程")
        choice.tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "identifier == 'proposal-plan' AND label CONTAINS %@", walk)).firstMatch.waitForExistence(timeout: 5),
                      "the picker did not switch to 「\(walk)」")
        reveal(app, accept)
        accept.tap()
        let accepted = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "行程 · \(walk)")).firstMatch
        XCTAssertTrue(accepted.waitForExistence(timeout: 20), "the accepted card does not show 「\(walk)」")
        keep(app, "expense-accepted")

        relaunch(app, "open-ledger:\(name)")
        let linked = app.descendants(matching: .any)["journey-linked-expense"].firstMatch
        XCTAssertTrue(linked.waitForExistence(timeout: 20), "Journey shows no linked expense")
        let plans = app.descendants(matching: .any).matching(identifier: "journey-plan")
        let walkRow = plans.matching(NSPredicate(format: "label CONTAINS %@", walk)).firstMatch
        let aquariumRow = plans.matching(NSPredicate(format: "label CONTAINS %@", aquarium)).firstMatch
        XCTAssertTrue(walkRow.exists && aquariumRow.exists, "Journey is missing a plan")
        XCTAssertTrue(walkRow.frame.minY < linked.frame.minY && linked.frame.minY < aquariumRow.frame.minY,
                      "the expense is not under 「\(walk)」 in Journey")
        keep(app, "journey-linked")
    }

    private func createTodayTrip(_ app: XCUIApplication, name: String) {
        let add = app.buttons["home-add"]
        XCTAssertTrue(add.waitForExistence(timeout: 20), "no + on the home screen")
        add.tap()
        let new = app.buttons["home-new-trip"]
        XCTAssertTrue(new.waitForExistence(timeout: 5), "the + menu has no 新建旅行")
        new.tap()
        let field = app.textFields["create-name"]
        XCTAssertTrue(field.waitForExistence(timeout: 10), "the create form did not open")
        field.tap()
        field.typeText(name)
        if app.keyboards.firstMatch.exists { app.typeText("\n") }
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5), "the keyboard stayed up over the date rows")
        app.buttons["date-start"].tap()
        app.buttons["date-end"].tap()
        let me = app.textFields["你的名字"]
        for _ in 0..<6 where me.exists && !me.isHittable { app.swipeUp() }
        if me.exists {
            me.tap()
            me.typeText("小明")
        }
        app.buttons["create-confirm"].tap()
        XCTAssertTrue(app.navigationBars[name].waitForExistence(timeout: 20), "the trip did not open")
        let skipFootprints = app.buttons["不用了"]
        if app.buttons["footprint-permission-continue"].waitForExistence(timeout: 5) { skipFootprints.tap() }
        XCTAssertTrue(skipFootprints.waitForNonExistence(timeout: 5), "the footprint intro stayed open")
        app.navigationBars[name].buttons.matching(NSPredicate(format: "label BEGINSWITH %@", name)).firstMatch.tap()
        let travel = app.buttons.matching(NSPredicate(format: "label BEGINSWITH '旅行'")).firstMatch
        XCTAssertTrue(travel.waitForExistence(timeout: 5), "the trip title menu has no 旅行 view")
        travel.tap()
        XCTAssertTrue(app.buttons["在这天添加行程"].firstMatch.waitForExistence(timeout: 20), "the trip did not switch to Journey")
    }

    private func addPlan(_ app: XCUIApplication, title: String, timed: Bool) {
        let add = app.buttons["在这天添加行程"].firstMatch
        XCTAssertTrue(add.waitForExistence(timeout: 10), "no add-plan button for today")
        add.tap()
        let field = app.textFields["标题"]
        XCTAssertTrue(field.waitForExistence(timeout: 10), "the plan form did not open")
        field.tap()
        field.typeText(title)
        if timed {
            for label in ["具体时间", "结束时间"] { turnOn(app, app.switches[label]) }
        }
        app.buttons["添加"].tap()
        let row = app.descendants(matching: .any).matching(identifier: "journey-plan").matching(NSPredicate(format: "label CONTAINS %@", title)).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10), "「\(title)」 is not in Journey")
    }

    private func turnOn(_ app: XCUIApplication, _ toggle: XCUIElement) {
        XCTAssertTrue(toggle.waitForExistence(timeout: 5), "\(toggle) is missing")
        for _ in 0..<6 where !toggle.isHittable { app.swipeUp() }
        for _ in 0..<3 where toggle.value as? String != "1" {
            toggle.switches.firstMatch.tap()
            _ = XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == '1'"), object: toggle)], timeout: 2)
        }
        XCTAssertEqual(toggle.value as? String, "1", "\(toggle) did not turn on")
    }

    private func relaunch(_ app: XCUIApplication, _ target: String) {
        app.terminate()
        app.launchArguments = ["-onboarded", "YES", "-relayBaseURL", relay, "-debug-open", target] + session
        app.launch()
    }

    private func send(_ app: XCUIApplication, _ text: String) {
        let input = app.textViews.firstMatch
        XCTAssertTrue(input.waitForExistence(timeout: 10), "no input")
        input.tap()
        if !app.keyboards.firstMatch.waitForExistence(timeout: 5) { input.tap() }
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5), "the keyboard never appeared")
        input.typeText(text)
        app.buttons["发送给饭团"].tap()
        XCTAssertTrue(app.buttons["停止生成"].waitForExistence(timeout: 30), "the reply never started")
    }

    private func waitForReply(_ app: XCUIApplication) {
        XCTAssertTrue(app.buttons["停止生成"].waitForNonExistence(timeout: 180), "reply never finished")
    }

    private func reveal(_ app: XCUIApplication, _ element: XCUIElement) {
        if app.keyboards.count > 0 {
            let top = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.25))
            top.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.98)))
        }
        let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6))
        let to = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4))
        for _ in 0..<20 where !(element.exists && element.isHittable) {
            from.press(forDuration: 0.05, thenDragTo: to, withVelocity: .slow, thenHoldForDuration: 0.3)
        }
        XCTAssertTrue(element.exists && element.isHittable, "\(element) is not on screen")
    }

    private func keep(_ app: XCUIApplication, _ name: String) {
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = name
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }
}
