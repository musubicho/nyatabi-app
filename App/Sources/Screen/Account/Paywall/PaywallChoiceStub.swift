import StoreKit
import UIKit

final class ChoiceStub: UIButton {
    init(plan: ProPlan, product: Product?, isSelected: Bool) {
        super.init(frame: .zero)
        let title = plan.title
        let price = product?.displayPrice ?? "—"
        let titleLabel = PaywallViews.label(title, style: .subheadline, weight: .semibold)
        let badge = PaywallViews.label(plan == .yearly ? String(localized: "Best value") : " ", style: .caption2, weight: .bold, color: .kin)
        let priceLabel = PaywallViews.label(price, style: .title3, weight: .heavy)
        priceLabel.numberOfLines = 1
        priceLabel.adjustsFontSizeToFitWidth = true
        priceLabel.minimumScaleFactor = 0.7
        let labels = PaywallViews.stack([titleLabel, badge, priceLabel, PaywallViews.label(plan.suffix, style: .caption1, color: .secondaryLabel)], spacing: Spacing.xs, inset: Spacing.m)
        labels.isUserInteractionEnabled = false
        PaywallViews.pin(labels, in: self)
        backgroundColor = isSelected ? UIColor.accent.withAlphaComponent(0.08) : .clear
        layer.cornerRadius = Spacing.m
        layer.borderWidth = isSelected ? 2 : 1
        layer.borderColor = (isSelected ? UIColor.accent : UIColor.kin.withAlphaComponent(0.2)).resolvedColor(with: traitCollection).cgColor
        isAccessibilityElement = true
        self.isSelected = isSelected
        accessibilityTraits = isSelected ? [.button, .selected] : [.button]
        accessibilityLabel = [title, price, plan.suffix, plan == .yearly ? String(localized: "Best value") : nil].compactMap { $0 }.joined(separator: ". ")
    }

    init(tag: String, title: String, price: String, suffix: String, footnote: String, badge: String? = nil, isSelected: Bool) {
        super.init(frame: .zero)
        let tagLabel = PaywallViews.label(tag, style: .caption2, weight: .semibold, color: .kin)
        let titleLabel = PaywallViews.label(title, style: .headline, weight: .semibold)
        let priceLabel = PaywallViews.label(price, style: .title3, weight: .heavy)
        priceLabel.numberOfLines = 1
        priceLabel.adjustsFontSizeToFitWidth = true
        priceLabel.minimumScaleFactor = 0.7
        let suffixLabel = PaywallViews.label(suffix, style: .footnote, color: .secondaryLabel)
        let priceRow = PaywallViews.stack([priceLabel, suffixLabel], axis: .horizontal, spacing: 2)
        priceRow.alignment = .firstBaseline
        let header = PaywallViews.stack([tagLabel, titleLabel], spacing: Spacing.xs)
        header.addArrangedSubview(PaywallViews.label(badge ?? " ", style: .caption2, weight: .bold, color: .kin))
        let ticket = PaywallTicketView(header: [header, priceRow], body: [PaywallViews.label(footnote, style: .caption1, color: .secondaryLabel)], radius: 18, inset: 14)
        ticket.isUserInteractionEnabled = false
        ticket.stroke = isSelected ? .accent : UIColor.kin.withAlphaComponent(0.2)
        PaywallViews.pin(ticket, in: self)
        isAccessibilityElement = true
        self.isSelected = isSelected
        accessibilityTraits = isSelected ? [.button, .selected] : [.button]
        accessibilityLabel = [title, price, suffix, footnote, badge].compactMap { $0 }.joined(separator: ". ")
        if isSelected {
            let mark = PaywallViews.label("\u{9009}", style: .headline, weight: .black, color: .accent)
            mark.textAlignment = .center
            mark.isAccessibilityElement = false
            mark.layer.borderWidth = 2
            mark.layer.borderColor = UIColor.accent.resolvedColor(with: traitCollection).cgColor
            mark.layer.cornerRadius = 17
            mark.transform = CGAffineTransform(rotationAngle: -.pi * 14 / 180)
            mark.translatesAutoresizingMaskIntoConstraints = false
            addSubview(mark)
            NSLayoutConstraint.activate([
                mark.widthAnchor.constraint(equalToConstant: 34), mark.heightAnchor.constraint(equalToConstant: 34),
                mark.topAnchor.constraint(equalTo: topAnchor, constant: 10), mark.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            ])
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }
}

extension ChoiceStub {
    convenience init(pack: PointPack, product: Product?, isSelected: Bool) {
        self.init(tag: "POINTS", title: String(localized: "\(pack.points) points"), price: product?.displayPrice ?? "—", suffix: String(localized: "once"),
                  footnote: String(localized: "Never expire · used after subscription and gifted points"),
                  badge: pack == .large ? String(localized: "Best value") : nil, isSelected: isSelected)
    }
}

extension ProPlan {
    var title: String {
        switch self {
        case .monthly: String(localized: "Monthly")
        case .yearly: String(localized: "Yearly")
        case .weekly: String(localized: "Weekly")
        case .local: String(localized: "Local Pro")
        case .lifetime: String(localized: "Pro + AI Gift")
        }
    }

    var suffix: String {
        switch self {
        case .monthly: String(localized: "/month")
        case .yearly: String(localized: "/year")
        case .weekly: String(localized: "/week")
        case .local, .lifetime: String(localized: "once")
        }
    }

    func detail(product: Product?) -> String {
        switch self {
        case .monthly: String(localized: "AI points refill every month · cancel anytime")
        case .yearly:
            String(localized: "\(product.map { ($0.price / 12).formatted($0.priceFormatStyle) } ?? "—")/month · AI points refill every month")
        case .weekly: String(localized: "AI points refill every week · ideal for a short trip")
        case .local: String(localized: "Local Pro features forever. No AI points or extra online quotas.")
        case .lifetime: String(localized: "Same local Pro features, plus a one-time gift of AI points. No extra online quotas.")
        }
    }
}
