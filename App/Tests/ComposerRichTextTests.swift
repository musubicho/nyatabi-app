import Lexical
import UIKit
import XCTest
@testable import Nyatabi

@MainActor
final class ComposerRichTextTests: XCTestCase {
    private func type(_ text: String, into composer: ChatComposerView) {
        for character in text { composer.input.insertText(String(character)) }
    }

    private func format(_ type: TextFormatType, _ composer: ChatComposerView) {
        composer.input.selectedRange = NSRange(location: 0, length: (composer.input.text as NSString).length)
        composer.input.editor.dispatchCommand(type: .formatText, payload: type)
    }

    func testInlineFormatsExportAsMarkdown() {
        let cases: [(TextFormatType, String)] = [(.bold, "**Osaka**"), (.italic, "*Osaka*"), (.strikethrough, "~~Osaka~~")]
        for (type, expected) in cases {
            let composer = ChatComposerView()
            composer.text = "Osaka"
            format(type, composer)
            XCTAssertEqual(composer.markdown, expected)
        }
    }

    func testTypedShortcutsBecomeFormatting() {
        let cases: [(String, String)] = [
            ("**budget** ok", "**budget** ok"),
            ("*soft* tone", "*soft* tone"),
            ("~~night~~ day", "~~night~~ day"),
            ("- Dotonbori", "- Dotonbori"),
            ("1. Kuromon", "1. Kuromon"),
            ("> pricey", "> pricey"),
            ("# Osaka", "# Osaka"),
        ]
        for (typed, expected) in cases {
            let composer = ChatComposerView()
            type(typed, into: composer)
            XCTAssertEqual(composer.markdown, expected, typed)
        }
    }

    func testTypedShortcutsChangeTheDocumentNotJustTheText() {
        let composer = ChatComposerView()
        type("**budget** ok", into: composer)
        XCTAssertEqual(composer.text, "budget ok")
        let list = ChatComposerView()
        type("- Dotonbori", into: list)
        XCTAssertEqual(list.text, "Dotonbori")
    }

    func testBackticksStayLiteral() {
        let composer = ChatComposerView()
        type("`JR pass` and ```", into: composer)
        XCTAssertEqual(composer.text, "`JR pass` and ```")
        XCTAssertEqual(ChatText.markdown(composer.markdown, color: .label, traits: UITraitCollection()).string, "`JR pass` and ```")
    }

    func testMarkdownRoundTrips() {
        let markdown = "# Osaka 3 days\n\nPlan it under **30k yen**, *slowly*, ~~no night~~.\n\n1. Dotonbori\n2. Universal\n\n- snacks\n- pass\n\n> pricey seafood"
        let composer = ChatComposerView()
        composer.setMarkdown(markdown)
        XCTAssertEqual(composer.markdown, markdown)
    }

    func testCodeIsNotImported() {
        let composer = ChatComposerView()
        composer.setMarkdown("use `code` here")
        XCTAssertEqual(composer.text, "use `code` here")
    }

    func testPlainTextKeepsMarkdownCharactersLiteral() {
        let composer = ChatComposerView()
        composer.text = "5 * 3 = 15\n**not bold**"
        XCTAssertEqual(composer.text, "5 * 3 = 15\n**not bold**")
        XCTAssertFalse(composer.isBlank)
    }

    func testBlankIgnoresEmptyBlocks() {
        let composer = ChatComposerView()
        XCTAssertTrue(composer.isBlank)
        type("- ", into: composer)
        XCTAssertTrue(composer.isBlank)
        type("x", into: composer)
        XCTAssertFalse(composer.isBlank)
    }

    func testSendsMarkdown() {
        let composer = ChatComposerView()
        var sent: String?
        composer.onSend = { sent = $0 }
        type("- Dotonbori", into: composer)
        composer.submit()
        XCTAssertEqual(sent, "- Dotonbori")
    }

    func testStaysOnTextKit2() {
        let composer = ChatComposerView()
        type("**a** - b\n> c", into: composer)
        composer.setMarkdown("# h\n\n- x")
        XCTAssertNotNil(composer.input.textLayoutManager)
    }
}
