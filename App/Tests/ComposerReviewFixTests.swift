import Lexical
import UIKit
import XCTest
@testable import Nyatabi

@MainActor
final class ComposerReviewFixTests: XCTestCase {
    func testUndoRefreshesThePlaceholderAndSendState() {
        let composer = ChatComposerView()
        var changes: [String] = []
        composer.onTextChange = { changes.append($0) }
        composer.input.insertText("Osaka")
        XCTAssertTrue(composer.hint.isHidden)
        composer.input.undoManager?.undo()
        XCTAssertTrue(composer.isBlank)
        XCTAssertFalse(composer.hint.isHidden)
        XCTAssertEqual(changes.last, "")
        composer.input.undoManager?.redo()
        XCTAssertTrue(composer.hint.isHidden)
        XCTAssertEqual(changes.last, "Osaka")
    }

    func testTurningANestedListOffKeepsEveryItem() {
        let composer = ChatComposerView()
        composer.setMarkdown("- Osaka\n    - Dotonbori\n    - Kuromon\n- Kyoto")
        XCTAssertTrue(composer.text.contains("Kuromon"), composer.text)
        composer.input.selectedRange = NSRange(location: 1, length: 0)
        composer.fullScreen.formatBar.perform(.bulletList)
        XCTAssertEqual(composer.markdown, "Osaka\nDotonbori\nKuromon\nKyoto")
    }

    func testLiteralMarkdownCharactersReachTheBubbleAsTyped() {
        let lines = ["3*1000 yen and 2*500", "- 500 taxi", "# of people", "1. not a list", "> not a quote", "    indented", "path a_b_c and \\n", "---"]
        for line in lines {
            let composer = ChatComposerView()
            composer.text = line
            let sent = composer.markdown
            XCTAssertEqual(ChatText.markdown(sent, color: .label, traits: UITraitCollection()).string
                .replacingOccurrences(of: "\u{00A0}", with: " "), line, sent)
            XCTAssertEqual(MarkdownPlain.text(sent).replacingOccurrences(of: "\u{00A0}", with: " "), line, sent)
            let reopened = ChatComposerView()
            reopened.setMarkdown(sent)
            XCTAssertEqual(reopened.text.replacingOccurrences(of: "\u{00A0}", with: " "), line, sent)
        }
    }

    func testBareWebAddressesBecomeLinksInBubbles() {
        let rendered = ChatText.markdown("map https://example.com/osaka here", color: .white, traits: UITraitCollection(), secondary: .white, link: .white)
        let location = (rendered.string as NSString).range(of: "example.com").location
        XCTAssertNotNil(rendered.attribute(.chatLink, at: location, effectiveRange: nil))
        let group = GroupText.attributed("map https://example.com/osaka here", mentions: [], mine: false)
        let run = group.runs.first { String(group[$0.range].characters).contains("example.com") }
        XCTAssertEqual(run?.link, URL(string: "https://example.com/osaka"))
    }

    func testCopyingAUserBubblePastesBackWithItsFormatting() async {
        defer { UIPasteboard.general.items = [] }
        let bubble = ChatBubbleView(content: .init(text: "**budget** 30k", role: .user))
        bubble.copyText()
        XCTAssertEqual(UIPasteboard.general.string, "budget 30k")
        let composer = ChatComposerView()
        composer.input.pasteboard = .general
        composer.input.paste(nil)
        await composer.input.pasteTask?.value
        XCTAssertEqual(composer.markdown, "**budget** 30k")
    }
}
