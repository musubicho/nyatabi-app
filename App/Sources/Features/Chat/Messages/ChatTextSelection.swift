import UIKit

@MainActor
final class ChatTextSelection: NSObject, UIGestureRecognizerDelegate, UITextSelectionDisplayInteractionDelegate, @preconcurrency UIEditMenuInteractionDelegate {
    private struct Drag {
        var isStart: Bool
        var anchor: CGPoint
        var touch: CGPoint
    }

    private static weak var current: ChatTextSelection?
    private weak var textView: ChatTextView?
    private var proxy: ChatTextInputProxy!
    private var display: UITextSelectionDisplayInteraction!
    private var editMenu: UIEditMenuInteraction!
    private let longPress = UILongPressGestureRecognizer()
    private let grab = HandleGrabRecognizer()
    private let outsideTap = UITapGestureRecognizer()
    private var loupe: UITextLoupeSession?
    private var pressedWord: NSRange?
    private var drag: Drag?
    private var menuRect = CGRect.zero
    private var isMenuVisible = false
    private var menuDismissedAt: TimeInterval = 0
    private(set) var range: NSRange?

    var isDragging: Bool { drag != nil }

    init(textView: ChatTextView) {
        self.textView = textView
        super.init()
        proxy = ChatTextInputProxy(selection: self, textView: textView)
        textView.insertSubview(proxy, at: 0)
        display = UITextSelectionDisplayInteraction(textInput: proxy, delegate: self)
        textView.addInteraction(display)
        editMenu = UIEditMenuInteraction(delegate: self)
        proxy.addInteraction(editMenu)
        longPress.addTarget(self, action: #selector(pressed(_:)))
        longPress.minimumPressDuration = 0.3
        longPress.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
        longPress.delegate = self
        textView.addGestureRecognizer(longPress)
        grab.selection = self
        // Keeps a knob that lies over a link or a button from tapping it.
        grab.delaysTouchesBegan = true
        grab.delegate = self
        outsideTap.addTarget(self, action: #selector(tappedOutside))
        outsideTap.cancelsTouchesInView = false
        outsideTap.delegate = self
    }

    func tearDown() {
        select(nil)
        proxy.removeFromSuperview()
        display.view?.removeInteraction(display)
        longPress.view?.removeGestureRecognizer(longPress)
        grab.view?.removeGestureRecognizer(grab)
        outsideTap.view?.removeGestureRecognizer(outsideTap)
    }

    func select(_ new: NSRange?) {
        let new = new.flatMap { $0.length > 0 ? $0 : nil }
        guard new != range else { return }
        if new != nil, let other = Self.current, other !== self { other.select(nil) }
        if new != nil { Self.current = self }
        proxy.performSelectionChange { range = new }
        updateDisplay()
        guard new == nil else { return }
        hideMenu()
        endLoupe()
        if proxy.isFirstResponder { proxy.resignFirstResponder() }
        DispatchQueue.main.async { [weak textView] in
            if textView?.selection?.range == nil { textView?.onSelectionEnd?() }
        }
    }

    func selectAll() {
        guard let textView, textView.length > 0 else { return }
        select(NSRange(location: 0, length: textView.length))
        DispatchQueue.main.async { [weak self] in self?.presentMenu() }
    }

    func copySelection() {
        guard let textView, let range else { return }
        UIPasteboard.general.string = textView.text(in: range)
        textView.onCopy?()
    }

    func layoutDidChange() {
        if range != nil { updateDisplay() }
    }

    func handlesTap(at point: CGPoint) -> Bool { range != nil }

    func tap(at point: CGPoint) -> Bool {
        guard let textView, let range else { return false }
        if textView.rects(for: range).contains(where: { $0.contains(point) }) {
            // A touch dismisses the edit menu before the tap reaches us, so a recent dismissal means it was showing.
            let wasShowing = isMenuVisible || CACurrentMediaTime() - menuDismissedAt < 0.4
            if wasShowing { hideMenu() } else { presentMenu() }
        } else {
            select(nil)
        }
        return true
    }

    private func updateDisplay() {
        guard let textView, range != nil, let window = textView.window else {
            display.isActivated = false
            grab.view?.removeGestureRecognizer(grab)
            outsideTap.view?.removeGestureRecognizer(outsideTap)
            return
        }
        display.isActivated = true
        display.setNeedsSelectionUpdate()
        display.layoutManagedSubviews()
        display.highlightView.isUserInteractionEnabled = false
        display.handleViews.forEach { $0.isUserInteractionEnabled = false }
        // The knobs reach outside the text view, where a sibling would win the hit test; the window sees every touch.
        if grab.view !== window {
            grab.view?.removeGestureRecognizer(grab)
            window.addGestureRecognizer(grab)
        }
        if outsideTap.view !== window {
            outsideTap.view?.removeGestureRecognizer(outsideTap)
            window.addGestureRecognizer(outsideTap)
        }
    }

    @objc private func tappedOutside() { select(nil) }

    @objc private func pressed(_ recognizer: UILongPressGestureRecognizer) {
        guard let textView else { return }
        let point = recognizer.location(in: textView)
        switch recognizer.state {
        case .began:
            guard let word = textView.wordRange(at: point) else { return }
            pressedWord = word
            hideMenu()
            select(word)
            beginLoupe(at: point, widget: nil)
            moveLoupe(to: point, isStart: false)
        case .changed:
            guard let word = pressedWord, let index = textView.offset(at: point) else { return }
            let lower = min(word.location, index)
            select(NSRange(location: lower, length: max(NSMaxRange(word), index) - lower))
            moveLoupe(to: point, isStart: index < word.location)
        case .ended, .cancelled, .failed:
            endLoupe()
            guard pressedWord != nil else { return }
            pressedWord = nil
            presentMenu()
        default:
            break
        }
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard gestureRecognizer === longPress, let textView else { return true }
        return textView.wordRange(at: gestureRecognizer.location(in: textView)) != nil
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        guard let textView else { return true }
        let onHandle = handle(at: touch.location(in: textView)) != nil
        if gestureRecognizer === grab { return onHandle }
        // A touch outside dismisses the edit menu before it gets here, so a menu still showing means the touch is on it.
        if gestureRecognizer === outsideTap { return !isMenuVisible && !onHandle && touch.view?.isDescendant(of: textView) != true }
        return true
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        gestureRecognizer === outsideTap
    }

    private func handle(at point: CGPoint) -> Bool? {
        guard let textView, range != nil, display.isActivated else { return nil }
        let candidates = display.handleViews.compactMap { handle -> (isStart: Bool, distance: CGFloat)? in
            guard !handle.isHidden else { return nil }
            let rect = handle.convert(handle.bounds, to: textView)
            guard rect.insetBy(dx: -22, dy: -22).contains(point) else { return nil }
            return (handle.direction.contains(.leading), hypot(point.x - rect.midX, point.y - rect.midY))
        }
        return candidates.min { $0.distance < $1.distance }?.isStart
    }

    fileprivate func beginDrag(_ touch: UITouch) -> Bool {
        guard drag == nil, let textView, let range, let isStart = handle(at: touch.location(in: textView)) else { return false }
        let caret = textView.caretRect(at: isStart ? range.location : NSMaxRange(range), upstream: !isStart)
        guard !caret.isNull else { return false }
        let location = touch.location(in: textView)
        drag = Drag(isStart: isStart, anchor: CGPoint(x: caret.midX, y: caret.midY), touch: location)
        hideMenu()
        let widget = display.handleViews.first { $0.direction.contains(isStart ? .leading : .trailing) }
        beginLoupe(at: location, widget: widget)
        return true
    }

    fileprivate func moveDrag(_ touch: UITouch) {
        guard let drag, let textView, let range else { return }
        autoscroll(touch)
        let location = touch.location(in: textView)
        let point = CGPoint(x: drag.anchor.x + location.x - drag.touch.x, y: drag.anchor.y + location.y - drag.touch.y)
        guard let index = textView.offset(at: point) else { return }
        let string = textView.attributedText.string as NSString
        let end = NSMaxRange(range)
        if drag.isStart {
            let start = min(index, string.rangeOfComposedCharacterSequence(at: end - 1).location)
            select(NSRange(location: start, length: end - start))
        } else {
            let minimumEnd = NSMaxRange(string.rangeOfComposedCharacterSequence(at: range.location))
            select(NSRange(location: range.location, length: max(index, minimumEnd) - range.location))
        }
        moveLoupe(to: location, isStart: drag.isStart)
    }

    fileprivate func endDrag() {
        guard drag != nil else { return }
        drag = nil
        endLoupe()
        presentMenu()
    }

    private func autoscroll(_ touch: UITouch) {
        var view = textView?.superview
        while let current = view, !(current is UIScrollView) { view = current.superview }
        guard let scroll = view as? UIScrollView, scroll.isScrollEnabled else { return }
        let inset = scroll.adjustedContentInset
        let maxOffset = scroll.contentSize.height - scroll.bounds.height + inset.bottom
        guard maxOffset > -inset.top else { return }
        let y = touch.location(in: scroll).y - scroll.contentOffset.y
        let step: CGFloat = y < inset.top + 44 ? -12 : y > scroll.bounds.height - inset.bottom - 44 ? 12 : 0
        guard step != 0 else { return }
        scroll.contentOffset.y = min(max(scroll.contentOffset.y + step, -inset.top), maxOffset)
    }

    private func beginLoupe(at point: CGPoint, widget: UIView?) {
        guard let textView, textView.window != nil else { return }
        loupe?.invalidate()
        loupe = UITextLoupeSession.begin(at: point, fromSelectionWidgetView: widget, in: textView)
    }

    private func moveLoupe(to point: CGPoint, isStart: Bool) {
        guard let textView, let range else { return }
        let caret = textView.caretRect(at: isStart ? range.location : NSMaxRange(range), upstream: !isStart)
        loupe?.move(to: point, withCaretRect: caret, trackingCaret: !caret.isNull)
    }

    private func endLoupe() {
        loupe?.invalidate()
        loupe = nil
    }

    private func presentMenu() {
        // Presenting for a view outside a window makes UIKit keep the view alive for good.
        guard let textView, let range, textView.window != nil, proxy.isFirstResponder || proxy.becomeFirstResponder() else { return }
        let rects = textView.rects(for: range)
        guard let first = rects.first else { return }
        menuRect = rects.dropFirst().reduce(first) { $0.union($1) }
        if isMenuVisible {
            editMenu.updateVisibleMenuPosition(animated: false)
            return
        }
        isMenuVisible = true
        let source = textView.convert(CGPoint(x: menuRect.midX, y: menuRect.midY), to: proxy)
        editMenu.presentEditMenu(with: UIEditMenuConfiguration(identifier: nil, sourcePoint: source))
    }

    private func hideMenu() {
        guard isMenuVisible else { return }
        editMenu.dismissMenu()
    }

    func editMenuInteraction(_ interaction: UIEditMenuInteraction, menuFor configuration: UIEditMenuConfiguration,
                             suggestedActions: [UIMenuElement]) -> UIMenu? {
        UIMenu(children: Self.readOnly(suggestedActions))
    }

    func editMenuInteraction(_ interaction: UIEditMenuInteraction, targetRectFor configuration: UIEditMenuConfiguration) -> CGRect {
        textView.map { $0.convert(menuRect, to: interaction.view) } ?? .null
    }

    func editMenuInteraction(_ interaction: UIEditMenuInteraction, willDismissMenuFor configuration: UIEditMenuConfiguration,
                             animator: any UIEditMenuInteractionAnimating) {
        isMenuVisible = false
        menuDismissedAt = CACurrentMediaTime()
    }

    private static func readOnly(_ elements: [UIMenuElement]) -> [UIMenuElement] {
        let editing: Set<Selector> = [
            #selector(UIResponderStandardEditActions.cut(_:)), #selector(UIResponderStandardEditActions.paste(_:)),
            #selector(UIResponderStandardEditActions.delete(_:)), #selector(UIResponderStandardEditActions.pasteAndMatchStyle(_:)),
        ]
        return elements.compactMap { element in
            if let command = element as? UICommand, editing.contains(command.action) { return nil }
            if let menu = element as? UIMenu {
                let children = readOnly(menu.children)
                return children.isEmpty ? nil : menu.replacingChildren(children)
            }
            return element
        }
    }
}

// Drives the drag from touches rather than action messages: a context menu interaction under the
// touch holds action messages back until the finger lifts on iOS 18, while touches keep arriving.
private final class HandleGrabRecognizer: UIGestureRecognizer {
    weak var selection: ChatTextSelection?
    private var tracked: UITouch?

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesBegan(touches, with: event)
        if tracked != nil {
            touches.forEach { ignore($0, for: event) }
            return
        }
        guard let touch = touches.first, selection?.beginDrag(touch) == true else {
            state = .failed
            return
        }
        tracked = touch
        state = .began
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesMoved(touches, with: event)
        guard let tracked, touches.contains(tracked) else { return }
        selection?.moveDrag(tracked)
        state = .changed
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesEnded(touches, with: event)
        guard let tracked, touches.contains(tracked) else { return }
        state = .ended
        selection?.endDrag()
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesCancelled(touches, with: event)
        guard let tracked, touches.contains(tracked) else { return }
        state = .cancelled
        selection?.endDrag()
    }

    // Only an owned drag blocks scrolling; a rejected touch can leave this recognizer possible.
    override func canPrevent(_ preventedGestureRecognizer: UIGestureRecognizer) -> Bool {
        selection?.isDragging == true
    }

    override func canBePrevented(by preventingGestureRecognizer: UIGestureRecognizer) -> Bool {
        selection?.isDragging == true ? false : super.canBePrevented(by: preventingGestureRecognizer)
    }

    override func reset() {
        super.reset()
        tracked = nil
        selection?.endDrag()
    }
}
