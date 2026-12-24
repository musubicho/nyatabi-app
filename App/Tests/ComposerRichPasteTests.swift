import Lexical
import UIKit
import UniformTypeIdentifiers
import XCTest
@testable import Nyatabi

@MainActor
final class ComposerRichPasteTests: XCTestCase {
    private var pasteboard: UIPasteboard!

    override func setUp() {
        super.setUp()
        pasteboard = UIPasteboard.withUniqueName()
    }

    override func tearDown() {
        UIPasteboard.remove(withName: pasteboard.name)
        super.tearDown()
    }

    private func composer() -> ChatComposerView {
        let composer = ChatComposerView()
        composer.attachmentActions = composer.attachmentMenuActions
        composer.input.pasteboard = pasteboard
        return composer
    }

    private func copy(html: String, plain: String) {
        pasteboard.items = [[UTType.html.identifier: html, UTType.utf8PlainText.identifier: plain]]
    }

    private func paste(into composer: ChatComposerView, plainText: Bool = false) async {
        if plainText { composer.input.pastePlainText(nil) } else { composer.input.paste(nil) }
        await composer.input.pasteTask?.value
    }

    func testPastedHTMLListBecomesAList() async {
        let composer = composer()
        copy(html: "<ul><li>Dotonbori</li><li>Kuromon</li></ul>", plain: "Dotonbori\nKuromon")
        await paste(into: composer)
        XCTAssertEqual(composer.markdown, "- Dotonbori\n- Kuromon")
    }

    func testPastedHTMLKeepsBoldAndLinks() async {
        let composer = composer()
        copy(html: "<p>Budget <b>30k yen</b>, see <a href=\"https://example.com\">guide</a></p>", plain: "Budget 30k yen, see guide")
        await paste(into: composer)
        XCTAssertEqual(composer.markdown, "Budget **30k yen**, see [guide](https://example.com)")
    }

    func testPastedCodeBecomesPlainParagraphs() async {
        let composer = composer()
        copy(html: "<p>use <code>npm</code> then</p><pre><code>line one\nline two</code></pre>", plain: "use npm then\nline one\nline two")
        await paste(into: composer)
        XCTAssertEqual(composer.markdown, "use npm then\nline one\nline two")
    }

    func testFormatsTheComposerDoesNotOfferAreDropped() async {
        let composer = composer()
        copy(html: "<p><u>under</u> <mark>marked</mark> <sup>up</sup></p>", plain: "under marked up")
        await paste(into: composer)
        XCTAssertEqual(composer.markdown, "under marked up")
    }

    func testPlainTextPasteKeepsMarkdownCharactersLiteral() async {
        let composer = composer()
        pasteboard.string = "**not bold** and - not a list"
        await paste(into: composer)
        XCTAssertEqual(composer.text, "**not bold** and - not a list")
    }

    func testPasteAsPlainTextIgnoresFormatting() async {
        let composer = composer()
        copy(html: "<ul><li><b>Dotonbori</b></li></ul>", plain: "Dotonbori")
        await paste(into: composer, plainText: true)
        XCTAssertEqual(composer.markdown, "Dotonbori")
    }

    func testRichPasteUpdatesTheComposer() async {
        let composer = composer()
        var changes = 0
        composer.onTextChange = { _ in changes += 1 }
        copy(html: "<p><b>Osaka</b></p>", plain: "Osaka")
        await paste(into: composer)
        XCTAssertGreaterThan(changes, 0)
        XCTAssertFalse(composer.isBlank)
    }
}
