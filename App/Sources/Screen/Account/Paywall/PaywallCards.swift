import UIKit

@MainActor
enum PaywallCards {
    static func hero(page: PaywallPage, pack: PointPack, balance: Int?, stamped: Bool, accessibility: Bool) -> UIView {
        let wordmark = UIImageView(image: UIImage(named: "Wordmark"))
        wordmark.contentMode = .scaleAspectFit
        wordmark.heightAnchor.constraint(equalToConstant: 13).isActive = true
        let dot = UIImageView(image: UIImage(named: "WordmarkDot"))
        dot.tintColor = .accent
        dot.contentMode = .scaleAspectFit
        PaywallViews.pin(dot, in: wordmark)
        let brand = PaywallViews.stack([wordmark, PaywallViews.label(page == .pro ? "PRO" : "CREDIT", style: .caption2, weight: .heavy, color: .kin)], axis: .horizontal)
        brand.alignment = .center
        brand.isAccessibilityElement = true
        brand.accessibilityLabel = page == .pro ? Brand.pro : String(localized: "\(Brand.name) AI points")
        let title = page == .pro ? String(localized: "Next trip,\nlet's go together") : pack.points.formatted()
        let heading = PaywallViews.label(title, style: page == .pro ? .title1 : .largeTitle, weight: .heavy)
        heading.accessibilityLabel = title.replacingOccurrences(of: "\n", with: "")
        let text = PaywallViews.stack([brand, heading], spacing: Spacing.m)
        if page == .points { text.addArrangedSubview(PaywallViews.label(String(localized: "AI points"), style: .title3, weight: .heavy)) }
        let cat = UIImageView(image: UIImage(named: "pro-cat"))
        cat.contentMode = .scaleAspectFit
        cat.isAccessibilityElement = false
        let catSize: CGFloat = page == .pro ? 120 : 156
        cat.widthAnchor.constraint(equalToConstant: catSize).isActive = true
        cat.heightAnchor.constraint(equalToConstant: catSize).isActive = true
        cat.transform = CGAffineTransform(rotationAngle: -.pi / 60)
        let top = PaywallViews.stack([text, cat], axis: accessibility ? .vertical : .horizontal, spacing: Spacing.xs)
        top.alignment = accessibility ? .leading : .top
        if accessibility { text.widthAnchor.constraint(equalTo: top.widthAnchor).isActive = true }
        var header: [UIView] = [top]
        if page == .points { header.append(PaywallViews.label(String(localized: "Buy once, use as needed"), style: .subheadline, color: .secondaryLabel)) }
        if let balance { header.append(PaywallViews.label(String(localized: "\(balance) AI points left"), style: .footnote, weight: .semibold, color: .kin)) }
        var benefits = (page == .pro ? [] : ProTicketView.benefits(for: .points)).map {
            PaywallViews.detail(symbol: $0.symbol, title: $0.title, detail: $0.detail)
        }
        if page == .pro { benefits.append(features(columns: accessibility ? 1 : 2)) }
        if page == .points {
            benefits.append(PaywallViews.label(String(localized: "No Pro subscription needed. This only adds AI points, without member benefits."), style: .footnote, color: .secondaryLabel))
        }
        let ticket = PaywallTicketView(header: header, body: benefits, tinted: true)
        ticket.accessibilityIdentifier = "pro-ticket"
        if stamped { stamp(on: ticket, page: page) }
        return ticket
    }

    private static func features(columns: Int) -> UIView {
        let items = ProTicketView.benefits(for: .pro).map { benefit in
            let icon = UIImageView(image: MusubiIcon.uiImage(for: benefit.symbol))
            icon.contentMode = .scaleAspectFit
            icon.isAccessibilityElement = false
            icon.widthAnchor.constraint(equalToConstant: 28).isActive = true
            icon.heightAnchor.constraint(equalToConstant: 28).isActive = true
            let item = PaywallViews.stack([icon, PaywallViews.label(benefit.short ?? benefit.title, style: .footnote, weight: .medium)], axis: .horizontal, spacing: Spacing.s)
            item.alignment = .center
            return item
        }
        let rows = stride(from: 0, to: items.count, by: columns).map { start in
            let row = PaywallViews.stack(Array(items[start..<min(start + columns, items.count)]), axis: .horizontal, spacing: Spacing.m)
            row.distribution = .fillEqually
            return row
        }
        let grid = PaywallViews.stack(rows, spacing: Spacing.m)
        grid.accessibilityIdentifier = "paywall-features"
        return grid
    }

    static func context(_ content: (symbol: String, title: String, detail: String)) -> UIView {
        let card = PaywallViews.stack([PaywallViews.detail(symbol: content.symbol, title: content.title, detail: content.detail)], inset: Spacing.l)
        card.backgroundColor = .cardBackground
        card.layer.cornerRadius = Spacing.radius
        return card
    }

    static func active(expiresAt: Date?, lifetime: Bool, subscribed: Bool, onManage: @escaping @MainActor () -> Void) -> UIView {
        var header: [UIView] = [PaywallViews.label(lifetime ? "LIFETIME" : "ACTIVE", style: .caption2, weight: .semibold, color: .kin),
                                PaywallViews.label(String(localized: "Nyatabi Pro is active"), style: .headline, weight: .semibold)]
        if lifetime {
            let detail = subscribed ? String(localized: "Pro is yours for good. Your subscription still renews; cancel it if you no longer need recurring points.")
                : String(localized: "Pro is yours for good. Buy points when you need more AI.")
            header.append(PaywallViews.label(detail, style: .footnote, color: .secondaryLabel))
        } else if let expiresAt {
            header.append(PaywallViews.label(String(localized: "Renews or ends on \(expiresAt.formatted(date: .abbreviated, time: .omitted))"), style: .footnote, color: .secondaryLabel))
        }
        var body: [UIView] = []
        if subscribed {
            let manage = UIButton(type: .system)
            manage.setTitle(String(localized: "Manage Subscription"), for: .normal)
            manage.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
            manage.titleLabel?.font = .preferredFont(.subheadline, weight: .semibold)
            manage.titleLabel?.numberOfLines = 0
            manage.titleLabel?.adjustsFontForContentSizeCategory = true
            manage.addAction(UIAction { _ in onManage() }, for: .primaryActionTriggered)
            body.append(manage)
        }
        let ticket = PaywallTicketView(header: header, body: body, radius: 18, inset: 14)
        ticket.stroke = UIColor.kin.withAlphaComponent(0.2)
        return ticket
    }

    static func crossSell(_ target: PaywallPage, action: @escaping @MainActor () -> Void) -> UIView {
        let question = target == .pro ? String(localized: "Want more member benefits?") : String(localized: "Just need a few more AI points?")
        let offer = target == .pro ? String(localized: "See Nyatabi Pro") : String(localized: "Buy points once")
        let button = UIButton(type: .system)
        button.setTitle(question + " " + offer + " ›", for: .normal)
        button.titleLabel?.font = .appPreferredFont(forTextStyle: .subheadline)
        button.titleLabel?.adjustsFontForContentSizeCategory = true
        button.titleLabel?.numberOfLines = 0
        button.titleLabel?.textAlignment = .center
        button.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
        button.accessibilityIdentifier = "billing-show-\(target)"
        button.addAction(UIAction { _ in action() }, for: .primaryActionTriggered)
        return button
    }

    private static func stamp(on ticket: UIView, page: PaywallPage) {
        let label = PaywallViews.label(page == .pro ? String(localized: "Pro active") : String(localized: "Points added"), style: .title3, weight: .black, color: .accent)
        label.textAlignment = .center
        let stamp = PaywallViews.stack([label], inset: Spacing.s)
        stamp.layer.cornerRadius = Spacing.s
        stamp.layer.borderWidth = 3
        stamp.layer.borderColor = UIColor.accent.resolvedColor(with: ticket.traitCollection).cgColor
        stamp.accessibilityIdentifier = "paywall-stamp"
        stamp.transform = CGAffineTransform(rotationAngle: -.pi / 15)
        stamp.translatesAutoresizingMaskIntoConstraints = false
        ticket.addSubview(stamp)
        NSLayoutConstraint.activate([
            stamp.topAnchor.constraint(equalTo: ticket.topAnchor, constant: Spacing.l),
            stamp.trailingAnchor.constraint(equalTo: ticket.trailingAnchor, constant: -Spacing.l),
            stamp.leadingAnchor.constraint(greaterThanOrEqualTo: ticket.leadingAnchor, constant: Spacing.l),
        ])
        stamp.alpha = 0
        if !UIAccessibility.isReduceMotionEnabled { stamp.transform = stamp.transform.scaledBy(x: 1.8, y: 1.8) }
        UIView.animate(springDuration: UIAccessibility.isReduceMotionEnabled ? 0.2 : 0.35, bounce: 0.3) {
            stamp.alpha = 0.92
            stamp.transform = CGAffineTransform(rotationAngle: -.pi / 15)
        }
    }
}
