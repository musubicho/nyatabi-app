import LedgerDomain
import UIKit

final class ChoiceChips: UIView {
    var onSelect: ((Int) -> Void)?
    private let stack = UIStackView()
    private var buttons: [UIButton] = []

    init(titles: [String], identifier: String) {
        super.init(frame: .zero)
        stack.axis = .horizontal
        stack.spacing = Spacing.s
        stack.alignment = .center
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor),
        ])
        for (index, title) in titles.enumerated() {
            let button = UIButton(configuration: .plain(), primaryAction: UIAction { [weak self] _ in self?.onSelect?(index) })
            button.configuration?.title = title
            button.configuration?.cornerStyle = .capsule
            button.configuration?.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 14, bottom: 6, trailing: 14)
            button.accessibilityIdentifier = "\(identifier)-\(index)"
            button.configuration?.titleLineBreakMode = .byClipping
            button.setContentHuggingPriority(.required, for: .horizontal)
            button.setContentCompressionResistancePriority(.required, for: .horizontal)
            button.heightAnchor.constraint(greaterThanOrEqualToConstant: 32).isActive = true
            buttons.append(button)
            stack.addArrangedSubview(button)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    func update(selected: Int, enabled: Bool) {
        for (index, button) in buttons.enumerated() {
            let chosen = index == selected
            button.isEnabled = enabled
            button.isSelected = chosen
            button.configuration?.baseForegroundColor = chosen ? .tintColor : .label
            button.configuration?.background.backgroundColor = chosen ? UIColor.tintColor.withAlphaComponent(0.1) : UIColor.label.withAlphaComponent(0.06)
            button.configuration?.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
                var attributes = attributes
                attributes.font = UIFont.preferredFont(forTextStyle: .subheadline).withWeight(chosen ? .semibold : .regular)
                return attributes
            }
            button.accessibilityTraits = chosen ? [.button, .selected] : .button
        }
    }
}

final class HostedViewCell: UICollectionViewListCell {
    enum Placement { case leading(inset: CGFloat), trailing, fill(height: CGFloat) }

    private weak var hosted: UIView?

    func host(_ next: UIView, _ placement: Placement) {
        guard hosted !== next || next.superview !== contentView else { return }
        if let hosted, hosted.superview === contentView { hosted.removeFromSuperview() }
        next.removeFromSuperview()
        hosted = next
        next.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(next)
        let margins = contentView.layoutMarginsGuide
        switch placement {
        case .leading(let inset):
            NSLayoutConstraint.activate([
                next.topAnchor.constraint(equalTo: contentView.topAnchor),
                next.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -Spacing.m),
                next.leadingAnchor.constraint(equalTo: margins.leadingAnchor, constant: inset),
                next.trailingAnchor.constraint(lessThanOrEqualTo: margins.trailingAnchor),
            ])
        case .trailing:
            NSLayoutConstraint.activate([
                next.topAnchor.constraint(equalTo: contentView.topAnchor),
                next.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -Spacing.m),
                next.leadingAnchor.constraint(greaterThanOrEqualTo: margins.leadingAnchor),
                next.trailingAnchor.constraint(equalTo: margins.trailingAnchor),
            ])
        case .fill(let height):
            NSLayoutConstraint.activate([
                next.topAnchor.constraint(equalTo: contentView.topAnchor),
                next.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
                next.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
                next.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
                next.heightAnchor.constraint(equalToConstant: height),
            ])
        }
    }
}

final class TrackThumbnailView: UIView {
    var segments: [TrackSegment] = [] {
        didSet { setNeedsDisplay() }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = UIColor.kin.withAlphaComponent(0.08)
        isAccessibilityElement = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func draw(_ rect: CGRect) {
        let all = segments.flatMap(\.points)
        guard let first = all.first else { return }
        let scale = cos(first.latitude * .pi / 180)
        let xs = all.map { $0.longitude * scale }, ys = all.map(\.latitude)
        guard let minX = xs.min(), let maxX = xs.max(), let minY = ys.min(), let maxY = ys.max() else { return }
        let frame = bounds.insetBy(dx: Spacing.xl, dy: Spacing.l)
        let fit = min(frame.width / max(maxX - minX, 0.001), frame.height / max(maxY - minY, 0.001))
        let offset = CGPoint(x: frame.midX - (minX + maxX) / 2 * fit, y: frame.midY + (minY + maxY) / 2 * fit)
        for segment in segments where segment.points.count > 1 {
            let path = UIBezierPath()
            for (index, point) in segment.points.enumerated() {
                let at = CGPoint(x: offset.x + point.longitude * scale * fit, y: offset.y - point.latitude * fit)
                if index == 0 { path.move(to: at) } else { path.addLine(to: at) }
            }
            path.lineWidth = segment.trip ? 3 : 2
            path.lineCapStyle = .round
            path.lineJoinStyle = .round
            (segment.trip ? UIColor.tintColor : UIColor.kin).setStroke()
            path.stroke()
        }
    }
}

final class LifetimeCardCell: UICollectionViewListCell {
    let thumbnail = TrackThumbnailView()
    let title = UILabel()
    let subtitle = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        title.font = UIFont.preferredFont(forTextStyle: .body).withWeight(.medium)
        title.adjustsFontForContentSizeCategory = true
        subtitle.font = UIFont.monospacedDigitSystemFont(ofSize: UIFont.preferredFont(forTextStyle: .footnote).pointSize, weight: .regular)
        subtitle.textColor = .secondaryLabel
        subtitle.numberOfLines = 0
        let labels = UIStackView(arrangedSubviews: [title, subtitle])
        labels.axis = .vertical
        labels.spacing = 2
        let chevron = UIImageView(image: UIImage(systemName: "chevron.right", withConfiguration: UIImage.SymbolConfiguration(textStyle: .footnote, scale: .medium)))
        chevron.tintColor = .tertiaryLabel
        chevron.setContentHuggingPriority(.required, for: .horizontal)
        let row = UIStackView(arrangedSubviews: [labels, chevron])
        row.alignment = .center
        row.spacing = Spacing.m
        for view in [thumbnail, row] as [UIView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            contentView.addSubview(view)
        }
        let margins = contentView.layoutMarginsGuide
        NSLayoutConstraint.activate([
            thumbnail.topAnchor.constraint(equalTo: contentView.topAnchor),
            thumbnail.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            thumbnail.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            thumbnail.heightAnchor.constraint(equalToConstant: 140),
            row.topAnchor.constraint(equalTo: thumbnail.bottomAnchor, constant: Spacing.m),
            row.leadingAnchor.constraint(equalTo: margins.leadingAnchor),
            row.trailingAnchor.constraint(equalTo: margins.trailingAnchor),
            row.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -Spacing.m),
        ])
        isAccessibilityElement = true
        accessibilityTraits = .button
        accessibilityIdentifier = "footprint-lifetime"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }
}

private extension UIFont {
    func withWeight(_ weight: UIFont.Weight) -> UIFont {
        UIFont.systemFont(ofSize: pointSize, weight: weight)
    }
}
