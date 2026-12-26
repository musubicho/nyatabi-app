import XCTest

final class PrivacyUITests: XCTestCase {
    private let env = ProcessInfo.processInfo.environment
    private var device: String?
    private var original: (consent: Bool, cloudSync: Bool)?

    override func setUp() { continueAfterFailure = false }

    @MainActor override func tearDown() async throws { try await restoreAccount() }

    // A message sent before consent is known flies into the chat; declining keeps it there unsent (red !), sends nothing, and manual
    // recording still works.
    @MainActor func testRefusingAIKeepsTheMessageUnsentAndStillAllowsManualExpenses() async throws {
        try await resetAccount()
        let app = try launch("open-ledger")
        let input = app.textViews.firstMatch
        XCTAssertTrue(input.waitForExistence(timeout: 15))
        declineChatTransfers(app)
        input.tap()
        input.typeText("Private receipt draft")
        app.buttons["发送给饭团"].tap()
        let decline = app.buttons["ai-consent-decline"]
        XCTAssertTrue(decline.waitForExistence(timeout: 10))
        decline.tap()
        XCTAssertTrue(decline.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons["message-unsent"].waitForExistence(timeout: 10), "the declined message is not marked unsent")
        XCTAssertTrue(app.staticTexts["Private receipt draft"].firstMatch.exists)
        let granted = try await consent("GET")
        XCTAssertFalse(granted)
        keep(app, "declined-message-unsent")
        app.buttons["BackButton"].firstMatch.tap()
        app.buttons["记一笔"].firstMatch.tap()
        let amount = app.textFields["金额"]
        XCTAssertTrue(amount.waitForExistence(timeout: 10))
        amount.tap()
        amount.typeText("35")
        let merchant = app.textFields.matching(NSPredicate(format: "placeholderValue == '商户或事项'")).firstMatch
        merchant.tap()
        merchant.typeText("Privacy manual expense")
        app.buttons["保存"].firstMatch.tap()
        XCTAssertTrue(amount.waitForNonExistence(timeout: 10), "the expense form stayed open")
        let search = app.textFields.matching(NSPredicate(format: "placeholderValue == '搜索商户、地点、成员'")).firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.tap()
        search.typeText("Privacy manual")
        XCTAssertTrue(app.staticTexts["Privacy manual expense"].firstMatch.waitForExistence(timeout: 10))
        keep(app, "manual-after-refusal")
    }

    @MainActor func testSettingsRequiresExplicitConsentAndRevokesItOnTheServer() async throws {
        try await resetAccount()
        let app = try launch("open-agent-settings")
        openPrivacy(app)
        let review = app.buttons["privacy-ai-allow"]
        XCTAssertTrue(review.waitForExistence(timeout: 10))
        review.tap()
        let allow = app.buttons["ai-consent-allow"]
        XCTAssertTrue(allow.waitForExistence(timeout: 10))
        keep(app, "explicit-consent")
        allow.tap()
        XCTAssertTrue(review.waitForNonExistence(timeout: 10))
        let granted = try await consent("GET")
        XCTAssertTrue(granted)
        let revoke = app.buttons["privacy-ai-revoke"]
        for _ in 0..<8 where !revoke.isHittable { app.swipeUp() }
        revoke.tap()
        let withdraw = app.alerts.buttons["撤回"]
        XCTAssertTrue(withdraw.waitForExistence(timeout: 5))
        withdraw.tap()
        for _ in 0..<8 where !review.exists { app.swipeDown() }
        XCTAssertTrue(review.waitForExistence(timeout: 10))
        let revoked = try await consent("GET")
        XCTAssertFalse(revoked)
        keep(app, "permission-withdrawn")
    }

    @MainActor func testConsentSheetTurnsOnCloudSyncAndSettingsTurnsItOff() async throws {
        try await resetAccount()
        let app = try launch("open-agent-settings")
        openPrivacy(app)
        // The recipient list sits above the Sync section, so the switch is further down than one screen.
        let setting = app.switches["privacy-cloud-sync"]
        for _ in 0..<6 where !setting.exists { app.swipeUp() }
        XCTAssertTrue(setting.waitForExistence(timeout: 10))
        XCTAssertEqual(setting.value as? String, "0")
        let review = app.buttons["privacy-ai-allow"]
        for _ in 0..<6 where !review.isHittable { app.swipeDown() }
        review.tap()
        let sheetSwitch = app.switches["ai-consent-cloud-sync"]
        XCTAssertTrue(sheetSwitch.waitForExistence(timeout: 10))
        sheetSwitch.switches.firstMatch.tap()
        keep(app, "consent-cloud-sync-on")
        app.buttons["ai-consent-allow"].tap()
        XCTAssertTrue(sheetSwitch.waitForNonExistence(timeout: 10))
        for _ in 0..<6 where !setting.exists { app.swipeUp() }
        await fulfillment(of: [expectation(for: NSPredicate(format: "value == '1'"), evaluatedWith: setting)], timeout: 10)

        setting.switches.firstMatch.tap()
        let confirm = app.buttons["关闭并从服务器删除"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        keep(app, "cloud-sync-off-confirm")
        confirm.tap()
        await fulfillment(of: [expectation(for: NSPredicate(format: "value == '0'"), evaluatedWith: setting)], timeout: 10)
    }

    // Consent the server no longer holds (withdrawn on another device, or the AI receivers changed): the chat asks on arrival,
    // before anything is sent.
    @MainActor func testOpeningTheChatAsksForConsentTheServerNoLongerHolds() async throws {
        try await resetAccount()
        let app = try launch("open-ledger-chat:日本旅行 2026.09")
        XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout: 20), "chat did not open")
        let allow = app.buttons["ai-consent-allow"]
        XCTAssertTrue(allow.waitForExistence(timeout: 15), "the chat did not ask for consent on arrival")
        keep(app, "asks-on-arrival")
        allow.tap()
        XCTAssertTrue(allow.waitForNonExistence(timeout: 10))
        let granted = try await consent("GET")
        XCTAssertTrue(granted)
    }

    // This device still holds a grant the server has dropped: the refused reply shows no failure card, the sheet asks again,
    // and the reply comes once consent is allowed.
    @MainActor func testARefusedReplyAsksForConsentAndThenReplies() async throws {
        try await resetAccount()
        try await grantConsent()
        let app = try launch("open-ledger-chat:日本旅行 2026.09")
        let input = app.textViews.firstMatch
        XCTAssertTrue(input.waitForExistence(timeout: 20), "chat did not open")
        let allow = app.buttons["ai-consent-allow"]
        XCTAssertFalse(allow.waitForExistence(timeout: 5), "consent was asked for while the server held it")
        _ = try await consent("DELETE")
        input.tap()
        input.typeText("In five words, why visit Nara?")
        app.buttons["发送给饭团"].tap()
        XCTAssertTrue(allow.waitForExistence(timeout: 30), "the refused reply did not ask for consent")
        XCTAssertFalse(app.staticTexts["没能回复"].exists, "the refusal showed as a failed reply")
        keep(app, "refused-reply-asks")
        allow.tap()
        XCTAssertTrue(app.staticTexts.matching(identifier: "assistant-bubble").firstMatch.waitForExistence(timeout: 120), "no reply after allowing")
        XCTAssertFalse(app.staticTexts["没能回复"].exists)
        XCTAssertFalse(app.buttons["message-unsent"].exists)
        keep(app, "replied-after-consent")
    }

    @MainActor private func grantConsent() async throws {
        let session = try XCTUnwrap(env["E2E_SESSION"])
        let disclosure = try await request("GET", "/api/privacy/ai", token: session)
        let version = try XCTUnwrap((disclosure as? [String: Any])?["version"] as? String)
        _ = try await request("PUT", "/api/privacy/ai", token: session, body: ["version": version])
    }

    @MainActor private func launch(_ route: String) throws -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-debug-fresh", "-debug-seed", "-onboarded", "YES", "-AppleLanguages", "(zh-Hans)",
                               "-relayBaseURL", env["E2E_RELAY"] ?? "http://127.0.0.1:3000",
                               "-account-session", try XCTUnwrap(env["E2E_SESSION"]), "-debug-open", route]
        app.launch()
        return app
    }

    @MainActor private func openPrivacy(_ app: XCUIApplication) {
        XCTAssertTrue(app.buttons["settings-footprint"].waitForExistence(timeout: 15))
        declineChatTransfers(app)
        let privacy = app.buttons["settings-privacy"]
        for _ in 0..<6 where !privacy.isHittable { app.swipeUp() }
        XCTAssertTrue(privacy.isHittable)
        privacy.tap()
    }

    @MainActor private func declineChatTransfers(_ app: XCUIApplication) {
        let notNow = app.alerts.buttons["不用了"]
        for _ in 0..<5 where notNow.waitForExistence(timeout: 5) { notNow.tap() }
    }

    @MainActor private func consent(_ method: String) async throws -> Bool {
        let response = try await request(method, "/api/privacy/ai", token: XCTUnwrap(env["E2E_SESSION"]))
        let status = try XCTUnwrap(response as? [String: Any])
        return try XCTUnwrap(status["granted"] as? Bool)
    }

    @MainActor private func resetAccount() async throws {
        let token = try await deviceToken()
        let account = try await request("GET", "/api/account", token: token)
        original = (try await consent("GET"), (account as? [String: Any])?["cloudSync"] as? Bool ?? false)
        _ = try await consent("DELETE")
        _ = try await request("PUT", "/api/account/cloud-sync", token: token, body: ["enabled": false])
    }

    @MainActor private func restoreAccount() async throws {
        guard let original else { return }
        if original.consent { try await grantConsent() }
        _ = try await request("PUT", "/api/account/cloud-sync", token: try await deviceToken(), body: ["enabled": original.cloudSync])
    }

    @MainActor private func deviceToken() async throws -> String {
        if let device { return device }
        let registered = try await request("POST", "/api/devices", body: ["actorId": String(Int64.random(in: 1...Int64.max))])
        let token = try XCTUnwrap((registered as? [String: Any])?["token"] as? String)
        _ = try await request("POST", "/api/account/devices", token: XCTUnwrap(env["E2E_SESSION"]), body: ["deviceToken": token])
        device = token
        return token
    }

    @MainActor private func request(_ method: String, _ path: String, token: String? = nil, body: [String: Any]? = nil) async throws -> Any? {
        var request = URLRequest(url: URL(string: (env["E2E_RELAY"] ?? "http://127.0.0.1:3000") + path)!)
        request.httpMethod = method
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        XCTAssertTrue((200..<300).contains(status), "\(method) \(path) returned \(status): \(String(decoding: data, as: UTF8.self))")
        return (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["data"]
    }

    @MainActor private func keep(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "privacy-\(name)"; attachment.lifetime = .keepAlways; add(attachment)
    }
}
