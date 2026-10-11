import UIKit

final class ComposerNoticeView: UIVisualEffectView {
    static let height: CGFloat = 44

    private let icon = UIImageView(image: MusubiIcon.uiImage(for: "sparkles"))
    private let label = UILabel()
    private let pill = UILabel()
    private let pillBackground = UIView()
    private let button = UIButton(type: .system)

    var onTap: (() -> Void)?
    var symbol = "sparkles" { didSet { icon.image = MusubiIcon.uiImage(for: symbol) } }

    init() {
        super.init(effect: nil)
        let glass = UIGlassEffect(style: .regular)
        glass.isInteractive = true
        effect = glass
        cornerConfiguration = .capsule()

        icon.setContentHuggingPriority(.required, for: .horizontal)
        label.font = .systemFont(ofSize: 13)
        label.textColor = .label
        label.lineBreakMode = .byTruncatingTail
        label.numberOfLines = 1
        label.adjustsFontSizeToFitWidth = true
        label.minimumScaleFactor = 0.8
        pill.font = .systemFont(ofSize: 13, weight: .semibold)
        pill.textColor = UIColor { $0.userInterfaceStyle == .dark ? .black : .white }
        pill.setContentCompressionResistancePriority(.required, for: .horizontal)
        pillBackground.backgroundColor = UIColor { $0.userInterfaceStyle == .dark ? .white : .black }
        pillBackground.layer.cornerRadius = 14
        pillBackground.layer.cornerCurve = .continuous
        pillBackground.addSubview(pill)
        button.addAction(UIAction { [weak self] _ in self?.onTap?() }, for: .primaryActionTriggered)
        button.accessibilityIdentifier = "composer-notice"

        for view in [icon, label, pillBackground, button] { contentView.addSubview(view) }
        for view in [icon, label, pill, pillBackground, button] { view.translatesAutoresizingMaskIntoConstraints = false }
        NSLayoutConstraint.activate([
            icon.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: Spacing.m),
            icon.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: 18),
            icon.heightAnchor.constraint(equalToConstant: 18),
            label.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: Spacing.s),
            label.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
            pillBackground.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -Spacing.s),
            pillBackground.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
            pillBackground.heightAnchor.constraint(equalToConstant: 28),
            pill.leadingAnchor.constraint(equalTo: pillBackground.leadingAnchor, constant: Spacing.m),
            pill.trailingAnchor.constraint(equalTo: pillBackground.trailingAnchor, constant: -Spacing.m),
            pill.centerYAnchor.constraint(equalTo: pillBackground.centerYAnchor),
            button.topAnchor.constraint(equalTo: contentView.topAnchor),
            button.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            button.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            button.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
        ])
        labelTrailing = label.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -Spacing.l)
        labelTrailing.isActive = true
    }

    private var labelTrailing: NSLayoutConstraint!
    private var labelToPill: NSLayoutConstraint?

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    func configure(text: String?, action: String?) {
        label.text = text
        pill.text = action
        pillBackground.isHidden = action == nil
        button.accessibilityLabel = text
        button.accessibilityValue = action
        button.isUserInteractionEnabled = action != nil
        labelToPill?.isActive = false
        labelToPill = label.trailingAnchor.constraint(lessThanOrEqualTo: pillBackground.leadingAnchor, constant: -Spacing.s)
        labelToPill?.isActive = action != nil
        labelTrailing.isActive = action == nil
        label.textAlignment = .natural
    }
}
