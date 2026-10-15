import UIKit

final class GroupLocationCard: UIControl {
    var subtitle: String? {
        didSet {
            subtitleLabel.text = subtitle
            subtitleLabel.isHidden = subtitle == nil
            accessibilityValue = subtitle
        }
    }
    override var isEnabled: Bool {
        didSet {
            content.alpha = isEnabled ? 1 : 0.45
            accessibilityTraits = isEnabled ? .button : [.button, .notEnabled]
        }
    }
    override var isHighlighted: Bool {
        didSet {
            guard onTap != nil else { return }
            UIView.animate(withDuration: 0.15, delay: 0, options: [.allowUserInteraction, .beginFromCurrentState]) {
                self.content.alpha = self.isHighlighted ? 0.5 : self.isEnabled ? 1 : 0.45
            }
        }
    }
    private let onTap: (() -> Void)?
    private let titleLabel = UILabel()
    private let subtitleLabel = UILabel()
    private let content = UIStackView()

    init(symbol: String?, tint: UIColor = .accent, title: String, trailing: UIView? = nil, footer: UIView? = nil, onTap: (() -> Void)? = nil) {
        self.onTap = onTap
        super.init(frame: .zero)
        backgroundColor = .cardBackground
        layer.cornerRadius = Spacing.radius
        layer.cornerCurve = .continuous
        titleLabel.text = title
        titleLabel.font = .preferredFont(.body, weight: .medium)
        subtitleLabel.font = .preferredFont(forTextStyle: .footnote)
        subtitleLabel.textColor = .secondaryLabel
        subtitleLabel.isHidden = true
        for label in [titleLabel, subtitleLabel] {
            label.numberOfLines = 0
            label.adjustsFontForContentSizeCategory = true
        }
        let text = UIStackView(arrangedSubviews: [titleLabel, subtitleLabel])
        text.axis = .vertical
        text.spacing = 2
        let row = UIStackView(arrangedSubviews: [symbol.map { Self.tile($0, tint: tint) }, text, trailing].compactMap { $0 })
        row.alignment = .center
        row.spacing = Spacing.m
        content.addArrangedSubview(row)
        if let footer { content.addArrangedSubview(footer) }
        content.axis = .vertical
        content.spacing = Spacing.m
        content.isUserInteractionEnabled = onTap == nil
        content.translatesAutoresizingMaskIntoConstraints = false
        addSubview(content)
        NSLayoutConstraint.activate([
            content.topAnchor.constraint(equalTo: topAnchor, constant: Spacing.m),
            content.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -Spacing.m),
            content.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Spacing.l),
            content.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Spacing.l),
        ])
        if onTap != nil {
            isAccessibilityElement = true
            accessibilityLabel = title
            accessibilityTraits = .button
            addAction(UIAction { [weak self] _ in self?.onTap?() }, for: .touchUpInside)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func accessibilityActivate() -> Bool {
        guard onTap != nil, isEnabled else { return false }
        sendActions(for: .touchUpInside)
        return true
    }

    private static func tile(_ symbol: String, tint: UIColor) -> UIView {
        let plate = UIView()
        plate.backgroundColor = tint.withAlphaComponent(0.16)
        plate.layer.cornerRadius = Spacing.s
        plate.layer.cornerCurve = .continuous
        plate.isUserInteractionEnabled = false
        let icon = UIImageView(image: MusubiIcon.uiImage(for: symbol))
        icon.contentMode = .scaleAspectFit
        icon.translatesAutoresizingMaskIntoConstraints = false
        plate.addSubview(icon)
        plate.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            plate.widthAnchor.constraint(equalToConstant: 32),
            plate.heightAnchor.constraint(equalToConstant: 32),
            icon.centerXAnchor.constraint(equalTo: plate.centerXAnchor),
            icon.centerYAnchor.constraint(equalTo: plate.centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: 24),
            icon.heightAnchor.constraint(equalToConstant: 24),
        ])
        return plate
    }
}

final class GroupChipFlow: UIView {
    private var measuredWidth: CGFloat = 0

    init(_ chips: [UIView]) {
        super.init(frame: .zero)
        chips.forEach(addSubview)
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (self: Self, _) in self.invalidateIntrinsicContentSize() }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var intrinsicContentSize: CGSize {
        CGSize(width: UIView.noIntrinsicMetric, height: arrange(in: measuredWidth > 0 ? measuredWidth : .greatestFiniteMagnitude, apply: false))
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        _ = arrange(in: bounds.width, apply: true)
        if bounds.width != measuredWidth {
            measuredWidth = bounds.width
            invalidateIntrinsicContentSize()
        }
    }

    private func arrange(in width: CGFloat, apply: Bool) -> CGFloat {
        var x: CGFloat = 0, y: CGFloat = 0, line: CGFloat = 0
        for chip in subviews {
            let size = chip.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize)
            if x > 0, x + size.width > width {
                x = 0
                y += line + Spacing.s
                line = 0
            }
            if apply {
                chip.bounds = CGRect(origin: .zero, size: CGSize(width: min(size.width, width), height: size.height))
                chip.center = CGPoint(x: x + min(size.width, width) / 2, y: y + size.height / 2)
            }
            x += size.width + Spacing.s
            line = max(line, size.height)
        }
        return y + line
    }
}
