import StoreKit
import UIKit

final class PlanRow: UIButton {
    private let radio = UIView()

    init(plan: ProPlan, product: Product?, isSelected: Bool, stacked: Bool) {
        super.init(frame: .zero)
        let price = product?.displayPrice ?? "—"
        let badge = plan == .yearly ? String(localized: "Best value") : nil
        let name = PaywallViews.label(plan.title, style: .body, weight: .semibold)
        let titleRow = PaywallViews.stack([name], axis: .horizontal, spacing: Spacing.s)
        titleRow.alignment = .center
        if let badge { titleRow.addArrangedSubview(Self.badge(badge)) }
        titleRow.addArrangedSubview(Self.spacer())
        let note = PaywallViews.label(plan.detail(product: product), style: .footnote, color: .secondaryLabel)
        let priceLabel = PaywallViews.label(price, style: .title3)
        priceLabel.font = Self.priceFont()
        priceLabel.numberOfLines = 1
        priceLabel.adjustsFontSizeToFitWidth = true
        priceLabel.minimumScaleFactor = 0.7
        let unit = PaywallViews.label(plan.suffix, style: .caption1, color: .secondaryLabel)
        unit.numberOfLines = 1
        Self.shape(radio, isSelected: isSelected)
        let content: UIStackView
        if stacked {
            let priceRow = PaywallViews.stack([priceLabel, unit, Self.spacer()], axis: .horizontal, spacing: Spacing.xs)
            priceRow.alignment = .firstBaseline
            let head = PaywallViews.stack([radio, titleRow], axis: .horizontal, spacing: Spacing.m)
            head.alignment = .center
            content = PaywallViews.stack([head, note, priceRow], spacing: Spacing.xs)
        } else {
            priceLabel.textAlignment = .right
            unit.textAlignment = .right
            let prices = PaywallViews.stack([priceLabel, unit], spacing: 2)
            prices.alignment = .trailing
            let narrowest = prices.widthAnchor.constraint(equalToConstant: 0)
            narrowest.priority = .required - 1
            narrowest.isActive = true
            for label in [priceLabel, unit] {
                label.setContentHuggingPriority(.required, for: .horizontal)
                label.setContentCompressionResistancePriority(.required, for: .horizontal)
            }
            for label in [name, note] { label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal) }
            let texts = PaywallViews.stack([titleRow, note], spacing: 3)
            content = PaywallViews.stack([radio, texts, prices], axis: .horizontal, spacing: Spacing.m)
            content.alignment = .center
        }
        content.isLayoutMarginsRelativeArrangement = true
        content.directionalLayoutMargins = NSDirectionalEdgeInsets(top: Spacing.m, leading: Spacing.l, bottom: Spacing.m, trailing: Spacing.l)
        content.isUserInteractionEnabled = false
        PaywallViews.pin(content, in: self)
        heightAnchor.constraint(greaterThanOrEqualToConstant: 68).isActive = true
        backgroundColor = isSelected ? UIColor.accent.withAlphaComponent(0.06) : .clear
        layer.cornerRadius = Spacing.radius
        layer.cornerCurve = .continuous
        layer.borderWidth = isSelected ? 1.5 : 0
        isAccessibilityElement = true
        self.isSelected = isSelected
        accessibilityTraits = isSelected ? [.button, .selected] : [.button]
        accessibilityLabel = [plan.title, badge, price, plan.suffix, plan.detail(product: product)].compactMap { $0 }.joined(separator: ". ")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func layoutSubviews() {
        super.layoutSubviews()
        layer.borderColor = UIColor.accent.resolvedColor(with: traitCollection).cgColor
        radio.layer.borderColor = (isSelected ? UIColor.accent : UIColor.kin.withAlphaComponent(0.3)).resolvedColor(with: traitCollection).cgColor
    }

    private static func shape(_ ring: UIView, isSelected: Bool) {
        ring.translatesAutoresizingMaskIntoConstraints = false
        ring.layer.cornerRadius = 11
        ring.layer.borderWidth = isSelected ? 2 : 1.5
        NSLayoutConstraint.activate([ring.widthAnchor.constraint(equalToConstant: 22), ring.heightAnchor.constraint(equalToConstant: 22)])
        guard isSelected else { return }
        let dot = UIView()
        dot.backgroundColor = .accent
        dot.layer.cornerRadius = 5
        dot.translatesAutoresizingMaskIntoConstraints = false
        ring.addSubview(dot)
        NSLayoutConstraint.activate([
            dot.widthAnchor.constraint(equalToConstant: 10), dot.heightAnchor.constraint(equalToConstant: 10),
            dot.centerXAnchor.constraint(equalTo: ring.centerXAnchor), dot.centerYAnchor.constraint(equalTo: ring.centerYAnchor),
        ])
    }

    private static func spacer() -> UIView {
        let spacer = UIView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        spacer.heightAnchor.constraint(equalToConstant: 0).isActive = true
        return spacer
    }

    private static func badge(_ text: String) -> UIView {
        let label = PaywallViews.label(text, style: .caption2, weight: .bold, color: .kin)
        label.numberOfLines = 1
        let chip = PaywallViews.stack([label])
        chip.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 2, leading: 6, bottom: 2, trailing: 6)
        chip.backgroundColor = UIColor.kin.withAlphaComponent(0.12)
        chip.layer.cornerRadius = 6
        chip.setContentCompressionResistancePriority(.required, for: .horizontal)
        chip.setContentHuggingPriority(.required, for: .horizontal)
        return chip
    }

    private static func priceFont() -> UIFont {
        let base = UIFont.preferredFont(.title3, weight: .bold)
        let descriptor = (base.fontDescriptor.withDesign(.rounded) ?? base.fontDescriptor).addingAttributes([
            .featureSettings: [[UIFontDescriptor.FeatureKey.type: kNumberSpacingType, UIFontDescriptor.FeatureKey.selector: kMonospacedNumbersSelector]],
        ])
        return UIFont(descriptor: descriptor, size: 0)
    }
}
