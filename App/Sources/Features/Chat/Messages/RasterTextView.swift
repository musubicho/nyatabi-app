import UIKit

// One line of text drawn once into a bitmap and shown at a scale. The status bubble and a drafting card's header draw the same words
// with the same font and color, so the bitmap that travels from one to the other during the morph is the very image the header ends up
// showing: it lands without a switch. Single line by design; text wider than the view is clipped.
final class RasterTextView: UIView {
    struct Style: Equatable {
        var textStyle: UIFont.TextStyle
        var weight: UIFont.Weight = .regular
        var color: UIColor
    }

    private(set) var text: String?
    private(set) var image: UIImage?
    private var style: Style?
    // Shown size relative to the drawn one; a header draws the bubble's words smaller.
    private var scale: CGFloat = 1
    private let ink = CALayer()

    override init(frame: CGRect) {
        super.init(frame: frame)
        clipsToBounds = true
        layer.addSublayer(ink)
        isAccessibilityElement = true
        accessibilityTraits = .staticText
        setContentHuggingPriority(.required, for: .horizontal)
        setContentHuggingPriority(.required, for: .vertical)
        // Above the low-priority pulls that collapse an empty container, below required: a line wider than its room is clipped.
        setContentCompressionResistancePriority(.init(700), for: .horizontal)
        registerForTraitChanges([UITraitUserInterfaceStyle.self, UITraitPreferredContentSizeCategory.self, UITraitDisplayScale.self]) { (self: Self, _) in
            self.render()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    func show(_ text: String?, style: Style, scale: CGFloat = 1) {
        guard text != self.text || style != self.style || scale != self.scale else { return }
        self.text = text
        self.style = style
        self.scale = scale
        accessibilityLabel = text
        render()
    }

    static func font(_ style: Style, for traits: UITraitCollection) -> UIFont {
        let base = UIFont.appPreferredFont(forTextStyle: style.textStyle, compatibleWith: traits)
        guard style.weight != .regular else { return base }
        return UIFont(descriptor: base.fontDescriptor.addingAttributes([.traits: [UIFontDescriptor.TraitKey.weight: style.weight.rawValue]]),
                      size: base.pointSize)
    }

    private func render() {
        defer {
            invalidateIntrinsicContentSize()
            setNeedsLayout()
        }
        guard let text, let style, !text.isEmpty else {
            image = nil
            ink.contents = nil
            return
        }
        // A view not yet in a window lacks a size category and display scale; the screen's current traits fill in what it lacks.
        let traits = UITraitCollection(traitsFrom: [UITraitCollection.current, traitCollection])
        let attributes: [NSAttributedString.Key: Any] = [
            .font: Self.font(style, for: traits), .foregroundColor: style.color.resolvedColor(with: traits),
        ]
        let size = (text as NSString).size(withAttributes: attributes)
        let format = UIGraphicsImageRendererFormat(for: traits)
        let drawn = UIGraphicsImageRenderer(size: CGSize(width: ceil(size.width), height: ceil(size.height)), format: format).image { _ in
            (text as NSString).draw(at: .zero, withAttributes: attributes)
        }
        image = drawn
        ink.contents = drawn.cgImage
        ink.contentsScale = drawn.scale
    }

    // Where the bitmap sits in this view: its top-left at the leading edge, centered vertically, at the shown scale.
    var inkFrame: CGRect {
        guard let image else { return .zero }
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        return CGRect(x: 0, y: ((bounds.height - size.height) / 2).rounded(), width: size.width, height: size.height)
    }

    override var intrinsicContentSize: CGSize {
        guard let image else { return CGSize(width: 0, height: 0) }
        return CGSize(width: ceil(image.size.width * scale), height: ceil(image.size.height * scale))
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        ink.frame = inkFrame
        CATransaction.commit()
    }
}
