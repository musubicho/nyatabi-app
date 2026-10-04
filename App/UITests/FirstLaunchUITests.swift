import Network
import XCTest

final class FirstLaunchUITests: XCTestCase {
    private let env = ProcessInfo.processInfo.environment
    private var relay: String { env["E2E_RELAY"] ?? "http://127.0.0.1:3000" }

    override func setUp() {
        continueAfterFailure = false
    }

    func testDailyAsksForANameThenLandsOnHomeWithTheDailyLedger() {
        let app = launch(["-account-signed-out"])
        skipStory(app)
        let daily = app.buttons["welcome-daily"]
        XCTAssertTrue(daily.waitForExistence(timeout: 20), "no welcome screen on a fresh install")
        XCTAssertTrue(app.staticTexts["出门旅行还是日常消费，钱都帮你记好、分好。"].exists)
        XCTAssertTrue(app.staticTexts["两样都能用，以后随时加"].exists)
        keep(app, "welcome")

        daily.tap()
        let missing = app.staticTexts["welcome-name-missing"]
        XCTAssertTrue(missing.waitForExistence(timeout: 5), "no red line for an empty name")
        XCTAssertEqual(missing.label, "先告诉我怎么称呼你")
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5), "the name field was not focused")
        keep(app, "welcome-name-missing")

        app.typeText("小林")
        XCTAssertTrue(missing.waitForNonExistence(timeout: 5), "the red line stayed after typing a name")
        daily.tap()
        XCTAssertTrue(daily.waitForNonExistence(timeout: 10), "the welcome screen stayed open")
        XCTAssertTrue(app.staticTexts["日常"].firstMatch.waitForExistence(timeout: 10), "home does not show 日常")
        keep(app, "home-daily")
        expectAvatar(app, "小林")

        app.staticTexts["日常"].firstMatch.tap()
        let write = app.buttons["记一笔"].firstMatch
        XCTAssertTrue(write.waitForExistence(timeout: 10), "日常 has no 记一笔")
        write.tap()
        XCTAssertTrue(app.navigationBars.staticTexts["记一笔"].waitForExistence(timeout: 10), "记一笔 did not open the expense form")
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        app.typeText("35")
        let merchant = app.textFields.matching(NSPredicate(format: "placeholderValue == '商户或事项'")).firstMatch
        merchant.tap()
        merchant.typeText("午饭")
        app.buttons["保存"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars.staticTexts["记一笔"].waitForNonExistence(timeout: 10), "the expense form stayed open")
        XCTAssertTrue(app.staticTexts["午饭"].firstMatch.waitForExistence(timeout: 10), "the manual expense is not in 日常")
        keep(app, "daily-expense")
    }

    func testSwipingThroughTheStoryReachesTheChoices() {
        let app = launch(["-account-signed-out"])
        XCTAssertTrue(app.buttons["onboarding-skip"].waitForExistence(timeout: 20), "no onboarding story on a fresh install")
        let trip = app.buttons["welcome-trip"]
        XCTAssertFalse(trip.exists && trip.isHittable, "the choices show before the story")
        XCTAssertFalse(app.buttons["home-empty-ask"].exists, "home is reachable behind the onboarding")
        keep(app, "onboarding-1")
        for page in 2...4 {
            app.swipeLeft()
            keep(app, "onboarding-\(page)")
        }
        XCTAssertTrue(trip.waitForExistence(timeout: 5) && trip.isHittable, "three swipes did not reach the choices")
        XCTAssertFalse(app.buttons["onboarding-skip"].isHittable, "skip stays on the choices page")
    }

    func testDoubleTapOnEverydayCreatesOneLedger() {
        let app = launch(["-account-signed-out"])
        skipStory(app)
        let field = app.textFields["welcome-name"]
        XCTAssertTrue(field.waitForExistence(timeout: 20))
        field.tap()
        field.typeText("小林\n")
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5), "the keyboard stayed up")
        app.buttons["welcome-daily"].doubleTap()
        XCTAssertTrue(app.buttons["welcome-daily"].waitForNonExistence(timeout: 10), "the welcome screen stayed open")
        XCTAssertTrue(app.staticTexts["日常"].firstMatch.waitForExistence(timeout: 10), "home does not show 日常")
        Thread.sleep(forTimeInterval: 2)
        XCTAssertEqual(app.staticTexts.matching(NSPredicate(format: "label == '日常'")).count, 1, "a double tap created two 日常 ledgers")
        keep(app, "home-daily-once")
    }

    func testTripLeavesHomeEmpty() {
        let app = launch(["-account-signed-out"])
        skipStory(app)
        let field = app.textFields["welcome-name"]
        XCTAssertTrue(field.waitForExistence(timeout: 20), "no welcome screen on a fresh install")
        field.tap()
        field.typeText("小林")
        app.buttons["welcome-trip"].tap()
        XCTAssertTrue(app.buttons["welcome-trip"].waitForNonExistence(timeout: 10), "the welcome screen stayed open")
        XCTAssertTrue(app.staticTexts["第一趟旅行，从一句话开始"].waitForExistence(timeout: 10), "home is not empty")
        keep(app, "home-trip")
        expectAvatar(app, "小林")

        app.terminate()
        app.launchArguments.removeAll { $0 == "-debug-fresh" }
        app.launch()
        XCTAssertTrue(app.staticTexts["第一趟旅行，从一句话开始"].waitForExistence(timeout: 20))
        XCTAssertFalse(app.buttons["welcome-trip"].exists, "the welcome screen came back after onboarding")
    }

    func testOfflineReinstallShowsRestoringThenOffersRetryAndStartingLocally() throws {
        let silent = try TestRelay(port: 3999, mode: .silent)
        defer { silent.stop() }
        let app = launch(["-account-session", "offline-session", "-relayBaseURL", "http://127.0.0.1:3999"], relay: false)
        let restoring = app.descendants(matching: .any)["home-restoring"]
        XCTAssertTrue(restoring.waitForExistence(timeout: 20), "no restoring state for a signed-in reinstall")
        XCTAssertTrue(restoring.label.hasPrefix("正在恢复你的旅行和账本…"), "restoring label is \(restoring.label)")
        XCTAssertFalse(app.buttons["welcome-trip"].exists, "the welcome screen opened while restoring")
        XCTAssertFalse(app.staticTexts["账本"].exists, "a section header sits above the restoring card")
        keep(app, "home-restoring")
        app.terminate()

        app.launchArguments = ["-account-session", "offline-session", "-relayBaseURL", "http://127.0.0.1:9"]
        app.launch()
        let local = app.buttons["先在本机开始"]
        XCTAssertTrue(local.waitForExistence(timeout: 30), "no offline state")
        XCTAssertTrue(app.staticTexts["连不上服务器"].exists)
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS '连上网就能恢复。'")).firstMatch.exists)
        XCTAssertFalse(app.staticTexts["账本"].exists, "a section header sits above the offline card")
        XCTAssertFalse(app.staticTexts["第一趟旅行，从一句话开始"].exists, "the old empty state shows with the offline card")
        XCTAssertTrue(app.buttons["重试"].exists)
        XCTAssertFalse(app.buttons["welcome-trip"].exists, "the welcome screen opened while offline")
        XCTAssertFalse(app.buttons["home-add"].exists, "＋ shows on the offline card")
        XCTAssertFalse(app.textViews.firstMatch.exists, "the composer shows on the offline card")
        keep(app, "home-offline")

        app.buttons["重试"].tap()
        XCTAssertTrue(local.waitForExistence(timeout: 30), "retry did not fall back to the offline state")
        local.tap()
        skipStory(app)
        XCTAssertTrue(app.buttons["welcome-trip"].waitForExistence(timeout: 10), "先在本机开始 did not open the welcome screen")
    }

    func testOfflineReinstallComesBackWhenTheRelayReturns() throws {
        let session = try XCTUnwrap(env["E2E_SESSION"], "needs E2E_SESSION; run through scripts/sim-e2e.sh")
        try requireAppBinding()
        let app = launch(["-onboarded", "YES", "-account-session", session])
        createLedger(app, "703 合租", trip: false)
        _ = inviteToken(app)
        app.terminate()

        let relayPort = try XCTUnwrap(URL(string: relay)?.port.flatMap { NWEndpoint.Port(rawValue: UInt16($0)) })
        let proxy = try TestRelay(port: 3998, mode: .down, forwardingTo: relayPort)
        defer { proxy.stop() }
        app.launchArguments = ["-debug-fresh", "-account-session", session, "-relayBaseURL", "http://127.0.0.1:3998"]
        app.launch()
        XCTAssertTrue(app.buttons["先在本机开始"].waitForExistence(timeout: 30), "no offline state while the relay is down")

        proxy.mode = .up
        XCUIDevice.shared.press(.home)
        app.activate()
        let restored = app.staticTexts["703 合租"].firstMatch
        XCTAssertTrue(restored.waitForExistence(timeout: 30), "the ledgers did not come back after the relay returned")
        XCTAssertFalse(app.buttons["先在本机开始"].exists, "the offline card stayed")
        XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout: 10), "the composer stayed hidden with ledgers on home")
        XCTAssertTrue(app.buttons["home-add"].exists, "＋ stayed hidden with ledgers on home")
        keep(app, "home-back-online")
        leaveShared(app, restored)
    }

    func testSignedInWithoutLedgersSeesTheWelcomeScreen() throws {
        let session = try XCTUnwrap(env["E2E_SESSION"], "needs E2E_SESSION; run through scripts/sim-e2e.sh")
        let app = launch(["-account-session", session])
        XCTAssertTrue(app.buttons["onboarding-skip"].waitForExistence(timeout: 30), "a signed-in account without ledgers got no onboarding")
        keep(app, "signed-in-welcome")
    }

    func testSignedInReinstallRestoresWithoutTheWelcomeScreen() throws {
        let session = try XCTUnwrap(env["E2E_SESSION"], "needs E2E_SESSION; run through scripts/sim-e2e.sh")
        try requireAppBinding()
        let app = launch(["-onboarded", "YES", "-account-session", session])
        createLedger(app, "702 合租", trip: false)
        _ = inviteToken(app)
        app.terminate()

        app.launchArguments = ["-debug-fresh", "-account-session", session, "-relayBaseURL", relay]
        app.launch()
        let restoring = app.descendants(matching: .any)["home-restoring"]
        let beat = app.descendants(matching: .any)["home-restored"]
        let restored = app.staticTexts["702 合租"].firstMatch
        XCTAssertTrue(restoring.exists || beat.exists || restored.exists, "neither 正在恢复 nor the restored ledger right after launch")
        if restoring.exists {
            XCTAssertTrue(restoring.label.hasPrefix("正在恢复你的旅行和账本…"), "restoring label is \(restoring.label)")
            keep(app, "home-restoring")
        }
        if !restored.exists {
            XCTAssertTrue(appears(beat, within: 30), "no restored beat before the ledgers")
            keep(app, "home-restored-beat")
        }
        XCTAssertTrue(restored.waitForExistence(timeout: 30), "the ledger was not restored")
        XCTAssertFalse(app.buttons["welcome-trip"].exists, "the welcome screen opened for a signed-in reinstall")
        XCTAssertFalse(app.staticTexts["日常"].exists, "an extra 日常 appeared")
        XCTAssertFalse(restoring.exists, "the restoring state stayed after the ledger came back")
        expectAvatar(app, "innei")
        keep(app, "home-restored")

        leaveShared(app, restored)
    }

    func testInviteLinkSkipsTheWelcomeScreenAndNamesTheJoiner() throws {
        try requireAppBinding()
        let app = launch(["-onboarded", "YES", "-account-signed-out"])
        createLedger(app, "冲绳", trip: true, members: ["小林"])
        let token = inviteToken(app)
        app.terminate()

        app.launchArguments = ["-debug-fresh", "-account-signed-out", "-relayBaseURL", relay]
        app.open(URL(string: "musubicho://join?token=\(token)")!)
        let claim = app.navigationBars["加入「冲绳」"]
        XCTAssertTrue(claim.waitForExistence(timeout: 30), "no claim sheet after opening the invite")
        XCTAssertFalse(app.buttons["welcome-trip"].exists, "the welcome screen opened for an invited person")
        keep(app, "invite-claim")
        app.buttons.matching(NSPredicate(format: "label CONTAINS '小林'")).firstMatch.tap()
        let toast = app.staticTexts["你以「小林」加入了「冲绳」"]
        XCTAssertTrue(toast.waitForExistence(timeout: 10), "no join toast")
        keep(app, "invite-toast")

        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.buttons["home-add"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["冲绳"].firstMatch.waitForExistence(timeout: 10), "home does not list the trip")
        XCTAssertFalse(app.staticTexts["日本旅行 2026.09"].exists, "the joiner launched with seeded data")
        keep(app, "invite-home")
        expectAvatar(app, "小林")
    }

    private func appears(_ element: XCUIElement, within seconds: TimeInterval) -> Bool {
        let deadline = Date.now.addingTimeInterval(seconds)
        while Date.now < deadline {
            if element.exists { return true }
            Thread.sleep(forTimeInterval: 0.2)
        }
        return false
    }

    private func skipStory(_ app: XCUIApplication) {
        let skip = app.buttons["onboarding-skip"]
        XCTAssertTrue(skip.waitForExistence(timeout: 20), "no onboarding story")
        skip.tap()
    }

    private func launch(_ arguments: [String], relay useRelay: Bool = true) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-debug-fresh"] + arguments + (useRelay ? ["-relayBaseURL", relay] : [])
        app.launch()
        return app
    }

    private func createLedger(_ app: XCUIApplication, _ name: String, trip: Bool, members: [String] = []) {
        let add = app.buttons["home-add"]
        XCTAssertTrue(add.waitForExistence(timeout: 20))
        add.tap()
        app.buttons[trip ? "home-new-trip" : "home-new-ledger"].tap()
        let field = app.textFields["create-name"]
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        field.typeText(name)
        let me = app.textFields["create-my-name"]
        if me.exists {
            me.tap()
            me.typeText("innei")
        }
        for member in members {
            let draft = app.textFields[trip ? "添加同行人" : "添加成员"]
            draft.tap()
            draft.typeText(member + "\n")
            XCTAssertTrue(app.staticTexts[member].waitForExistence(timeout: 5), "\(member) was not added")
        }
        if app.keyboards.firstMatch.exists { app.typeText("\n") }
        if trip {
            app.buttons["date-start"].tap()
            app.buttons["date-end"].tap()
        }
        app.buttons["create-confirm"].tap()
        XCTAssertTrue(app.buttons["添加小票"].firstMatch.waitForExistence(timeout: 15), "\(name) did not open")
    }

    private func inviteToken(_ app: XCUIApplication) -> String {
        app.buttons["更多"].firstMatch.tap()
        app.buttons["邀请"].firstMatch.tap()
        let link = app.buttons["invite-link"]
        XCTAssertTrue(link.waitForExistence(timeout: 30), "no invite link")
        let url = link.value as? String ?? ""
        XCTAssertTrue(url.contains("/join/"), "the invite link is \(url)")
        return URL(string: url)?.lastPathComponent ?? ""
    }

    private func expectAvatar(_ app: XCUIApplication, _ name: String) {
        let named = expectation(for: NSPredicate(format: "value == %@", name), evaluatedWith: app.buttons["home-profile"])
        XCTAssertEqual(XCTWaiter.wait(for: [named], timeout: 10), .completed, "the home avatar is not \(name)")
    }

    private func leaveShared(_ app: XCUIApplication, _ row: XCUIElement) {
        row.tap()
        XCTAssertTrue(app.buttons["更多"].firstMatch.waitForExistence(timeout: 10))
        app.buttons["更多"].firstMatch.tap()
        app.buttons["邀请"].firstMatch.tap()
        let leave = app.buttons["退出这本账"].firstMatch
        XCTAssertTrue(leave.waitForExistence(timeout: 10))
        for _ in 0..<3 where !leave.isHittable { app.swipeUp() }
        leave.tap()
        let confirm = app.sheets.buttons["退出这本账"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 5), "no 退出这本账 confirmation")
        confirm.tap()
        XCTAssertTrue(leave.waitForNonExistence(timeout: 20), "leaving did not finish, so the account keeps this ledger for later tests")
    }

    private func requireAppBinding() throws {
        _ = try XCTUnwrap(env["E2E_NO_BIND"].flatMap { $0.isEmpty ? nil : $0 },
                          "needs devices that bind only through the app; run with SIM_E2E_NO_BIND=1 scripts/sim-e2e.sh")
    }

    private func keep(_ app: XCUIApplication, _ name: String) {
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = name
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }
}

private final class TestRelay: @unchecked Sendable {
    enum Mode { case silent, down, up }

    var mode: Mode
    private let target: NWEndpoint.Port?
    private let listener: NWListener
    private var held: [NWConnection] = []

    init(port: UInt16, mode: Mode, forwardingTo target: NWEndpoint.Port? = nil) throws {
        self.mode = mode
        self.target = target
        listener = try NWListener(using: .tcp, on: NWEndpoint.Port(rawValue: port)!)
        listener.newConnectionHandler = { [unowned self] inbound in accept(inbound) }
        listener.start(queue: .main)
    }

    func stop() {
        held.forEach { $0.cancel() }
        listener.cancel()
    }

    private func accept(_ inbound: NWConnection) {
        switch mode {
        case .down:
            inbound.cancel()
        case .silent:
            inbound.start(queue: .main)
            held.append(inbound)
        case .up:
            guard let target else { return inbound.cancel() }
            let outbound = NWConnection(host: "127.0.0.1", port: target, using: .tcp)
            held += [inbound, outbound]
            inbound.start(queue: .main)
            outbound.start(queue: .main)
            pipe(inbound, to: outbound)
            pipe(outbound, to: inbound)
        }
    }

    private func pipe(_ source: NWConnection, to sink: NWConnection) {
        source.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, isComplete, error in
            if let data, !data.isEmpty { sink.send(content: data, completion: .contentProcessed { _ in }) }
            guard !isComplete, error == nil else {
                sink.send(content: nil, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in })
                return
            }
            self?.pipe(source, to: sink)
        }
    }
}
