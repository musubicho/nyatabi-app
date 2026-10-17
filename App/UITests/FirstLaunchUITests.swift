import Network
import XCTest

final class FirstLaunchUITests: XCTestCase {
    private let env = ProcessInfo.processInfo.environment
    private var relay: String { env["E2E_RELAY"] ?? "http://127.0.0.1:3000" }

    override func setUp() {
        continueAfterFailure = false
    }

    func testServerUpgradeKeepsLocalFeaturesAvailable() throws {
        let relay = try TestRelay(port: 3997, mode: .upgradeRequired)
        defer { relay.stop() }
        let app = XCUIApplication()
        let address = "http://127.0.0.1:3997/\(UUID().uuidString)"
        app.launchArguments = ["-debug-fresh", "-onboarded", "YES", "-account-signed-out", "-AppleLanguages", "(en)", "-AppleLocale", "en_US",
                               "-relayBaseURL", address]
        app.launch()
        let alert = app.alerts["Update Nyatabi"]
        XCTAssertTrue(alert.waitForExistence(timeout: 20))
        XCTAssertTrue(alert.buttons["Update"].exists)
        keep(app, "server-update-required")
        alert.buttons["Continue with Local Features"].tap()
        XCTAssertTrue(app.buttons["home-add"].waitForExistence(timeout: 10))
        app.buttons["home-add"].tap()
        XCTAssertTrue(app.buttons["home-new-ledger"].waitForExistence(timeout: 5))
        app.buttons["home-new-ledger"].tap()
        XCTAssertTrue(app.textFields["create-name"].waitForExistence(timeout: 5))
        app.buttons["Cancel"].firstMatch.tap()
        XCUIDevice.shared.press(.home)
        app.activate()
        XCTAssertTrue(app.buttons["home-profile"].waitForExistence(timeout: 10))
        XCTAssertFalse(alert.waitForExistence(timeout: 3), "the same requirement was shown again on foreground")
        app.buttons["home-profile"].tap()
        XCTAssertTrue(app.buttons["settings-server-update"].waitForExistence(timeout: 10))
        app.terminate()
        app.launchArguments.removeAll { $0 == "-debug-fresh" }
        app.launch()
        XCTAssertTrue(app.buttons["home-profile"].waitForExistence(timeout: 10))
        XCTAssertFalse(alert.waitForExistence(timeout: 3), "the ignored requirement did not survive relaunch")
        relay.minimumVersion = "999.1.0"
        XCUIDevice.shared.press(.home)
        app.activate()
        XCTAssertTrue(alert.waitForExistence(timeout: 15), "a new requirement was not announced")
        XCTAssertFalse(relay.paths.isEmpty)
        XCTAssertTrue(relay.paths.allSatisfy { $0.hasSuffix("/api/client") }, "business requests escaped the compatibility gate: \(relay.paths)")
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

        app.typeText("小林\n")
        XCTAssertTrue(missing.waitForNonExistence(timeout: 5), "the red line stayed after typing a name")
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5), "Done did not dismiss the keyboard")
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
        for page in 2...7 {
            app.swipeLeft()
            keep(app, "onboarding-\(page)")
        }
        XCTAssertTrue(trip.waitForExistence(timeout: 5) && trip.isHittable, "six swipes did not reach the choices")
        XCTAssertFalse(app.buttons["onboarding-skip"].isHittable, "skip stays on the choices page")
    }

    func testWelcomeLeavesRoomForTheWholeSceneWhenChoosingAnAvatar() {
        let app = launch(["-account-signed-out"])
        skipStory(app)
        let brand = app.images["welcome-brand"]
        XCTAssertTrue(brand.waitForExistence(timeout: 20))
        XCTAssertGreaterThan(brand.frame.minY, app.frame.height * 0.35, "the welcome panel covers the scene")
        let top = brand.frame.minY
        keep(app, "welcome-scene-complete")

        app.buttons["welcome-avatar"].tap()
        let shiba = app.cells["avatar-option-shiba"]
        XCTAssertTrue(shiba.waitForExistence(timeout: 5))
        shiba.tap()
        XCTAssertTrue(shiba.waitForNonExistence(timeout: 5))
        XCTAssertEqual(brand.frame.minY, top, accuracy: 1, "choosing an avatar moved the panel over the scene")
        keep(app, "welcome-scene-with-avatar")

        expectWelcomeFits(app)
    }

    func testWelcomeFitsEnglishAndJapaneseWithoutScrolling() {
        for language in ["en", "ja"] {
            let app = launch(["-account-signed-out", "-AppleLanguages", "(\(language))"])
            skipStory(app)
            XCTAssertTrue(app.buttons["welcome-avatar"].waitForExistence(timeout: 20))
            expectWelcomeFits(app)
            keep(app, "welcome-fits-\(language)")
            app.terminate()
        }
    }

    func testDoubleTapOnEverydayCreatesOneLedger() {
        let app = launch(["-account-signed-out"])
        skipStory(app)
        let field = app.textFields["welcome-name"]
        XCTAssertTrue(field.waitForExistence(timeout: 20))
        field.tap()
        let keyboard = app.keyboards.firstMatch
        XCTAssertTrue(keyboard.waitForExistence(timeout: 5))
        XCTAssertLessThanOrEqual(field.frame.maxY, keyboard.frame.minY, "the name field is hidden behind the keyboard")
        keep(app, "welcome-keyboard")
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

    func testChosenAvatarSurvivesBothOnboardingChoicesAndCanBeResetInProfile() {
        for choice in ["welcome-daily", "welcome-trip"] {
            let app = launch(["-account-signed-out"])
            skipStory(app)
            let avatar = app.buttons["welcome-avatar"]
            XCTAssertTrue(avatar.waitForExistence(timeout: 20))
            avatar.tap()
            let shiba = app.cells["avatar-option-shiba"]
            XCTAssertTrue(shiba.waitForExistence(timeout: 5))
            shiba.tap()
            XCTAssertTrue(shiba.waitForNonExistence(timeout: 5))
            avatar.tap()
            XCTAssertTrue(shiba.waitForExistence(timeout: 5))
            XCTAssertTrue(shiba.isSelected, "the welcome preview lost the chosen avatar")
            app.buttons["avatar-close"].tap()

            let name = app.textFields["welcome-name"]
            name.tap()
            name.typeText("小林\n")
            keep(app, "welcome-avatar-\(choice)")
            app.buttons[choice].tap()
            XCTAssertTrue(avatar.waitForNonExistence(timeout: 10))
            expectAvatar(app, "小林")

            app.terminate()
            app.launchArguments.removeAll { $0 == "-debug-fresh" }
            app.launch()
            let profile = app.buttons["home-profile"]
            XCTAssertTrue(profile.waitForExistence(timeout: 20))
            profile.tap()
            let details = app.buttons.matching(NSPredicate(format: "label BEGINSWITH '个人资料' OR label BEGINSWITH 'Profile,'")).firstMatch
            XCTAssertTrue(details.waitForExistence(timeout: 5))
            details.tap()
            let change = app.buttons["profile-avatar"]
            XCTAssertTrue(change.waitForExistence(timeout: 5))
            change.tap()
            XCTAssertTrue(shiba.waitForExistence(timeout: 5))
            XCTAssertTrue(shiba.isSelected, "the avatar was not saved for \(choice)")
            keep(app, "saved-avatar-\(choice)")
            app.cells["avatar-option-initial"].tap()
            XCTAssertTrue(shiba.waitForNonExistence(timeout: 5))
            change.tap()
            let initial = app.cells["avatar-option-initial"]
            XCTAssertTrue(initial.waitForExistence(timeout: 5))
            XCTAssertTrue(initial.isSelected, "resetting the profile avatar did not persist")
            app.buttons["avatar-close"].tap()
            app.terminate()
        }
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
        app.open(URL(string: "nyatabi://join?token=\(token)")!)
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

    private func expectWelcomeFits(_ app: XCUIApplication) {
        for id in ["welcome-avatar", "welcome-name", "welcome-trip", "welcome-daily", "welcome-hint"] {
            let element = app.descendants(matching: .any)[id].firstMatch
            XCTAssertTrue(app.frame.insetBy(dx: 0, dy: 8).contains(element.frame), "\(id) is partly off screen: \(element.frame)")
        }
        let brand = app.images["welcome-brand"]
        let top = brand.frame.minY
        app.swipeUp()
        XCTAssertEqual(brand.frame.minY, top, accuracy: 1, "the welcome page scrolls even though the screen should fit")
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
    enum Mode { case silent, down, up, upgradeRequired }

    var mode: Mode
    var minimumVersion = "999.0.0"
    private(set) var paths: [String] = []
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
        case .upgradeRequired:
            inbound.start(queue: .main)
            held.append(inbound)
            inbound.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, _, _ in
                guard let self else { return }
                let request = data.map { String(decoding: $0, as: UTF8.self) } ?? ""
                if let path = request.split(separator: " ").dropFirst().first { paths.append(String(path)) }
                let body = "{\"error\":{\"code\":\"CLIENT_UPGRADE_REQUIRED\",\"message\":\"Update Nyatabi\",\"details\":{\"minimumVersion\":\"\(minimumVersion)\"}}}"
                let response = "HTTP/1.1 426 Upgrade Required\r\nContent-Type: application/json\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n\(body)"
                inbound.send(content: Data(response.utf8), completion: .contentProcessed { _ in inbound.cancel() })
            }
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
