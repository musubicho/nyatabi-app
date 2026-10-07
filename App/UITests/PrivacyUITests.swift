import XCTest

final class PrivacyUITests: XCTestCase {
    private let env = ProcessInfo.processInfo.environment

    override func setUp() { continueAfterFailure = false }

    @MainActor func testRefusingAIPreservesTheDraftAndStillAllowsManualExpenses() async throws {
        _ = try await consent("DELETE")
        let app = try launch("open-ledger")
        let input = app.textViews.firstMatch
        XCTAssertTrue(input.waitForExistence(timeout: 15))
        input.tap()
        input.typeText("Private receipt draft")
        app.buttons["发送给饭团"].tap()
        let decline = app.buttons["ai-consent-decline"]
        XCTAssertTrue(decline.waitForExistence(timeout: 10))
        decline.tap()
        XCTAssertTrue(decline.waitForNonExistence(timeout: 5))
        XCTAssertEqual(input.value as? String, "Private receipt draft")
        let granted = try await consent("GET")
        XCTAssertFalse(granted)
        app.buttons["记一笔"].firstMatch.tap()
        let amount = app.textFields["金额"]
        XCTAssertTrue(amount.waitForExistence(timeout: 10))
        amount.tap()
        amount.typeText("35")
        let merchant = app.textFields.matching(NSPredicate(format: "placeholderValue == '商户或事项'")).firstMatch
        merchant.tap()
        merchant.typeText("Privacy manual expense")
        app.buttons["保存"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Privacy manual expense"].firstMatch.waitForExistence(timeout: 10))
        keep(app, "manual-after-refusal")
    }

    @MainActor func testSettingsRequiresExplicitConsentAndRevokesItOnTheServer() async throws {
        _ = try await consent("DELETE")
        let app = try launch("open-agent-settings")
        let privacy = app.buttons["settings-privacy"]
        XCTAssertTrue(privacy.waitForExistence(timeout: 15))
        privacy.tap()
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
        app.buttons["privacy-ai-revoke"].tap()
        XCTAssertTrue(review.waitForExistence(timeout: 10))
        let revoked = try await consent("GET")
        XCTAssertFalse(revoked)
        keep(app, "permission-withdrawn")
    }

    @MainActor func testConsentSheetTurnsOnCloudSyncAndSettingsTurnsItOff() async throws {
        _ = try await consent("DELETE")
        let app = try launch("open-agent-settings")
        let privacy = app.buttons["settings-privacy"]
        XCTAssertTrue(privacy.waitForExistence(timeout: 15))
        privacy.tap()
        let setting = app.switches["privacy-cloud-sync"]
        XCTAssertTrue(setting.waitForExistence(timeout: 10))
        XCTAssertEqual(setting.value as? String, "0")
        app.buttons["privacy-ai-allow"].tap()
        let sheetSwitch = app.switches["ai-consent-cloud-sync"]
        XCTAssertTrue(sheetSwitch.waitForExistence(timeout: 10))
        sheetSwitch.switches.firstMatch.tap()
        keep(app, "consent-cloud-sync-on")
        app.buttons["ai-consent-allow"].tap()
        XCTAssertTrue(sheetSwitch.waitForNonExistence(timeout: 10))
        await fulfillment(of: [expectation(for: NSPredicate(format: "value == '1'"), evaluatedWith: setting)], timeout: 10)

        setting.switches.firstMatch.tap()
        let confirm = app.buttons["关闭并从服务器删除"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        keep(app, "cloud-sync-off-confirm")
        confirm.tap()
        await fulfillment(of: [expectation(for: NSPredicate(format: "value == '0'"), evaluatedWith: setting)], timeout: 10)
    }

    @MainActor private func launch(_ route: String) throws -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-debug-fresh", "-debug-seed", "-onboarded", "YES", "-AppleLanguages", "(zh-Hans)",
                               "-relayBaseURL", env["E2E_RELAY"] ?? "http://127.0.0.1:3000",
                               "-account-session", try XCTUnwrap(env["E2E_SESSION"]), "-debug-open", route]
        app.launch()
        return app
    }

    @MainActor private func consent(_ method: String) async throws -> Bool {
        var request = URLRequest(url: URL(string: (env["E2E_RELAY"] ?? "http://127.0.0.1:3000") + "/api/privacy/ai")!)
        request.httpMethod = method
        request.setValue("Bearer \(try XCTUnwrap(env["E2E_SESSION"]))", forHTTPHeaderField: "Authorization")
        let (data, response) = try await URLSession.shared.data(for: request)
        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
        let body = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let status = try XCTUnwrap(body["data"] as? [String: Any])
        return try XCTUnwrap(status["granted"] as? Bool)
    }

    @MainActor private func keep(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "privacy-\(name)"; attachment.lifetime = .keepAlways; add(attachment)
    }
}
