import XCTest

final class BackupUITests: XCTestCase {
    @MainActor func testSettingsShowsBackupAndGatesUnavailableOperations() throws {
        continueAfterFailure = false
        for (language, emptyText, title) in [
            ("en", "No backup has finished uploading yet.", "iCloud Backup"),
            ("zh-Hans", "尚无已上传完成的备份。", "iCloud 备份"),
            ("ja", "アップロードが完了したバックアップはまだありません。", "iCloud バックアップ"),
        ] {
            let app = XCUIApplication()
            app.launchArguments = ["-debug-fresh", "-onboarded", "YES", "-account-signed-out", "-debug-hold-sync", "-relayBaseURL", "http://127.0.0.1:9", "-AppleLanguages", "(\(language))", "-AppleLocale", "en_US"]
            app.launch()
            XCTAssertTrue(app.buttons["home-profile"].waitForExistence(timeout: 20))
            app.buttons["home-profile"].tap()
            XCTAssertTrue(app.buttons["settings-footprint"].waitForExistence(timeout: 10))
            let entry = app.buttons["settings-backup"]
            for _ in 0..<6 where !entry.isHittable { app.swipeUp() }
            XCTAssertTrue(entry.isHittable)
            entry.tap()
            let backup = app.buttons["backup-now"]
            XCTAssertTrue(backup.waitForExistence(timeout: 10))
            XCTAssertFalse(backup.isEnabled)
            XCTAssertTrue(app.staticTexts[emptyText].exists)
            XCTAssertTrue(app.navigationBars[title].exists)
            let screenshot = XCTAttachment(screenshot: app.screenshot())
            screenshot.name = "iCloud Backup - \(language) - signed out"
            screenshot.lifetime = .keepAlways
            add(screenshot)
            app.terminate()
        }
    }
}
