import UIKit

// UIKit offers Look Up, Translate and Share only to a first responder that adopts UITextInput and
// carries a UITextInteraction. Adopting it on the text view itself would bring up the keyboard, and
// a live interaction would add the system's own gestures, so a clear proxy carries one that never begins.
final class ChatTextInputProxy: UIView, UITextInteractionDelegate {
    private weak var selection: ChatTextSelection?
    private weak var textView: ChatTextView?
    weak var inputDelegate: UITextInputDelegate?
    var markedTextStyle: [NSAttributedString.Key: Any]?
    private lazy var stringTokenizer = UITextInputStringTokenizer(textInput: self)

    init(selection: ChatTextSelection, textView: ChatTextView) {
        self.selection = selection
        self.textView = textView
        super.init(frame: textView.bounds)
        autoresizingMask = [.flexibleWidth, .flexibleHeight]
        backgroundColor = .clear
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        accessibilityElementsHidden = true
        let interaction = UITextInteraction(for: .nonEditable)
        interaction.textInput = self
        interaction.delegate = self
        addInteraction(interaction)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    func interactionShouldBegin(_ interaction: UITextInteraction, at point: CGPoint) -> Bool { false }

    override var canBecomeFirstResponder: Bool { textView?.isSelectable == true }

    override func copy(_ sender: Any?) {
        selection?.copySelection()
    }

    override func selectAll(_ sender: Any?) {
        selection?.selectAll()
    }

    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        guard let selection, let textView else { return false }
        guard let range = selection.range else { return action == #selector(selectAll(_:)) && textView.length > 0 }
        switch action {
        case #selector(copy(_:)): return true
        case #selector(selectAll(_:)): return range.length < textView.length
        case #selector(cut(_:)), #selector(paste(_:)), #selector(delete(_:)): return false
        default: return super.canPerformAction(action, withSender: sender)
        }
    }

    func performSelectionChange(_ change: () -> Void) {
        inputDelegate?.selectionWillChange(self)
        change()
        inputDelegate?.selectionDidChange(self)
    }
}

final class ChatTextPosition: UITextPosition {
    let index: Int
    init(_ index: Int) { self.index = index }
}

final class ChatTextRange: UITextRange {
    let range: NSRange
    init(_ range: NSRange) { self.range = range }
    override var start: UITextPosition { ChatTextPosition(range.location) }
    override var end: UITextPosition { ChatTextPosition(NSMaxRange(range)) }
    override var isEmpty: Bool { range.length == 0 }
}

private final class ChatSelectionRect: UITextSelectionRect {
    private let storedRect: CGRect
    private let storedContainsStart: Bool
    private let storedContainsEnd: Bool

    init(rect: CGRect, containsStart: Bool, containsEnd: Bool) {
        storedRect = rect
        storedContainsStart = containsStart
        storedContainsEnd = containsEnd
    }

    override var rect: CGRect { storedRect }
    override var writingDirection: NSWritingDirection { .natural }
    override var containsStart: Bool { storedContainsStart }
    override var containsEnd: Bool { storedContainsEnd }
    override var isVertical: Bool { false }
}

extension ChatTextInputProxy: UITextInput {
    private var length: Int { textView?.length ?? 0 }

    private func index(_ position: UITextPosition) -> Int? { (position as? ChatTextPosition)?.index }

    private func clamped(_ index: Int) -> Int { min(max(index, 0), length) }

    var textInputView: UIView { textView ?? self }

    func text(in range: UITextRange) -> String? {
        guard let range = (range as? ChatTextRange)?.range else { return nil }
        return textView?.text(in: range)
    }

    func replace(_ range: UITextRange, withText text: String) {}

    var selectedTextRange: UITextRange? {
        get { selection?.range.map(ChatTextRange.init) }
        set {
            guard let range = (newValue as? ChatTextRange)?.range, range.length > 0 else { return }
            selection?.select(range)
        }
    }

    var markedTextRange: UITextRange? { nil }
    func setMarkedText(_ markedText: String?, selectedRange: NSRange) {}
    func unmarkText() {}

    var beginningOfDocument: UITextPosition { ChatTextPosition(0) }
    var endOfDocument: UITextPosition { ChatTextPosition(length) }

    func textRange(from fromPosition: UITextPosition, to toPosition: UITextPosition) -> UITextRange? {
        guard let from = index(fromPosition), let to = index(toPosition) else { return nil }
        let start = clamped(min(from, to))
        return ChatTextRange(NSRange(location: start, length: clamped(max(from, to)) - start))
    }

    func position(from position: UITextPosition, offset: Int) -> UITextPosition? {
        guard let index = index(position), index + offset >= 0, index + offset <= length else { return nil }
        return ChatTextPosition(index + offset)
    }

    func position(from position: UITextPosition, in direction: UITextLayoutDirection, offset: Int) -> UITextPosition? {
        switch direction {
        case .left: return self.position(from: position, offset: -offset)
        case .right: return self.position(from: position, offset: offset)
        case .up, .down:
            let caret = caretRect(for: position)
            guard !caret.isNull else { return nil }
            let step = caret.height * CGFloat(offset)
            return closestPosition(to: CGPoint(x: caret.midX, y: direction == .up ? caret.midY - step : caret.midY + step))
        @unknown default: return nil
        }
    }

    func compare(_ position: UITextPosition, to other: UITextPosition) -> ComparisonResult {
        let lhs = index(position) ?? 0
        let rhs = index(other) ?? 0
        return lhs < rhs ? .orderedAscending : lhs > rhs ? .orderedDescending : .orderedSame
    }

    func offset(from: UITextPosition, to toPosition: UITextPosition) -> Int {
        (index(toPosition) ?? 0) - (index(from) ?? 0)
    }

    var tokenizer: UITextInputTokenizer { stringTokenizer }

    func position(within range: UITextRange, farthestIn direction: UITextLayoutDirection) -> UITextPosition? {
        direction == .left || direction == .up ? range.start : range.end
    }

    func characterRange(byExtending position: UITextPosition, in direction: UITextLayoutDirection) -> UITextRange? {
        guard let index = index(position) else { return nil }
        let start = clamped(index)
        return direction == .left || direction == .up
            ? ChatTextRange(NSRange(location: 0, length: start))
            : ChatTextRange(NSRange(location: start, length: length - start))
    }

    func baseWritingDirection(for position: UITextPosition, in direction: UITextStorageDirection) -> NSWritingDirection { .natural }
    func setBaseWritingDirection(_ writingDirection: NSWritingDirection, for range: UITextRange) {}

    func firstRect(for range: UITextRange) -> CGRect {
        guard let range = (range as? ChatTextRange)?.range else { return .null }
        return textView?.rects(for: range).first ?? caretRect(for: ChatTextPosition(range.location))
    }

    func caretRect(for position: UITextPosition) -> CGRect {
        guard let index = index(position), let textView else { return .null }
        let isEnd = selection?.range.map { NSMaxRange($0) == index } ?? false
        return textView.caretRect(at: index, upstream: isEnd)
    }

    func selectionRects(for range: UITextRange) -> [UITextSelectionRect] {
        guard let range = (range as? ChatTextRange)?.range, let rects = textView?.rects(for: range) else { return [] }
        return rects.enumerated().map { offset, rect in
            ChatSelectionRect(rect: rect, containsStart: offset == 0, containsEnd: offset == rects.count - 1)
        }
    }

    func closestPosition(to point: CGPoint) -> UITextPosition? {
        textView?.offset(at: point).map(ChatTextPosition.init)
    }

    func closestPosition(to point: CGPoint, within range: UITextRange) -> UITextPosition? {
        guard let index = (closestPosition(to: point) as? ChatTextPosition)?.index, let range = (range as? ChatTextRange)?.range else { return nil }
        return ChatTextPosition(min(max(index, range.location), NSMaxRange(range)))
    }

    func characterRange(at point: CGPoint) -> UITextRange? {
        guard let textView, let index = textView.offset(at: point), index < length else { return nil }
        return ChatTextRange((textView.attributedText.string as NSString).rangeOfComposedCharacterSequence(at: index))
    }

    var hasText: Bool { length > 0 }
    func insertText(_ text: String) {}
    func deleteBackward() {}
}
