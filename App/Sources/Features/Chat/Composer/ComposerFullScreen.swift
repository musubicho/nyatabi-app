import UIKit

// Dragging the focused composer's top edge grows it to fill the page below the header, revealing the format bar.
@MainActor
final class ComposerFullScreen {
    enum Release { case close, sheet, fullScreen }

    private weak var composer: ChatComposerView?
    let grabber = ComposerGrabber(frame: .zero)
    let formatBar: ComposerFormatBar
    private let dim = UIView()
    private(set) var grabberHeight: NSLayoutConstraint
    private(set) var formatHeight: NSLayoutConstraint
    private(set) var isFull = false
    private(set) var showsGrabber = false
    private var dragProgress: CGFloat?
    private var dragStart: CGFloat = 0
    private var dragDistance: CGFloat = 1

    init(composer: ChatComposerView) {
        self.composer = composer
        formatBar = ComposerFormatBar(editor: composer.input.editor)
        grabberHeight = grabber.heightAnchor.constraint(equalToConstant: 0)
        formatHeight = formatBar.heightAnchor.constraint(equalToConstant: 0)
        formatBar.clipsToBounds = true
        formatBar.isHidden = true
        grabber.isHidden = true
        formatBar.onChange = { [weak composer] in composer?.update() }
        grabber.onToggle = { [weak self] in self?.set(!(self?.isFull ?? false)) }
        grabber.onPan = { [weak self] in self?.drag($0) }
        dim.backgroundColor = UIColor.black.withAlphaComponent(0.22)
        dim.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        dim.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(collapse)))
    }

    static func release(fromFullScreen: Bool, progress: CGFloat, translation: CGFloat, velocity: CGFloat) -> Release {
        if !fromFullScreen && translation > 0 && (translation > 60 || velocity > 600) && velocity >= 0 { return .close }
        if abs(velocity) > 600 { return velocity < 0 ? .fullScreen : .sheet }
        return progress > 0.5 ? .fullScreen : .sheet
    }

    // Sets the grabber, the format bar and the input height for this pass of ChatComposerView.update().
    func layout(textHeight: CGFloat, expanded: Bool) {
        guard let composer else { return }
        let laidOutInput = composer.editorView.bounds.height
        let laidOutFormat = formatBar.bounds.height
        let canExpand = composer.allowsFullScreen && expanded && composer.isEnabled
        if (isFull || dragProgress != nil) && !canExpand {
            isFull = false
            dragProgress = nil
            dim.removeFromSuperview()
        }
        showsGrabber = canExpand
        grabber.isHidden = !showsGrabber
        grabberHeight.constant = showsGrabber ? ComposerGrabber.height : 0
        grabber.accessibilityLabel = isFull ? String(localized: "Collapse Composer") : String(localized: "Expand Composer")
        let progress = dragProgress ?? (isFull ? 1 : 0)
        formatHeight.constant = 44 * progress
        formatBar.alpha = progress
        formatBar.isHidden = progress == 0
        formatBar.accessibilityElementsHidden = !isFull
        let inline = min(ChatComposerView.maximumInputHeight, max(expanded ? 68 : 44, textHeight))
        let full = fullHeight(inline: inline, laidOutInput: laidOutInput, laidOutFormat: laidOutFormat)
        dragDistance = max(1, full - inline)
        composer.inputHeight.constant = inline + (full - inline) * progress
        composer.input.isScrollEnabled = progress > 0 || textHeight > ChatComposerView.maximumInputHeight
    }

    // The tallest input that keeps the whole composer 8 pt below the page header, with the format bar showing.
    private func fullHeight(inline: CGFloat, laidOutInput: CGFloat, laidOutFormat: CGFloat) -> CGFloat {
        guard let composer, let superview = composer.superview, let host = composer.presenter?.view else { return inline }
        let top = max(host.convert(CGPoint(x: 0, y: host.safeAreaInsets.top), to: superview).y, superview.safeAreaInsets.top) + 8
        let chrome = composer.frame.height - laidOutInput - laidOutFormat
        return max(inline, composer.frame.maxY - top - chrome - 44)
    }

    func refreshFormats() {
        if isFull || dragProgress != nil { formatBar.refresh() }
    }

    @objc func collapse() { set(false) }

    func set(_ value: Bool, animated: Bool = true) {
        guard isFull != value, let composer, let superview = composer.superview else { return }
        guard !value || showsGrabber else { return }
        superview.layoutIfNeeded()
        isFull = value
        if value { showDim(in: superview, below: composer) }
        composer.update()
        settle(animated: animated)
    }

    private func showDim(in superview: UIView, below composer: UIView) {
        guard dim.superview == nil else { return }
        dim.frame = superview.bounds
        dim.alpha = 0
        superview.insertSubview(dim, belowSubview: composer)
        formatBar.refresh()
    }

    private func settle(animated: Bool) {
        guard let composer, let superview = composer.superview else { return }
        let target = isFull
        let changes = {
            self.dim.alpha = target ? 1 : 0
            superview.layoutIfNeeded()
            composer.input.scrollRangeToVisible(composer.input.selectedRange)
        }
        let finish = { (_: Bool) in if !self.isFull { self.dim.removeFromSuperview() } }
        guard animated, composer.window != nil, !UIAccessibility.isReduceMotionEnabled else {
            changes()
            finish(true)
            return
        }
        UIView.animate(springDuration: 0.42, bounce: 0, options: [.beginFromCurrentState], animations: changes, completion: finish)
    }

    private func drag(_ pan: UIPanGestureRecognizer) {
        guard let composer, let superview = composer.superview, showsGrabber else { return }
        let translation = pan.translation(in: superview).y
        switch pan.state {
        case .began:
            dragStart = isFull ? 1 : 0
            showDim(in: superview, below: composer)
            dragProgress = dragStart
        case .changed:
            let progress = min(1, max(0, dragStart - translation / dragDistance))
            dragProgress = progress
            dim.alpha = progress
            composer.update()
            superview.layoutIfNeeded()
        default:
            let progress = dragProgress ?? dragStart
            dragProgress = nil
            let release = Self.release(fromFullScreen: dragStart == 1, progress: progress, translation: translation, velocity: pan.velocity(in: superview).y)
            if release == .close {
                dim.removeFromSuperview()
                composer.focusInput(false)
                return
            }
            isFull = release == .fullScreen
            composer.update()
            settle(animated: true)
        }
    }
}
