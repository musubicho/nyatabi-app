import SwiftUI
import UIKit
import XCTest
@testable import Nyatabi

@MainActor
final class MarkdownBubbleTests: XCTestCase {
    func testPlainTextDropsMarkdownSyntax() {
        let markdown = "# Osaka\n\n- **Dotonbori** night\n1. Kuromon\n> pricey ~~seafood~~ [guide](https://example.com)\nplain *soft* line"
        XCTAssertEqual(MarkdownPlain.text(markdown), "Osaka\n\n• Dotonbori night\n1. Kuromon\npricey seafood guide\nplain soft line")
    }

    func testPlainTextKeepsOrdinaryText() {
        XCTAssertEqual(MarkdownPlain.text("5 - 3 = 2, see you at 8:30"), "5 - 3 = 2, see you at 8:30")
    }

    func testGroupBubbleRendersFormatting() {
        let text = GroupText.attributed("## Tomorrow\n- **8:30** lobby\n> bring ICOCA", mentions: [], mine: false)
        XCTAssertEqual(String(text.characters), "Tomorrow\n• 8:30 lobby\nbring ICOCA")
        let bold = text.runs.first { String(text[$0.range].characters) == "8:30" }
        XCTAssertEqual(bold?.inlinePresentationIntent?.contains(.stronglyEmphasized), true)
    }

    func testGroupMentionsStayHighlightedInsideFormatting() {
        let text = GroupText.attributed("**@Kobayashi** see you", mentions: ["Kobayashi"], mine: false)
        let range = text.range(of: "@Kobayashi")
        XCTAssertNotNil(range)
        XCTAssertEqual(range.map { text[$0].foregroundColor }, .accentColor)
    }

    func testUserBubbleLinksStayReadableOnTheAccentFill() {
        let rendered = ChatText.markdown("see [guide](https://example.com)", color: .white, traits: UITraitCollection(), secondary: .white, link: .white)
        let location = (rendered.string as NSString).range(of: "guide").location
        let attributes = rendered.attributes(at: location, effectiveRange: nil)
        XCTAssertEqual(attributes[.foregroundColor] as? UIColor, .white)
        XCTAssertEqual(attributes[.underlineStyle] as? Int, NSUnderlineStyle.single.rawValue)
    }

    func testUserBubbleHeadingIsBodySized() {
        let traits = UITraitCollection()
        let rendered = ChatText.markdown("# Osaka", color: .white, traits: traits, secondary: .white, link: .white)
        let font = rendered.attribute(.font, at: 0, effectiveRange: nil) as? UIFont
        XCTAssertEqual(font?.pointSize, UIFont.appPreferredFont(forTextStyle: .body, compatibleWith: traits).pointSize)
    }
}
