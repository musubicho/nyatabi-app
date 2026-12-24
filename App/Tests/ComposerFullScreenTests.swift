import XCTest
@testable import Nyatabi

@MainActor
final class ComposerFullScreenTests: XCTestCase {
    func testGrabberReleaseDecidesWhereTheSheetSettles() {
        typealias Full = ComposerFullScreen
        XCTAssertEqual(Full.release(fromFullScreen: false, progress: 0, translation: 80, velocity: 100), .close)
        XCTAssertEqual(Full.release(fromFullScreen: false, progress: 0, translation: 20, velocity: 700), .close)
        XCTAssertEqual(Full.release(fromFullScreen: false, progress: 0.6, translation: -200, velocity: -100), .fullScreen)
        XCTAssertEqual(Full.release(fromFullScreen: false, progress: 0.3, translation: -80, velocity: -100), .sheet)
        XCTAssertEqual(Full.release(fromFullScreen: false, progress: 0.2, translation: -40, velocity: -800), .fullScreen)
        XCTAssertEqual(Full.release(fromFullScreen: true, progress: 0.4, translation: 120, velocity: 0), .sheet)
        XCTAssertEqual(Full.release(fromFullScreen: true, progress: 0.8, translation: 40, velocity: 900), .sheet)
        XCTAssertEqual(Full.release(fromFullScreen: true, progress: 0.8, translation: 40, velocity: 0), .fullScreen)
    }

    private func composer(_ text: String) -> ChatComposerView {
        let composer = ChatComposerView()
        composer.text = text
        composer.input.selectedRange = NSRange(location: 0, length: (text as NSString).length)
        return composer
    }

    func testFormatBarAppliesInlineFormats() {
        let cases: [(ComposerFormatBar.Item, String)] = [(.bold, "**Osaka**"), (.italic, "*Osaka*"), (.strikethrough, "~~Osaka~~")]
        for (item, expected) in cases {
            let composer = composer("Osaka")
            composer.fullScreen.formatBar.perform(item)
            XCTAssertEqual(composer.markdown, expected)
            XCTAssertTrue(composer.fullScreen.formatBar.active.contains(item))
        }
    }

    func testFormatBarTurnsTheBlockIntoAHeadingQuoteOrList() {
        let cases: [(ComposerFormatBar.Item, String)] = [(.heading, "# Osaka"), (.quote, "> Osaka"), (.bulletList, "- Osaka"), (.numberedList, "1. Osaka")]
        for (item, expected) in cases {
            let composer = composer("Osaka")
            composer.fullScreen.formatBar.perform(item)
            XCTAssertEqual(composer.markdown, expected, "\(item)")
            XCTAssertEqual(composer.fullScreen.formatBar.active, [item])
        }
    }

    func testTappingAnActiveBlockFormatTurnsItBackIntoAParagraph() {
        for item in [ComposerFormatBar.Item.heading, .quote, .bulletList, .numberedList] {
            let composer = composer("Osaka")
            composer.fullScreen.formatBar.perform(item)
            composer.fullScreen.formatBar.perform(item)
            XCTAssertEqual(composer.markdown, "Osaka", "\(item)")
            XCTAssertTrue(composer.fullScreen.formatBar.active.isEmpty)
        }
    }

    func testOnlyChatSurfacesOfferTheGrabber() {
        let composer = ChatComposerView()
        XCTAssertFalse(composer.allowsFullScreen)
        composer.allowsFullScreen = true
        XCTAssertFalse(composer.fullScreen.showsGrabber, "the grabber shows only while the composer is focused")
    }
}
