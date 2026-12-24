import UIKit

final class ChatTextView: UIView {
    private struct Decoration {
        var style: ChatBlockStyle
        var rect: CGRect
    }

    private let contentStorage = NSTextContentStorage()
    private let layoutManager = NSTextLayoutManager()
    private let container = NSTextContainer(size: .zero)
    private var laidOutWidth: CGFloat = -1
    private var decorations: [Decoration] = []
    private var textOrigin = CGPoint.zero
    private lazy var tap = UITapGestureRecognizer(target: self, action: #selector(tapped(_:)))
    private(set) var selection: ChatTextSelection?
    var onCopy: (() -> Void)?
    var quoteColor = UIColor.secondaryLabel.withAlphaComponent(0.5) { didSet { setNeedsDisplay() } }
    var onSelectionEnd: (() -> Void)?

    var attributedText = NSAttributedString() {
        didSet {
            guard !attributedText.isEqual(to: oldValue) else { return }
            let streamed = attributedText.string.hasPrefix(oldValue.string)
            if !streamed { selection?.select(nil) }
            contentStorage.performEditingTransaction {
                contentStorage.textStorage?.setAttributedString(attributedText)
            }
            laidOutWidth = -1
            setNeedsLayout()
            setNeedsDisplay()
        }
    }

    var isSelectable = false {
        didSet {
            guard isSelectable != oldValue else { return }
            selection?.tearDown()
            selection = isSelectable ? ChatTextSelection(textView: self) : nil
        }
    }

    var length: Int { attributedText.length }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        contentMode = .redraw
        container.lineFragmentPadding = 0
        layoutManager.textContainer = container
        if contentStorage.textStorage == nil { contentStorage.textStorage = NSTextStorage() }
        contentStorage.addTextLayoutManager(layoutManager)
        addGestureRecognizer(tap)
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _) in self.setNeedsDisplay() }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func sizeThatFits(_ size: CGSize) -> CGSize {
        layoutText(width: size.width)
        return fittingSize
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        layoutText(width: bounds.width)
        selection?.layoutDidChange()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil { selection?.select(nil) }
    }

    override func draw(_ rect: CGRect) {
        guard let context = UIGraphicsGetCurrentContext() else { return }
        layoutText(width: bounds.width)
        drawDecorations(in: context)
        layoutManager.enumerateTextLayoutFragments(from: layoutManager.documentRange.location, options: [.ensuresLayout]) { fragment in
            let origin = fragment.layoutFragmentFrame.origin
            fragment.draw(at: CGPoint(x: origin.x + textOrigin.x, y: origin.y + textOrigin.y), in: context)
            return true
        }
    }

    func text(in range: NSRange) -> String {
        guard let range = clamped(range) else { return "" }
        return ChatText.copyable(attributedText.attributedSubstring(from: range).string)
    }

    func offset(at point: CGPoint) -> Int? {
        layoutForBounds()
        let local = containerPoint(point)
        let navigation = layoutManager.textSelectionNavigation
        let selections = navigation.textSelections(interactingAt: local, inContainerAt: layoutManager.documentRange.location,
                                                   anchors: [], modifiers: [], selecting: false, bounds: .zero)
        return selections.first?.textRanges.first.map { offset(of: $0.location) }
    }

    func wordRange(at point: CGPoint) -> NSRange? {
        guard let index = offset(at: point), length > 0 else { return nil }
        let string = attributedText.string as NSString
        for candidate in [index, index - 1] where candidate >= 0 && candidate < length {
            let character = string.rangeOfComposedCharacterSequence(at: candidate)
            guard rects(for: character).contains(where: { $0.insetBy(dx: -4, dy: -2).contains(point) }) else { continue }
            if let word = word(around: candidate) { return word }
            let text = string.substring(with: character)
            return text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : character
        }
        return nil
    }

    func rects(for range: NSRange) -> [CGRect] {
        layoutForBounds()
        guard let textRange = textRange(range), !textRange.isEmpty else { return [] }
        var rects: [CGRect] = []
        layoutManager.enumerateTextSegments(in: textRange, type: .selection, options: .rangeNotRequired) { _, rect, _, _ in
            if rect.width > 0 { rects.append(rect.offsetBy(dx: textOrigin.x, dy: textOrigin.y)) }
            return true
        }
        return rects
    }

    func caretRect(at index: Int, upstream: Bool) -> CGRect {
        layoutForBounds()
        guard let location = location(min(max(index, 0), length)) else { return .null }
        var caret = CGRect.null
        let options: NSTextLayoutManager.SegmentOptions = upstream ? [.rangeNotRequired, .upstreamAffinity] : .rangeNotRequired
        layoutManager.enumerateTextSegments(in: NSTextRange(location: location), type: .selection, options: options) { _, rect, _, _ in
            caret = rect
            return false
        }
        guard !caret.isNull else { return .null }
        caret.size.width = max(1, caret.width)
        return caret.offsetBy(dx: textOrigin.x, dy: textOrigin.y)
    }

    func link(at point: CGPoint) -> URL? {
        guard let index = offset(at: point) else { return nil }
        for candidate in [index, index - 1] where candidate >= 0 && candidate < length {
            guard let url = attributedText.attribute(.chatLink, at: candidate, effectiveRange: nil) as? URL,
                  rects(for: NSRange(location: candidate, length: 1)).contains(where: { $0.insetBy(dx: -4, dy: -4).contains(point) })
            else { continue }
            return url
        }
        return nil
    }

    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard gestureRecognizer === tap else { return super.gestureRecognizerShouldBegin(gestureRecognizer) }
        let point = gestureRecognizer.location(in: self)
        return selection?.handlesTap(at: point) == true || link(at: point) != nil
    }

    @objc private func tapped(_ recognizer: UITapGestureRecognizer) {
        let point = recognizer.location(in: self)
        if let selection, selection.tap(at: point) { return }
        if let url = link(at: point) { UIApplication.shared.open(url) }
    }

    private var fittingSize: CGSize {
        let usage = layoutManager.usageBoundsForTextContainer
        var box = CGRect(x: 0, y: 0, width: max(0, usage.maxX), height: max(0, usage.maxY + textOrigin.y))
        for decoration in decorations where decoration.style == .code { box = box.union(decoration.rect) }
        return CGSize(width: ceil(box.maxX), height: ceil(box.maxY))
    }

    // Measuring for SwiftUI lays the text out at other widths; geometry queries must read the drawn layout.
    private func layoutForBounds() {
        if bounds.width > 0 { layoutText(width: bounds.width) }
    }

    private func layoutText(width: CGFloat) {
        guard width > 0, width != laidOutWidth else { return }
        laidOutWidth = width
        container.size = CGSize(width: width, height: .greatestFiniteMagnitude)
        layoutManager.ensureLayout(for: layoutManager.documentRange)
        decorations = blockDecorations(width: width)
        textOrigin = CGPoint(x: 0, y: -min(0, decorations.map(\.rect.minY).min() ?? 0))
        decorations = decorations.map { Decoration(style: $0.style, rect: $0.rect.offsetBy(dx: 0, dy: textOrigin.y)) }
    }

    private func blockDecorations(width: CGFloat) -> [Decoration] {
        var result: [Decoration] = []
        attributedText.enumerateAttribute(.chatBlock, in: NSRange(location: 0, length: length)) { value, range, _ in
            guard let raw = value as? Int, let style = ChatBlockStyle(rawValue: raw), let textRange = textRange(range) else { return }
            var union = CGRect.null
            layoutManager.enumerateTextSegments(in: textRange, type: .standard, options: .rangeNotRequired) { _, rect, _, _ in
                union = union.union(rect)
                return true
            }
            guard !union.isNull else { return }
            let rect: CGRect = switch style {
            case .quote: CGRect(x: 0, y: union.minY, width: 3, height: union.height)
            case .code: CGRect(x: 0, y: union.minY - 6, width: union.maxX + 10, height: union.height + 12)
            case .rule: CGRect(x: 0, y: union.midY, width: width, height: 1 / max(traitCollection.displayScale, 1))
            case .tableHeader: CGRect(x: 0, y: union.maxY + 6, width: width, height: 1 / max(traitCollection.displayScale, 1))
            }
            result.append(Decoration(style: style, rect: rect))
        }
        return result
    }

    private func drawDecorations(in context: CGContext) {
        for decoration in decorations {
            switch decoration.style {
            case .quote:
                quoteColor.setFill()
                UIBezierPath(roundedRect: decoration.rect, cornerRadius: 1.5).fill()
            case .code:
                UIColor.pageBackground.setFill()
                UIBezierPath(roundedRect: decoration.rect, cornerRadius: 10).fill()
            case .rule, .tableHeader:
                UIColor.separator.setFill()
                context.fill(decoration.rect)
            }
        }
    }

    private func word(around index: Int) -> NSRange? {
        guard let location = location(index) else { return nil }
        let caret = NSTextSelection(location, affinity: .downstream)
        let word = layoutManager.textSelectionNavigation.textSelection(for: .word, enclosing: caret)
        guard let range = word.textRanges.first else { return nil }
        let result = NSRange(location: offset(of: range.location), length: offset(of: range.endLocation) - offset(of: range.location))
        guard result.length > 0, NSLocationInRange(index, result) else { return nil }
        let text = (attributedText.string as NSString).substring(with: result)
        return text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : result
    }

    private func containerPoint(_ point: CGPoint) -> CGPoint {
        CGPoint(x: point.x - textOrigin.x, y: point.y - textOrigin.y)
    }

    private func clamped(_ range: NSRange) -> NSRange? {
        let start = min(max(range.location, 0), length)
        let end = min(max(NSMaxRange(range), start), length)
        return end > start ? NSRange(location: start, length: end - start) : nil
    }

    private func location(_ offset: Int) -> NSTextLocation? {
        contentStorage.location(contentStorage.documentRange.location, offsetBy: offset)
    }

    private func offset(of location: NSTextLocation) -> Int {
        contentStorage.offset(from: contentStorage.documentRange.location, to: location)
    }

    private func textRange(_ range: NSRange) -> NSTextRange? {
        guard let start = location(range.location), let end = location(NSMaxRange(range)) else { return nil }
        return NSTextRange(location: start, end: end)
    }
}
