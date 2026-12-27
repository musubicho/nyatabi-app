import LedgerDomain
import LedgerPersistence
import SwiftUI
import UIKit

class ChatCardContentView<Configuration: UIContentConfiguration>: UIView, UIContentView {
    let card = ChatCardView()
    private(set) var current: Configuration
    private var pendingFades: [UIView] = []

    func fadeIn(_ view: UIView) {
        view.alpha = 0
        pendingFades.append(view)
    }

    var configuration: UIContentConfiguration {
        get { current }
        set {
            guard let next = newValue as? Configuration else { return }
            current = next
            // Cells are reconfigured inside the list's animated height change; content swaps must not ride along.
            UIView.performWithoutAnimation { apply() }
            let fades = pendingFades
            pendingFades = []
            guard !fades.isEmpty else { return }
            UIView.animate(withDuration: 0.25) { fades.forEach { $0.alpha = 1 } }
        }
    }

    init(configuration: Configuration) {
        current = configuration
        super.init(frame: .zero)
        // Follow the list's row margins; a custom content view otherwise keeps its own, which are zero on some displays.
        preservesSuperviewLayoutMargins = true
        card.translatesAutoresizingMaskIntoConstraints = false
        addSubview(card)
        NSLayoutConstraint.activate([
            card.topAnchor.constraint(equalTo: topAnchor, constant: Spacing.xs + 2),
            card.leadingAnchor.constraint(equalTo: layoutMarginsGuide.leadingAnchor),
            card.trailingAnchor.constraint(equalTo: layoutMarginsGuide.trailingAnchor),
            card.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -Spacing.xs - 2),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    func apply() {}

    private var placed = false

    override func layoutSubviews() {
        defer { if minHeight.isActive, card.bounds.height > minHeight.constant { minHeight.constant = card.bounds.height } }
        guard !placed else { return super.layoutSubviews() }
        placed = true
        // A content view made inside the list's animated update would otherwise fly its subviews in from zero frames.
        UIView.performWithoutAnimation {
            super.layoutSubviews()
            card.layoutIfNeeded()
        }
    }

    // Cells measure against an unbounded height; stacks with baseline alignment or empty slots then grow without limit, so ask for the smallest fit.
    // Multi-line labels measure at the width of their last layout, so lay out at the target width first or a stale width wraps extra lines.
    override func systemLayoutSizeFitting(_ target: CGSize, withHorizontalFittingPriority horizontal: UILayoutPriority, verticalFittingPriority vertical: UILayoutPriority) -> CGSize {
        UIView.performWithoutAnimation {
            if abs(bounds.width - target.width) > 0.5 { bounds.size.width = target.width }
            layoutIfNeeded()
        }
        return super.systemLayoutSizeFitting(CGSize(width: target.width, height: 0), withHorizontalFittingPriority: horizontal, verticalFittingPriority: vertical)
    }

    func setDrafting(_ drafting: Bool) {
        if !drafting {
            minHeight.constant = ChatCardParts.draftMinHeight
            card.firstSubview(of: CardHeaderView.self)?.running = nil
        }
        minHeight.isActive = drafting
        card.running = drafting
    }

    // A drafting card only grows: a frame with less to show keeps the height the last one reached instead of collapsing.
    private lazy var minHeight = card.heightAnchor.constraint(greaterThanOrEqualToConstant: ChatCardParts.draftMinHeight)

    func resizeCell() {
        var view = superview
        while let current = view, !(current is UICollectionViewCell) { view = current.superview }
        view?.invalidateIntrinsicContentSize()
    }
}

final class ChatCardView: UIView {
    let stack = UIStackView()
    private var insetConstraints: [NSLayoutConstraint] = []
    private var marquee: MarqueeBorder?

    var running = false {
        didSet {
            guard running != oldValue else { return }
            if running {
                let border = MarqueeBorder()
                layer.addSublayer(border)
                marquee = border
                setNeedsLayout()
            } else {
                marquee?.removeFromSuperlayer()
                marquee = nil
            }
        }
    }

    var inset: CGFloat = Spacing.l {
        didSet { insetConstraints.forEach { $0.constant = $0.firstAttribute == .top || $0.firstAttribute == .leading ? inset : -inset } }
    }

    init() {
        super.init(frame: .zero)
        backgroundColor = .cardBackground
        layer.cornerRadius = Spacing.radius
        layer.cornerCurve = .continuous
        layer.borderWidth = 1
        clipsToBounds = true
        stack.axis = .vertical
        stack.spacing = Spacing.m
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        // Only an upper bound, and weaker than compression resistance: a taller card (min height, mid-animation) must not stretch the stack,
        // and a shorter one must clip the content instead of squeezing it. Fitting still sizes the card to the stack.
        let bottom = stack.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -inset)
        bottom.priority = .init(700)
        insetConstraints = [
            stack.topAnchor.constraint(equalTo: topAnchor, constant: inset),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: inset),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -inset),
            bottom,
        ]
        NSLayoutConstraint.activate(insetConstraints)
        updateBorder()
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _) in self.updateBorder() }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func layoutSubviews() {
        super.layoutSubviews()
        marquee?.fit(bounds, radius: layer.cornerRadius)
    }

    func shine(revealing draft: UIView? = nil) {
        guard bounds.width > 0, !UIAccessibility.isReduceMotionEnabled else { return }
        let width: CGFloat = 56
        let angle = CATransform3DMakeRotation(.pi / 10, 0, 0, 1)
        let start = -width, end = bounds.width + width
        let duration = 0.9
        let timing = CAMediaTimingFunction(name: .easeInEaseOut)
        let dark = traitCollection.userInterfaceStyle == .dark
        let band = CAGradientLayer()
        let light = UIColor.white.withAlphaComponent(dark ? 0.2 : 0.85)
        band.colors = [light.withAlphaComponent(0).cgColor, light.cgColor, light.withAlphaComponent(0).cgColor]
        band.startPoint = CGPoint(x: 0, y: 0.5)
        band.endPoint = CGPoint(x: 1, y: 0.5)
        band.bounds = CGRect(x: 0, y: 0, width: width, height: bounds.height * 2.5)
        band.position = CGPoint(x: end, y: bounds.midY)
        band.transform = angle
        var wipe: CAGradientLayer?
        // The draft must cover the whole new card, or its taller parts show before the band reaches them.
        let previous = draft.map { draft -> UIView in
            let cover = UIView(frame: CGRect(x: 0, y: 0, width: bounds.width, height: max(bounds.height, draft.frame.maxY)))
            cover.backgroundColor = backgroundColor
            cover.addSubview(draft)
            return cover
        }
        if let previous {
            addSubview(previous)
            // The live draft stays visible to the right of the band; the final card shows through behind it.
            let mask = CAGradientLayer()
            let span = (bounds.width + width) * 2
            mask.colors = [UIColor.clear.cgColor, UIColor.black.cgColor, UIColor.black.cgColor]
            mask.locations = [0, NSNumber(value: Double(12 / span)), 1]
            mask.startPoint = CGPoint(x: 0, y: 0.5)
            mask.endPoint = CGPoint(x: 1, y: 0.5)
            mask.anchorPoint = CGPoint(x: 0, y: 0.5)
            mask.bounds = CGRect(x: 0, y: 0, width: span, height: max(bounds.height, previous.bounds.height) * 3)
            mask.position = CGPoint(x: end, y: bounds.midY)
            mask.transform = angle
            previous.layer.mask = mask
            wipe = mask
        }
        layer.addSublayer(band)
        CATransaction.begin()
        CATransaction.setCompletionBlock {
            band.removeFromSuperlayer()
            previous?.removeFromSuperview()
        }
        for moving in [band, wipe].compactMap({ $0 }) {
            let sweep = CABasicAnimation(keyPath: "position.x")
            sweep.fromValue = start
            sweep.toValue = end
            sweep.duration = duration
            sweep.timingFunction = timing
            moving.add(sweep, forKey: "sweep")
        }
        let glow = CABasicAnimation(keyPath: "borderColor")
        glow.fromValue = UIColor.tintColor.withAlphaComponent(0.8).cgColor
        glow.toValue = layer.borderColor
        glow.duration = 0.9
        glow.timingFunction = CAMediaTimingFunction(name: .easeOut)
        layer.add(glow, forKey: "glow")
        CATransaction.commit()
    }

    private func updateBorder() {
        layer.borderColor = Self.borderColor(traitCollection)
    }

    static func borderColor(_ traits: UITraitCollection) -> CGColor {
        let separator = UIColor.separator.resolvedColor(with: traits)
        return separator.withAlphaComponent(separator.cgColor.alpha * 0.3).cgColor
    }
}

// The UILabel only lays out and wraps the text; a SwiftUI Text on top draws it so streamed characters get the numericText transition.
private final class MarqueeBorder: CALayer {
    private let stroke = CAShapeLayer()
    private let sweep = CAGradientLayer()
    private var fitted: CGRect = .null

    override init() {
        super.init()
        stroke.fillColor = nil
        stroke.strokeColor = UIColor.black.cgColor
        stroke.lineWidth = 2
        mask = stroke
        sweep.type = .conic
        sweep.startPoint = CGPoint(x: 0.5, y: 0.5)
        sweep.endPoint = CGPoint(x: 0.5, y: 0)
        let accent = UIColor.tintColor
        sweep.colors = [accent.withAlphaComponent(0).cgColor, accent.withAlphaComponent(0).cgColor, accent.withAlphaComponent(0.85).cgColor, accent.withAlphaComponent(0).cgColor]
        sweep.locations = [0, 0.55, 0.92, 1]
        addSublayer(sweep)
    }

    override init(layer: Any) { super.init(layer: layer) }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    func fit(_ bounds: CGRect, radius: CGFloat) {
        guard bounds != fitted, bounds.width > 0 else { return }
        fitted = bounds
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        frame = bounds
        stroke.frame = bounds
        stroke.path = UIBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), cornerRadius: radius - 1).cgPath
        let side = hypot(bounds.width, bounds.height)
        sweep.bounds = CGRect(x: 0, y: 0, width: side, height: side)
        sweep.position = CGPoint(x: bounds.midX, y: bounds.midY)
        CATransaction.commit()
        guard sweep.animation(forKey: "spin") == nil else { return }
        let spin = CABasicAnimation(keyPath: "transform.rotation.z")
        spin.fromValue = 0
        spin.toValue = 2 * Double.pi
        spin.duration = 2.4
        spin.repeatCount = .infinity
        spin.isRemovedOnCompletion = false
        sweep.add(spin, forKey: "spin")
    }
}

final class StreamingLabel: UILabel {
    var streams = false
    private let model = StreamingTextModel()
    private let host: UIHostingController<StreamingText>

    override var textColor: UIColor! {
        get { model.color }
        set { model.color = newValue ?? .label }
    }

    override var font: UIFont! {
        didSet { model.font = font }
    }

    override var textAlignment: NSTextAlignment {
        didSet { model.alignment = textAlignment }
    }

    override init(frame: CGRect) {
        host = UIHostingController(rootView: StreamingText(model: model))
        super.init(frame: frame)
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self, UITraitLegibilityWeight.self]) { (self: Self, _) in
            self.model.font = self.font
        }
        super.textColor = .clear
        host.sizingOptions = []
        host.view.backgroundColor = .clear
        host.view.isUserInteractionEnabled = false
        host.view.accessibilityElementsHidden = true
        host.view.translatesAutoresizingMaskIntoConstraints = false
        for axis in [NSLayoutConstraint.Axis.horizontal, .vertical] {
            host.view.setContentHuggingPriority(.init(1), for: axis)
            host.view.setContentCompressionResistancePriority(.init(1), for: axis)
        }
        addSubview(host.view)
        NSLayoutConstraint.activate([
            host.view.topAnchor.constraint(equalTo: topAnchor),
            host.view.leadingAnchor.constraint(equalTo: leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo: trailingAnchor),
            host.view.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    convenience init(_ style: UIFont.TextStyle, weight: UIFont.Weight = .regular, color: UIColor = .label, lines: Int = 0) {
        self.init(frame: .zero)
        font = .preferredFont(style, weight: weight)
        adjustsFontForContentSizeCategory = true
        model.color = color
        model.lines = lines == 0 ? nil : lines
        numberOfLines = lines
    }

    func setText(_ value: String?) {
        guard value != text else { return }
        text = value
        if streams, window != nil, !model.text.isEmpty {
            withAnimation(.smooth(duration: 0.3)) { model.text = value ?? "" }
        } else {
            model.text = value ?? ""
        }
    }
}

@MainActor @Observable
private final class StreamingTextModel {
    var text = ""
    var font: UIFont = .appPreferredFont(forTextStyle: .body)
    var color: UIColor = .label
    var lines: Int?
    var alignment: NSTextAlignment = .natural
}

private struct StreamingText: View {
    var model: StreamingTextModel

    var body: some View {
        let trailing = model.alignment == .right
        let centered = model.alignment == .center
        Text(model.text)
            .font(Font(model.font))
            .foregroundStyle(Color(uiColor: model.color))
            .lineLimit(model.lines)
            .multilineTextAlignment(trailing ? .trailing : centered ? .center : .leading)
            .contentTransition(.numericText())
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: trailing ? .topTrailing : centered ? .top : .topLeading)
    }
}

final class CardHeaderView: UIStackView {
    private static let titleStyle = RasterTextView.Style(textStyle: .footnote, weight: .semibold, color: .secondaryLabel)
    // The bubble's words in the header's quieter ink: same glyphs as the bubble, so the morph lands on them.
    private static let runningStyle = RasterTextView.Style(textStyle: TypingBubbleView.titleStyle.textStyle, weight: TypingBubbleView.titleStyle.weight,
                                                           color: .secondaryLabel)
    private let icon = UIImageView()
    let label = RasterTextView()
    // The status bubble's dots, drawn smaller: the morph lands the bubble's own on these.
    let dotsView = TypingDotsView()
    private var title: String?
    private var symbol: String?
    // While the card is a draft its header says what is being prepared, after the dots that carried over from the status bubble.
    var running: String? {
        didSet { render() }
    }

    init() {
        super.init(frame: .zero)
        icon.tintColor = .secondaryLabel
        // Ink-fitted and centered on the row tiles' center line; the label starts where the row titles do.
        icon.contentMode = .center
        icon.preferredSymbolConfiguration = UIImage.SymbolConfiguration(textStyle: .body)
        icon.translatesAutoresizingMaskIntoConstraints = false
        icon.widthAnchor.constraint(equalToConstant: IconTileView.columnCenter * 2).isActive = true
        dotsView.translatesAutoresizingMaskIntoConstraints = false
        icon.addSubview(dotsView)
        NSLayoutConstraint.activate([
            dotsView.centerXAnchor.constraint(equalTo: icon.centerXAnchor),
            dotsView.centerYAnchor.constraint(equalTo: icon.centerYAnchor),
        ])
        addArrangedSubview(icon)
        addArrangedSubview(label)
        spacing = Spacing.m
        setCustomSpacing(Spacing.m + IconTileView.columnWidth - IconTileView.columnCenter * 2, after: icon)
        alignment = .center
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (self: Self, _) in self.render() }
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError() }

    func show(_ title: String?, symbol: String) {
        self.title = title
        self.symbol = symbol
        render()
    }

    // A drafting header draws the bubble's words with the bubble's style, at the header's size.
    private func render() {
        if let running {
            let scale = RasterTextView.font(Self.titleStyle, for: traitCollection).pointSize
                / RasterTextView.font(TypingBubbleView.titleStyle, for: traitCollection).pointSize
            label.show(running, style: Self.runningStyle, scale: scale)
            dotsView.transform = CGAffineTransform(scaleX: scale, y: scale)
        } else {
            label.show(title, style: Self.titleStyle)
        }
        // The icon sits a little under the words' size, so the line reads as a caption, not as an icon with a label; the row's height
        // is then the words', whether the icon or the dots lead it.
        let side = (RasterTextView.font(Self.titleStyle, for: traitCollection).pointSize - 2).rounded()
        icon.image = running == nil ? symbol.flatMap { Self.image(for: $0, side: side) } : nil
        dotsView.isHidden = running == nil
    }

    private static var images: [String: UIImage] = [:]

    private static func image(for symbol: String, side: CGFloat) -> UIImage? {
        let key = "\(symbol)@\(side)"
        if let image = images[key] { return image }
        let image = MusubiIcon.uiImage(for: symbol, side: side)
        images[key] = image
        return image
    }
}

enum ChatCardParts {
    static let draftMinHeight: CGFloat = 120

    // Content views are often created inside the list's animated update; their initial layer values must not animate in from UIKit defaults.
    @MainActor static func unanimated<View: UIView>(_ make: @MainActor () -> View) -> View {
        let wereEnabled = UIView.areAnimationsEnabled
        UIView.setAnimationsEnabled(false)
        defer { UIView.setAnimationsEnabled(wereEnabled) }
        return make()
    }

    static func header(_ title: String?, symbol: String) -> UIView {
        let header = CardHeaderView()
        header.show(title, symbol: symbol)
        return header
    }

    static func warning(_ text: String) -> UIView {
        let label = UILabel()
        label.attributedText = NSAttributedString(attachment: NSTextAttachment(image: (UIImage(systemName: "exclamationmark.triangle") ?? UIImage()).withTintColor(.systemOrange)))
            + NSAttributedString(string: " " + text)
        label.font = .appPreferredFont(forTextStyle: .subheadline)
        label.textColor = .systemOrange
        label.numberOfLines = 0
        return label
    }

    static func button(_ title: String, prominent: Bool = false, identifier: String? = nil, action: @escaping @MainActor () -> Void) -> UIButton {
        var configuration: UIButton.Configuration = prominent ? .prominentGlass() : .glass()
        configuration.title = title
        let button = UIButton(configuration: configuration, primaryAction: UIAction { _ in action() })
        button.accessibilityIdentifier = identifier
        return button
    }

    static func trailing(_ views: [UIView]) -> UIView {
        let spacer = UIView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let row = UIStackView(arrangedSubviews: [spacer] + views)
        row.spacing = Spacing.s
        row.alignment = .center
        return row
    }

    static func done(_ text: String, trailing: UIView? = nil) -> UIView {
        // The check centers on the row tiles' center line and the text starts where the row titles do.
        let check = UIImageView(image: UIImage(systemName: "checkmark.circle.fill"))
        check.tintColor = .matcha
        check.preferredSymbolConfiguration = UIImage.SymbolConfiguration(textStyle: .body)
        check.contentMode = .center
        check.translatesAutoresizingMaskIntoConstraints = false
        check.widthAnchor.constraint(equalToConstant: IconTileView.columnCenter * 2).isActive = true
        check.isAccessibilityElement = false
        let label = UILabel()
        label.text = text
        label.font = .appPreferredFont(forTextStyle: .body)
        label.textColor = .matcha
        label.numberOfLines = 0
        let spacer = UIView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let row = UIStackView(arrangedSubviews: [check, label, spacer] + (trailing.map { [$0] } ?? []))
        row.alignment = .center
        row.spacing = Spacing.s
        row.setCustomSpacing(Spacing.m + IconTileView.columnWidth - IconTileView.columnCenter * 2, after: check)
        return row
    }

    static func note(_ text: String) -> UILabel {
        let label = UILabel()
        label.text = text
        label.font = .appPreferredFont(forTextStyle: .subheadline)
        label.textColor = .secondaryLabel
        label.numberOfLines = 0
        return label
    }

    static func reserve(_ view: UIView) {
        view.alpha = 0
        view.isUserInteractionEnabled = false
        view.accessibilityElementsHidden = true
    }

    static func divider(inset: CGFloat) -> UIView {
        let line = UIView()
        line.backgroundColor = .separator
        line.translatesAutoresizingMaskIntoConstraints = false
        line.heightAnchor.constraint(equalToConstant: 1 / 3).isActive = true
        let wrapper = UIView()
        wrapper.addSubview(line)
        NSLayoutConstraint.activate([
            line.topAnchor.constraint(equalTo: wrapper.topAnchor),
            line.bottomAnchor.constraint(equalTo: wrapper.bottomAnchor),
            line.leadingAnchor.constraint(equalTo: wrapper.leadingAnchor, constant: inset),
            line.trailingAnchor.constraint(equalTo: wrapper.trailingAnchor),
        ])
        return wrapper
    }
}

extension UIView {
    func firstSubview<View: UIView>(of type: View.Type) -> View? {
        for subview in subviews {
            if let match = subview as? View ?? subview.firstSubview(of: type) { return match }
        }
        return nil
    }
}

private func + (lhs: NSAttributedString, rhs: NSAttributedString) -> NSAttributedString {
    let result = NSMutableAttributedString(attributedString: lhs)
    result.append(rhs)
    return result
}
