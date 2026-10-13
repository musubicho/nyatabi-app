import LedgerDomain
import UIKit

final class JourneyShareListCell: UICollectionViewListCell {
    private let tile = UIView()
    private let icon = UIImageView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        tile.backgroundColor = UIColor.iconInk.withAlphaComponent(0.06)
        tile.layer.cornerRadius = 8
        tile.isAccessibilityElement = false
        icon.contentMode = .scaleAspectFit
        icon.translatesAutoresizingMaskIntoConstraints = false
        tile.addSubview(icon)
        NSLayoutConstraint.activate([
            tile.widthAnchor.constraint(equalToConstant: 32), tile.heightAnchor.constraint(equalToConstant: 32),
            icon.centerXAnchor.constraint(equalTo: tile.centerXAnchor), icon.centerYAnchor.constraint(equalTo: tile.centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: 24), icon.heightAnchor.constraint(equalToConstant: 24),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    func setPlanKind(_ kind: PlanKind) {
        icon.image = MusubiIcon.uiImage(for: PlanStyle.symbol(for: kind))
        accessories = [.customView(configuration: .init(customView: tile, placement: .leading()))]
    }
}
