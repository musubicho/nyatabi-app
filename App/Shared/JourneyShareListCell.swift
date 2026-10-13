import LedgerDomain
import UIKit

final class JourneyShareListCell: UICollectionViewListCell {
    private let tile = UIView()
    private let icon = UIImageView()
    private let badge = JourneyShareNumberBadge(diameter: 16, fontSize: 10, ring: .cardBackground)

    override init(frame: CGRect) {
        super.init(frame: frame)
        tile.backgroundColor = UIColor.iconInk.withAlphaComponent(0.06)
        tile.layer.cornerRadius = 8
        tile.isAccessibilityElement = false
        icon.contentMode = .scaleAspectFit
        icon.translatesAutoresizingMaskIntoConstraints = false
        tile.addSubview(icon)
        tile.addSubview(badge)
        NSLayoutConstraint.activate([
            tile.widthAnchor.constraint(equalToConstant: 32), tile.heightAnchor.constraint(equalToConstant: 32),
            icon.centerXAnchor.constraint(equalTo: tile.centerXAnchor), icon.centerYAnchor.constraint(equalTo: tile.centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: 24), icon.heightAnchor.constraint(equalToConstant: 24),
            badge.leadingAnchor.constraint(equalTo: tile.leadingAnchor, constant: -6), badge.topAnchor.constraint(equalTo: tile.topAnchor, constant: -6),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    func setPlan(kind: PlanKind, stop: (number: Int, color: UIColor)?, time: String?, disclosure: Bool) {
        icon.image = MusubiIcon.uiImage(for: PlanStyle.symbol(for: kind))
        badge.isHidden = stop == nil
        if let stop { badge.set(number: stop.number, color: stop.color) }
        accessories = [.customView(configuration: .init(customView: tile, placement: .leading()))]
        if let time {
            accessories.append(.label(text: time, options: .init(
                tintColor: .secondaryLabel, font: JourneyShareStyle.rounded(.footnote, weight: .semibold, monospacedDigits: true),
                adjustsFontForContentSizeCategory: true)))
        }
        if disclosure { accessories.append(.disclosureIndicator()) }
    }
}
