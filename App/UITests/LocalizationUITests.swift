import XCTest

final class LocalizationUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    func testWelcomeShowsEnglish() {
        let app = launch(language: "en", locale: "en_US")
        XCTAssertTrue(app.staticTexts["Whether you're traveling or just living, your spending gets recorded and split."].waitForExistence(timeout: 15))
        XCTAssertTrue(app.staticTexts["Travel Together"].exists)
    }

    func testWelcomeShowsJapanese() {
        let app = launch(language: "ja", locale: "ja_JP")
        XCTAssertTrue(app.staticTexts["旅行でも日常でも、お金の記録と割り勘はおまかせ。"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.staticTexts["一緒に旅行"].exists)
    }

    func testWelcomeShowsChineseFromTheSchemeLanguage() {
        let app = launch(language: nil, locale: nil)
        XCTAssertTrue(app.staticTexts["出门旅行还是日常消费，钱都帮你记好、分好。"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.staticTexts["一起旅行"].exists)
    }

    private func launch(language: String?, locale: String?) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-debug-fresh"]
        if let language, let locale { app.launchArguments += ["-AppleLanguages", "(\(language))", "-AppleLocale", locale] }
        app.launch()
        let skip = app.buttons["onboarding-skip"]
        XCTAssertTrue(skip.waitForExistence(timeout: 20), "no onboarding story")
        skip.tap()
        return app
    }
}
