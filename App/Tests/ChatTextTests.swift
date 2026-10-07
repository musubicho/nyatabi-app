import UIKit
import XCTest
@testable import Nyatabi

@MainActor
final class ChatTextTests: XCTestCase {
    private let traits = UITraitCollection(preferredContentSizeCategory: .large)

    func testMarkdownKeepsBlocksInOneSelectableString() {
        let text = ChatText.markdown("Intro line\nsame paragraph\n\n- first\n- second\n\n```\nlet a = 1\nlet b = 2\n```\n\n> quoted", color: .label, traits: traits)
        let paragraphs = text.string.components(separatedBy: "\n")
        XCTAssertEqual(paragraphs, ["Intro line\u{2028}same paragraph", "•\tfirst", "•\tsecond", "let a = 1\u{2028}let b = 2", "quoted"])
        XCTAssertEqual(ChatText.copyable(paragraphs[0]), "Intro line\nsame paragraph")
        let code = (text.string as NSString).range(of: "let a = 1")
        XCTAssertEqual(text.attribute(.chatBlock, at: code.location, effectiveRange: nil) as? Int, ChatBlockStyle.code.rawValue)
        let quote = (text.string as NSString).range(of: "quoted")
        XCTAssertEqual(text.attribute(.chatBlock, at: quote.location, effectiveRange: nil) as? Int, ChatBlockStyle.quote.rawValue)
    }

    func testTableRowsAreTabSeparatedWithAHeaderRule() {
        let text = ChatText.markdown("| Item | Yen |\n|---|---:|\n| Hotel | 24000 |", color: .label, traits: traits)
        XCTAssertEqual(text.string, "Item\tYen\nHotel\t24000")
        XCTAssertEqual(text.attribute(.chatBlock, at: 0, effectiveRange: nil) as? Int, ChatBlockStyle.tableHeader.rawValue)
        let style = text.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle
        XCTAssertEqual(style?.tabStops.first?.alignment, .right)
    }

    func testLinksAreKeptForTapping() throws {
        let text = ChatText.markdown("See [docs](https://example.com) now", color: .label, traits: traits)
        let range = (text.string as NSString).range(of: "docs")
        XCTAssertEqual(text.attribute(.chatLink, at: range.location, effectiveRange: nil) as? URL, URL(string: "https://example.com"))
    }

    func testSelectionRectsSpanEveryLineOfAWrappedRange() {
        let view = layout("alpha beta gamma delta epsilon zeta eta theta iota kappa", width: 90)
        let rects = view.rects(for: NSRange(location: 0, length: view.length))
        XCTAssertGreaterThanOrEqual(rects.count, 3)
        XCTAssertEqual(rects.map(\.minY), rects.map(\.minY).sorted())
        XCTAssertLessThan(rects[0].maxY, rects[1].maxY)
    }

    func testHitTestingFindsCaretsAndWords() throws {
        let view = layout("alpha beta gamma delta epsilon zeta", width: 90)
        let first = try XCTUnwrap(view.rects(for: NSRange(location: 0, length: 5)).first)
        XCTAssertEqual(view.wordRange(at: CGPoint(x: first.midX, y: first.midY)), NSRange(location: 0, length: 5))
        XCTAssertEqual(view.offset(at: CGPoint(x: -10, y: first.midY)), 0)
        let second = try XCTUnwrap(view.rects(for: NSRange(location: 0, length: view.length)).dropFirst().first)
        let index = try XCTUnwrap(view.offset(at: CGPoint(x: second.minX + 1, y: second.midY)))
        XCTAssertGreaterThan(index, 5)
        let caret = view.caretRect(at: index, upstream: false)
        XCTAssertEqual(caret.midY, second.midY, accuracy: 2)
        XCTAssertGreaterThanOrEqual(caret.width, 1)
        XCTAssertNil(view.offset(at: CGPoint(x: 9999, y: 9999)).flatMap { $0 > view.length ? $0 : nil })
    }

    func testCopyTurnsLineSeparatorsBackIntoNewlines() {
        let view = layout("```\none\ntwo\n```", width: 200)
        XCTAssertEqual(view.text(in: NSRange(location: 0, length: view.length)), "one\ntwo")
    }

    func testCodeBlockBackgroundAddsPadding() {
        let plain = ChatTextView()
        plain.attributedText = ChatText.markdown("let a = 1", color: .label, traits: traits)
        let code = ChatTextView()
        code.attributedText = ChatText.markdown("```\nlet a = 1\n```", color: .label, traits: traits)
        let plainSize = plain.sizeThatFits(CGSize(width: 300, height: CGFloat.greatestFiniteMagnitude))
        let codeSize = code.sizeThatFits(CGSize(width: 300, height: CGFloat.greatestFiniteMagnitude))
        XCTAssertGreaterThan(codeSize.height, plainSize.height + 8)
        XCTAssertGreaterThan(codeSize.width, plainSize.width)
    }

    func testMeasuringAtAnotherWidthKeepsHitTestingOnTheViewWidth() {
        let view = layout("alpha beta gamma delta epsilon zeta eta theta iota kappa", width: 90)
        let lines = view.rects(for: NSRange(location: 0, length: view.length)).count
        _ = view.sizeThatFits(CGSize(width: 2000, height: CGFloat.greatestFiniteMagnitude))
        XCTAssertEqual(view.rects(for: NSRange(location: 0, length: view.length)).count, lines)
    }

    func testStreamingMoreTextKeepsTheSelection() throws {
        let view = layout("alpha beta", width: 200)
        view.isSelectable = true
        let selection = try XCTUnwrap(view.selection)
        selection.select(NSRange(location: 0, length: 5))
        view.attributedText = ChatText.markdown("alpha beta gamma", color: .label, traits: traits)
        XCTAssertEqual(selection.range, NSRange(location: 0, length: 5))
        view.attributedText = ChatText.markdown("other", color: .label, traits: traits)
        XCTAssertNil(selection.range)
    }

    func testSelectingAnotherBubbleClearsTheFirst() throws {
        let first = layout("alpha beta", width: 200)
        let second = layout("gamma delta", width: 200)
        first.isSelectable = true
        second.isSelectable = true
        try XCTUnwrap(first.selection).select(NSRange(location: 0, length: 5))
        try XCTUnwrap(second.selection).select(NSRange(location: 0, length: 5))
        XCTAssertNil(first.selection?.range)
        XCTAssertEqual(second.selection?.range, NSRange(location: 0, length: 5))
    }

    private func layout(_ markdown: String, width: CGFloat) -> ChatTextView {
        let view = ChatTextView()
        view.attributedText = ChatText.markdown(markdown, color: .label, traits: traits)
        let size = view.sizeThatFits(CGSize(width: width, height: CGFloat.greatestFiniteMagnitude))
        view.frame = CGRect(origin: .zero, size: CGSize(width: width, height: size.height))
        view.layoutIfNeeded()
        return view
    }
}
