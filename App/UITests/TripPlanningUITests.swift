import XCTest

final class TripPlanningUITests: XCTestCase {
    private let env = ProcessInfo.processInfo.environment
    private var relay: String { env["E2E_RELAY"] ?? "https://api.nyatabi.app" }

    private var session: [String] { env["E2E_SESSION"].map { ["-account-session", $0] } ?? [] }

    override func setUp() {
        continueAfterFailure = false
    }

    func testANewTripStartsFromTheHomeScreenAndCollectsIdeas() throws {
        let name = "QA冲绳\(Int.random(in: 1000...9999))"
        let app = XCUIApplication()
        app.launchArguments = ["-relayBaseURL", relay] + session
        app.launch()

        let chip = app.buttons.matching(NSPredicate(format: "label == '新旅行' OR label BEGINSWITH '发到 '")).firstMatch
        XCTAssertTrue(chip.waitForExistence(timeout: 20), "the home chip is missing")
        if chip.label != "新旅行" {
            chip.tap()
            let item = app.buttons["新旅行"].firstMatch
            XCTAssertTrue(item.waitForExistence(timeout: 5), "the chip menu has no 新旅行")
            item.tap()
        }
        send(app, "明年 1 月 8 日到 12 日和小周去冲绳，前两晚住那霸，后两晚住恩纳。账本就叫\(name)")
        let build = app.buttons["创建旅行"]
        XCTAssertTrue(build.waitForExistence(timeout: 180), "no trip framing card")
        waitForReply(app)
        keep(app, "trip-framing-card")
        build.tap()
        let created = app.buttons.matching(NSPredicate(format: "label == %@ AND value BEGINSWITH '已创建'", name)).firstMatch
        XCTAssertTrue(created.waitForExistence(timeout: 20), "the trip was not created")
        app.buttons["BackButton"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts[name].firstMatch.waitForExistence(timeout: 10), "the new trip is not on the home screen")
        let home = app.buttons.matching(NSPredicate(format: "label == '新旅行' OR label BEGINSWITH '发到 '")).firstMatch
        XCTAssertTrue(home.waitForExistence(timeout: 5))
        XCTAssertNotEqual(home.label, "新旅行", "the chip stayed on 新旅行 after the trip was created")
        keep(app, "home-after-trip")

        app.terminate()
        app.launchArguments = ["-relayBaseURL", relay, "-debug-open", "open-ledger-chat:\(name)"] + session
        app.launch()
        XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout: 20), "the trip chat did not open")
        send(app, "第三天想去美ら海水族馆，附近还有什么值得去的？推荐 3 个")
        let add = app.buttons.matching(NSPredicate(format: "label BEGINSWITH '加入 '")).firstMatch
        XCTAssertTrue(add.waitForExistence(timeout: 180), "no ideas card")
        waitForReply(app)
        reveal(app, add)
        keep(app, "ideas-card")
        let tick = app.buttons.matching(NSPredicate(format: "label BEGINSWITH '不加「'")).firstMatch
        XCTAssertTrue(tick.exists, "the ideas card has no rows")
        let title = String(tick.label.dropFirst(3).dropLast())
        add.tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS '已加入 '")).firstMatch.waitForExistence(timeout: 20), "ideas were not added")
        keep(app, "ideas-added")

        app.buttons["打开行程"].firstMatch.tap()
        let added = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", title)).firstMatch
        XCTAssertTrue(app.descendants(matching: .any)["在这天添加行程"].firstMatch.waitForExistence(timeout: 10), "Journey did not open")
        for _ in 0..<10 where !added.exists { app.swipeUp() }
        XCTAssertTrue(added.exists, "Journey does not show 「\(title)」")
        keep(app, "journey-ideas")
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
