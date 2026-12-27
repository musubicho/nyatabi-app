import UIKit

// One line of text drawn once into a glyph mask and shown at a scale, its color a layer fill the GPU can animate. The status bubble and a
// drafting card's header draw the same words with the same font, so the mask that travels from one to the other during the morph is the
// very mask the header ends up showing: it lands without a switch, while its color eases from the bubble's to the header's.
// Single line by design; text wider than the view is clipped.
final class RasterTextView: UIView {
    struct Style: Equatable {
        var textStyle: UIFont.TextStyle
        var weight: UIFont.Weight = .regular
        var color: UIColor
    }

    private(set) var text: String?
    // The glyphs as an alpha mask, at the drawn size.
    private(set) var glyphs: UIImage?
    private var style: Style?
    // Shown size relative to the drawn one; a header draws the bubble's words smaller.
    private var scale: CGFloat = 1
    private let ink = CALayer()
    private let shape = CALayer()

    override init(frame: CGRect) {
        super.init(frame: frame)
        clipsToBounds = true
        ink.mask = shape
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

    // The fill the glyphs show in, resolved for these traits.
    var color: UIColor? { style.map { $0.color.resolvedColor(with: traitCollection) } }

    static func font(_ style: Style, for traits: UITraitCollection) -> UIFont {
        let base = UIFont.appPreferredFont(forTextStyle: style.textStyle, compatibleWith: traits)
        guard style.weight != .regular else { return base }
        return UIFont(descriptor: base.fontDescriptor.addingAttributes([.traits: [UIFontDescriptor.TraitKey.weight: style.weight.rawValue]]),
                      size: base.pointSize)
    }

    // A view showing the glyphs in a color, for the morph to move, scale and recolor on the GPU.
    static func copy(glyphs: UIImage, color: UIColor) -> UIView {
        let view = UIView(frame: CGRect(origin: .zero, size: glyphs.size))
        view.backgroundColor = color
        let mask = CALayer()
        mask.contents = glyphs.cgImage
        mask.contentsScale = glyphs.scale
        mask.frame = view.bounds
        view.layer.mask = mask
        return view
    }

    private func render() {
        defer {
            invalidateIntrinsicContentSize()
            setNeedsLayout()
        }
        guard let text, let style, !text.isEmpty else {
            glyphs = nil
            shape.contents = nil
            return
        }
        // A view not yet in a window lacks a size category and display scale; the screen's current traits fill in what it lacks.
        let traits = UITraitCollection(traitsFrom: [UITraitCollection.current, traitCollection])
        let attributes: [NSAttributedString.Key: Any] = [.font: Self.font(style, for: traits), .foregroundColor: UIColor.black]
        let size = (text as NSString).size(withAttributes: attributes)
        let drawn = UIGraphicsImageRenderer(size: CGSize(width: ceil(size.width), height: ceil(size.height)), format: UIGraphicsImageRendererFormat(for: traits))
            .image { _ in (text as NSString).draw(at: .zero, withAttributes: attributes) }
        glyphs = drawn
        shape.contents = drawn.cgImage
        shape.contentsScale = drawn.scale
        ink.backgroundColor = style.color.resolvedColor(with: traits).cgColor
    }

    // Where the glyphs sit in this view: the leading edge, centered vertically, at the shown scale.
    var inkFrame: CGRect {
        guard let glyphs else { return .zero }
        let size = CGSize(width: glyphs.size.width * scale, height: glyphs.size.height * scale)
        return CGRect(x: 0, y: ((bounds.height - size.height) / 2).rounded(), width: size.width, height: size.height)
    }

    override var intrinsicContentSize: CGSize {
        guard let glyphs else { return CGSize(width: 0, height: 0) }
        return CGSize(width: ceil(glyphs.size.width * scale), height: ceil(glyphs.size.height * scale))
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        ink.frame = inkFrame
        shape.frame = ink.bounds
        CATransaction.commit()
    }
}
