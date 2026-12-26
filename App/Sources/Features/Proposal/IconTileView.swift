import LedgerDomain
import UIKit

final class IconTileView: UIView {
    static let defaultSide: CGFloat = 32
    // Where a default tile's center and trailing edge sit from the row's leading edge; header and done icons center on it so every icon shares one center line.
    static let columnCenter = defaultSide / 2 - defaultSide / 8
    static let columnWidth = defaultSide - defaultSide / 8

    private let image = UIImageView()
    private let number = UILabel()
    private let bleed: CGFloat

    // The glyph's inset inside the tile; `bleed` shifts the tile left by it so the glyph starts near the card's leading edge.
    // A tile between other views in a row passes `bleed: false`.
    init(side: CGFloat = defaultSide, bleed: Bool = true) {
        self.bleed = bleed ? side / 8 : 0
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        layer.cornerRadius = Spacing.s
        layer.cornerCurve = .continuous
        image.contentMode = .scaleAspectFit
        image.preferredSymbolConfiguration = UIImage.SymbolConfiguration(textStyle: .footnote, scale: .default).applying(UIImage.SymbolConfiguration(weight: .semibold))
        number.font = .monospacedDigitSystemFont(ofSize: UIFont.appPreferredFont(forTextStyle: .subheadline).pointSize, weight: .bold)
        number.textAlignment = .center
        for view in [image, number] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        NSLayoutConstraint.activate([
            // Anchors measure the alignment rect, which `bleed` trims on the leading side.
            widthAnchor.constraint(equalToConstant: side - self.bleed),
            heightAnchor.constraint(equalToConstant: side),
            image.centerXAnchor.constraint(equalTo: centerXAnchor, constant: -self.bleed / 2),
            image.centerYAnchor.constraint(equalTo: centerYAnchor),
            image.widthAnchor.constraint(equalToConstant: side * 0.75),
            image.heightAnchor.constraint(equalToConstant: side * 0.75),
            number.centerXAnchor.constraint(equalTo: centerXAnchor, constant: -self.bleed / 2),
            number.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
        isAccessibilityElement = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var alignmentRectInsets: UIEdgeInsets {
        UIEdgeInsets(top: 0, left: bleed, bottom: 0, right: 0)
    }

    func show(symbol: String, color: UIColor = .label) {
        number.isHidden = true
        image.isHidden = false
        backgroundColor = UIColor.iconInk.withAlphaComponent(0.06)
        if let name = MusubiIcon.assetName(for: symbol), let asset = UIImage(named: name) {
            image.image = asset.withRenderingMode(.alwaysOriginal)
        } else {
            image.image = UIImage(systemName: symbol)
            image.tintColor = color
        }
    }

    func show(plan kind: PlanKind) {
        show(symbol: PlanStyle.symbol(for: kind))
    }

    func show(number value: Int) {
        image.isHidden = true
        number.isHidden = false
        number.text = "\(value)"
        backgroundColor = UIColor.label.withAlphaComponent(0.07)
    }
}
