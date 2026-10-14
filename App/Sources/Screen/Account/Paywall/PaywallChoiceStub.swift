import StoreKit
import UIKit

final class ChoiceStub: UIButton {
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
        if let badge {
            header.addArrangedSubview(PaywallViews.label(badge, style: .caption2, weight: .bold, color: .kin))
        }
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
    convenience init(plan: ProPlan, product: Product?, isSelected: Bool) {
        let price = product?.displayPrice ?? "—"
        switch plan {
        case .yearly:
            let perMonth = product.map { ($0.price / 12).formatted($0.priceFormatStyle) } ?? "—"
            self.init(tag: "YEARLY", title: String(localized: "Yearly"), price: price, suffix: String(localized: "/year"),
                      footnote: String(localized: "\(perMonth)/month · AI points refill every month"), badge: String(localized: "Best value"), isSelected: isSelected)
        case .monthly:
            self.init(tag: "MONTHLY", title: String(localized: "Monthly"), price: price, suffix: String(localized: "/month"),
                      footnote: String(localized: "AI points refill every month · cancel anytime"), isSelected: isSelected)
        case .weekly:
            self.init(tag: "WEEKLY", title: String(localized: "Weekly"), price: price, suffix: String(localized: "/week"),
                      footnote: String(localized: "AI points refill every week · ideal for a short trip"), isSelected: isSelected)
        case .local:
            self.init(tag: "APP", title: String(localized: "App Lifetime"), price: price, suffix: String(localized: "once"),
                      footnote: String(localized: "Local Pro features forever. No AI points or extra online quotas."), isSelected: isSelected)
        case .lifetime:
            self.init(tag: "APP + AI", title: String(localized: "App + AI Bundle"), price: price, suffix: String(localized: "once"),
                      footnote: String(localized: "Same local Pro features, plus a one-time gift of AI points. No extra online quotas."), isSelected: isSelected)
        }
    }

    convenience init(pack: PointPack, product: Product?, isSelected: Bool) {
        self.init(tag: "POINTS", title: String(localized: "\(pack.points) points"), price: product?.displayPrice ?? "—", suffix: String(localized: "once"),
                  footnote: String(localized: "Never expire · used after subscription and gifted points"),
                  badge: pack == .large ? String(localized: "Best value") : nil, isSelected: isSelected)
    }
}
