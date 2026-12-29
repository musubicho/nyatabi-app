import SwiftUI
import UIKit

// Three dots that lift in turn. The bubble, the group chat's typing row and a drafting card's header share them.
final class TypingDotsView: UIView {
    private let dots = (0..<3).map { _ in CALayer() }
    private let side: CGFloat
    private let pitch: CGFloat
    var color: UIColor = .secondaryLabel { didSet { updateColors() } }

    init(side: CGFloat = 7, pitch: CGFloat = 12) {
        self.side = side
        self.pitch = pitch
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        for (index, dot) in dots.enumerated() {
            dot.frame = CGRect(x: CGFloat(index) * pitch, y: 0, width: side, height: side)
            dot.cornerRadius = side / 2
            layer.addSublayer(dot)
        }
        updateColors()
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _) in self.updateColors() }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var intrinsicContentSize: CGSize { CGSize(width: pitch * 2 + side, height: side) }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil { animate() }
    }

    private func updateColors() {
        dots.forEach { $0.backgroundColor = color.resolvedColor(with: traitCollection).cgColor }
    }

    private func animate() {
        guard !UIAccessibility.isReduceMotionEnabled else {
            dots.forEach { $0.removeAllAnimations(); $0.opacity = 0.5 }
            return
        }
        let period = 1.2
        let steps = 12
        let lifts = (0...steps).map { sin(Double($0) / Double(steps) * .pi) } + [0]
        let times = (0...steps).map { NSNumber(value: 0.25 * Double($0) / Double(steps)) } + [1]
        for (index, dot) in dots.enumerated() {
            let opacity = CAKeyframeAnimation(keyPath: "opacity")
            opacity.values = lifts.map { 0.25 + 0.75 * $0 }
            opacity.keyTimes = times
            let lift = CAKeyframeAnimation(keyPath: "transform.translation.y")
            lift.values = lifts.map { -3 * side / 7 * $0 }
            lift.keyTimes = times
            let group = CAAnimationGroup()
            group.animations = [opacity, lift]
            group.duration = period
            group.repeatCount = .infinity
            // Phase comes from the clock, so the morph's copy of the bubble bounces in step with the one it covers.
            group.timeOffset = (CACurrentMediaTime() - 0.15 * Double(index)).truncatingRemainder(dividingBy: period)
            dot.opacity = 0.25
            dot.add(group, forKey: "lift")
        }
    }
}

// The reply's waiting state: the dots alone while the model thinks; with what it is doing, and for a script its steps, while it works.
// A card that opens from it grows out of this bubble (morph).
final class TypingBubbleView: UIView {
    static let height: CGFloat = 33
    // The words a drafting card's header shows are drawn exactly like this, so the morph can hand them over without a switch.
    static let titleStyle = RasterTextView.Style(textStyle: .footnote, color: .secondaryLabel)
    let dots = TypingDotsView()
    let title = RasterTextView()
    private let meta = UILabel()
    private let chevron = UIImageView()
    private let detail = UILabel()
    private let steps = UIStackView()
    private let column = UIStackView()
    private var progress: AgentProgress?
    private var baseTitle: String?
    private var ticker: Timer?
    private var onToggle: (() -> Void)?
    // Without text the column is empty and the bubble is the dots alone.
    private lazy var columnLead = column.leadingAnchor.constraint(equalTo: dots.trailingAnchor)
    // The first line centers on the dots: its inset is half of what the line leaves of a lone bubble's height.
    private lazy var columnTop = column.topAnchor.constraint(equalTo: topAnchor)
    private lazy var columnBottom = column.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor)
    private lazy var hug = bottomAnchor.constraint(equalTo: column.bottomAnchor)

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .cardBackground
        layer.cornerRadius = Self.height / 2
        layer.cornerCurve = .continuous
        layer.borderWidth = 1
        clipsToBounds = true
        meta.font = .appPreferredFont(forTextStyle: .footnote).monospacedDigits
        meta.adjustsFontForContentSizeCategory = true
        meta.textColor = .tertiaryLabel
        chevron.tintColor = .tertiaryLabel
        chevron.preferredSymbolConfiguration = UIImage.SymbolConfiguration(textStyle: .caption2, scale: .small)
        chevron.setContentHuggingPriority(.required, for: .horizontal)
        detail.font = .appPreferredFont(forTextStyle: .footnote)
        detail.adjustsFontForContentSizeCategory = true
        detail.textColor = .secondaryLabel
        detail.numberOfLines = 0
        steps.axis = .vertical
        steps.spacing = Spacing.xs + 2
        let metaRow = UIStackView(arrangedSubviews: [meta, chevron])
        metaRow.spacing = 2
        metaRow.alignment = .center
        column.axis = .vertical
        column.alignment = .leading
        column.spacing = 2
        for view in [title, metaRow, detail, steps] as [UIView] { column.addArrangedSubview(view) }
        column.setCustomSpacing(Spacing.s, after: detail)
        column.setCustomSpacing(Spacing.s, after: metaRow)
        dots.setContentHuggingPriority(.required, for: .horizontal)
        for view in [dots, column] as [UIView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        // The dots sit where a lone bubble has them, centered on the first line, so the bubble widens around them.
        let collapsed = column.widthAnchor.constraint(equalToConstant: 0)
        collapsed.priority = .defaultLow
        // The bubble hugs its text, never shorter than the lone dots.
        hug.priority = .defaultHigh
        NSLayoutConstraint.activate([
            heightAnchor.constraint(greaterThanOrEqualToConstant: Self.height),
            dots.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            dots.centerYAnchor.constraint(equalTo: topAnchor, constant: Self.height / 2),
            columnLead,
            column.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            columnTop,
            columnBottom,
            collapsed,
            hug,
        ])
        updateBorder()
        updateInsets()
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _) in self.updateBorder() }
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (self: Self, _) in self.updateInsets() }
        addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(toggle)))
        isAccessibilityElement = true
        show(title: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        updateTicker()
    }

    private func updateInsets() {
        let inset = max(Spacing.xs, ((Self.height - ceil(RasterTextView.font(Self.titleStyle, for: traitCollection).lineHeight)) / 2).rounded())
        columnTop.constant = inset
        columnBottom.constant = -inset
        hug.constant = inset
    }

    private func updateBorder() {
        layer.borderColor = ChatCardView.borderColor(traitCollection)
    }

    func show(_ status: AgentStatus, expanded: Bool = false, onToggle: (() -> Void)? = nil) {
        switch status {
        case .thinking, .drafting:
            show(title: nil)
        case .compacting:
            // Summarizing a long chat is housekeeping; to the user it only reads as a slow reply, so they see the agent thinking.
            show(title: DeveloperMode.isEnabled ? String(localized: "Tidying up earlier messages") : nil)
        case .reconnecting:
            show(title: String(localized: "Can't reach the server. Retrying"), warning: true)
        case .working(let text, let progress):
            // The label says what is being done; a script's steps, counts and timer are for developers.
            show(title: text, progress: DeveloperMode.isEnabled ? progress : nil, expanded: expanded, onToggle: onToggle)
        }
    }

    func show(title text: String?, detail note: String? = nil, warning: Bool = false, progress: AgentProgress? = nil, expanded: Bool = false,
              onToggle: (() -> Void)? = nil) {
        baseTitle = text
        self.progress = progress
        self.onToggle = progress?.steps.isEmpty == false ? onToggle : nil
        dots.color = warning ? .kin : .secondaryLabel
        title.isHidden = text == nil
        column.isHidden = text == nil
        columnLead.constant = text == nil ? 0 : Spacing.s
        detail.text = note
        detail.isHidden = note == nil
        chevron.image = UIImage(systemName: expanded ? "chevron.up" : "chevron.down")
        chevron.isHidden = self.onToggle == nil
        meta.superview?.isHidden = progress == nil
        steps.arrangedSubviews.forEach { $0.removeFromSuperview() }
        if expanded, let progress { progress.steps.map(Self.row).forEach(steps.addArrangedSubview) }
        steps.isHidden = steps.arrangedSubviews.isEmpty
        accessibilityTraits = self.onToggle == nil ? [] : .button
        refresh()
        updateTicker()
    }

    @objc private func toggle() {
        onToggle?()
    }

    private func updateTicker() {
        let ticks = window != nil && progress != nil
        guard ticks != (ticker != nil) else { return }
        ticker?.invalidate()
        ticker = ticks ? Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        } : nil
    }

    private func refresh() {
        var text = baseTitle
        if let progress {
            let seconds = max(0, Int(Date().timeIntervalSince(progress.startedAt)))
            let (index, total) = progress.position
            meta.text = total.map { String(localized: "Step \(index) of \($0) · \(seconds)s") } ?? String(localized: "Step \(index) · \(seconds)s")
            // A script that runs long between calls says it is still at it, so the wait doesn't read as stuck.
            if seconds >= 10, !progress.steps.contains(where: { $0.state == .running }) { text = String(localized: "Still working") }
        }
        title.show(text, style: Self.titleStyle)
        accessibilityLabel = [text ?? String(localized: "Typing"), progress == nil ? nil : meta.text, detail.text].compactMap { $0 }.joined(separator: ", ")
    }

    private static func row(_ step: AgentStep) -> UIView {
        let mark: UIView
        switch step.state {
        case .running:
            mark = TypingDotsView(side: 4, pitch: 6)
        case .done, .failed:
            let image = UIImageView(image: UIImage(systemName: step.state == .done ? "checkmark" : "xmark"))
            image.preferredSymbolConfiguration = UIImage.SymbolConfiguration(textStyle: .caption1, scale: .small)
            image.tintColor = step.state == .done ? .matcha : .tertiaryLabel
            mark = image
        }
        let markColumn = UIView()
        mark.translatesAutoresizingMaskIntoConstraints = false
        markColumn.addSubview(mark)
        let label = UILabel()
        label.font = .appPreferredFont(forTextStyle: .footnote)
        label.adjustsFontForContentSizeCategory = true
        label.textColor = step.state == .failed ? .secondaryLabel : .label
        label.text = step.title
        label.numberOfLines = 0
        let count = UILabel()
        count.font = .appPreferredFont(forTextStyle: .footnote).monospacedDigits
        count.adjustsFontForContentSizeCategory = true
        count.textColor = .tertiaryLabel
        count.text = step.count.map { String(localized: "\($0) rows") }
        count.setContentHuggingPriority(.required, for: .horizontal)
        let row = UIStackView(arrangedSubviews: [markColumn, label, count])
        row.spacing = Spacing.s
        row.alignment = .firstBaseline
        NSLayoutConstraint.activate([
            markColumn.widthAnchor.constraint(equalToConstant: 16),
            markColumn.heightAnchor.constraint(equalTo: label.heightAnchor),
            mark.centerXAnchor.constraint(equalTo: markColumn.centerXAnchor),
            mark.centerYAnchor.constraint(equalTo: label.firstBaselineAnchor, constant: -label.font.xHeight / 2),
        ])
        return row
    }

    // The bubble as it looked when the card's first frame arrived, in the list's space: its frame, its dots, and its words' bitmap.
    struct Origin {
        let frame: CGRect
        let dots: CGRect
        let dotsColor: UIColor
        let text: String?
        let glyphs: UIImage?
        let color: UIColor?
        let ink: CGRect
    }

    // Taken before the list swaps the bubble's cell for the card.
    static func capture(_ bubble: TypingBubbleView, in container: UIView) -> Origin {
        let title = bubble.title
        return Origin(frame: bubble.convert(bubble.bounds, to: container), dots: bubble.dots.convert(bubble.dots.bounds, to: container),
                      dotsColor: bubble.dots.color, text: title.isHidden ? nil : title.text, glyphs: title.isHidden ? nil : title.glyphs,
                      color: title.color, ink: title.convert(title.inkFrame, to: container))
    }

    static func morph(from origin: Origin, into cell: UICollectionViewCell, in container: UIView, alongside: @escaping () -> Void,
                      done: @escaping () -> Void) {
        guard let card = cell.firstSubview(of: ChatCardView.self) else {
            done()
            return alongside()
        }
        let shell = TypingBubbleView(frame: origin.frame)
        shell.layer.zPosition = 1
        shell.dots.alpha = 0
        container.addSubview(shell)
        // The draft cell swaps its content view when the first frame arrives, so hide the whole content, not one card.
        cell.contentView.alpha = 0
        cell.layoutIfNeeded()
        // The dots and words travel to the header's own: live dots on the shared clock, and the very bitmap the header draws, so both
        // land on what the header shows and stay there as the card appears.
        let header = cell.firstSubview(of: CardHeaderView.self)
        let dots = TypingDotsView()
        dots.color = origin.dotsColor
        dots.frame = origin.dots
        var travels: [(view: UIView, to: CGRect?, color: UIColor?)] = [(dots, header.map { $0.dotsView.convert($0.dotsView.bounds, to: container) }, nil)]
        if let glyphs = origin.glyphs, let color = origin.color {
            let words = RasterTextView.copy(glyphs: glyphs, color: color)
            words.frame = origin.ink
            let label = header?.label
            // The header draws the same words in the same font; anything else is not the same mask and fades instead.
            let lands = label.map { $0.text == origin.text && $0.glyphs != nil } ?? false
            travels.append((words, lands ? label.map { $0.convert($0.inkFrame, to: container) } : nil, label?.color))
        }
        for travel in travels {
            travel.view.layer.zPosition = 2
            container.addSubview(travel.view)
        }
        UIView.animate(springDuration: 0.45, bounce: 0, options: [.allowUserInteraction]) {
            shell.frame = card.convert(card.bounds, to: container)
            shell.layer.cornerRadius = Spacing.radius
            for travel in travels {
                guard let target = travel.to else { travel.view.alpha = 0; continue }
                let scale = target.width / travel.view.bounds.width
                travel.view.transform = CGAffineTransform(scaleX: scale, y: scale)
                travel.view.center = CGPoint(x: target.midX, y: target.midY)
                // The words ease from the bubble's ink to the header's quieter one as they shrink into place.
                if let color = travel.color { travel.view.backgroundColor = color }
            }
            alongside()
        } completion: { _ in
            done()
            cell.contentView.alpha = 1
            let current = cell.window == nil ? nil : cell.firstSubview(of: ChatCardView.self)
            UIView.animate(withDuration: 0.2) {
                if let current { shell.frame = current.convert(current.bounds, to: container) }
                shell.alpha = 0
            } completion: { _ in
                shell.removeFromSuperview()
                // Landed views sit on the header's own pixels above the fading cover; once it is gone they are indistinguishable.
                travels.forEach { $0.view.removeFromSuperview() }
            }
        }
    }
}

private extension UIFont {
    var monospacedDigits: UIFont {
        UIFont(descriptor: fontDescriptor.addingAttributes([.featureSettings: [[
            UIFontDescriptor.FeatureKey.type: kNumberSpacingType, UIFontDescriptor.FeatureKey.selector: kMonospacedNumbersSelector,
        ]]]), size: 0)
    }
}

struct TypingBubbleConfiguration: UIContentConfiguration {
    var status: AgentStatus = .thinking
    var expanded = false
    var onToggle: (@MainActor () -> Void)?

    func makeContentView() -> UIView & UIContentView { TypingBubbleContentView(configuration: self) }
    func updated(for state: UIConfigurationState) -> TypingBubbleConfiguration { self }
}

private final class TypingBubbleContentView: UIView, UIContentView {
    private let bubble = TypingBubbleView()
    var configuration: UIContentConfiguration {
        didSet { apply() }
    }

    init(configuration: UIContentConfiguration) {
        self.configuration = configuration
        super.init(frame: .zero)
        preservesSuperviewLayoutMargins = true
        bubble.translatesAutoresizingMaskIntoConstraints = false
        addSubview(bubble)
        NSLayoutConstraint.activate([
            bubble.topAnchor.constraint(equalTo: topAnchor, constant: Spacing.s),
            bubble.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -Spacing.s),
            bubble.leadingAnchor.constraint(equalTo: layoutMarginsGuide.leadingAnchor),
            bubble.trailingAnchor.constraint(lessThanOrEqualTo: layoutMarginsGuide.trailingAnchor),
        ])
        apply()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    // Cells measure against an unbounded height; the dots-only bubble has an empty text column, so ask for the smallest fit.
    override func systemLayoutSizeFitting(_ target: CGSize, withHorizontalFittingPriority horizontal: UILayoutPriority,
                                          verticalFittingPriority vertical: UILayoutPriority) -> CGSize {
        super.systemLayoutSizeFitting(CGSize(width: target.width, height: 0), withHorizontalFittingPriority: horizontal, verticalFittingPriority: vertical)
    }

    private func apply() {
        guard let configuration = configuration as? TypingBubbleConfiguration else { return }
        bubble.show(configuration.status, expanded: configuration.expanded, onToggle: configuration.onToggle)
    }
}

struct TypingBubble: UIViewRepresentable {
    var status: AgentStatus = .thinking

    func makeUIView(context: Context) -> TypingBubbleView { TypingBubbleView() }
    func updateUIView(_ uiView: TypingBubbleView, context: Context) { uiView.show(status, expanded: true) }
    // Natural width when it fits; otherwise the offered width, with the text wrapping onto more lines.
    func sizeThatFits(_ proposal: ProposedViewSize, uiView: TypingBubbleView, context: Context) -> CGSize? {
        let natural = uiView.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize)
        guard let width = proposal.width, natural.width > width else { return natural }
        return uiView.systemLayoutSizeFitting(CGSize(width: width, height: 0), withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel)
    }
}
