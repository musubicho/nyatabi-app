import UIKit

final class ComposerNoticeView: UIView {
    static let height: CGFloat = 44

    private let icon = UIImageView(image: MusubiIcon.uiImage(for: "sparkles"))
    private let label = UILabel()
    private let pill = UILabel()
    private let pillBackground = UIView()
    private let button = UIButton(type: .system)
    private let hairline = UIView()
    private let close = UIButton.capsule(.neutral)
    private let closeHit = UIButton()
    private let inline: Bool

    var onTap: (() -> Void)?
    var symbol = "sparkles" { didSet { icon.image = MusubiIcon.uiImage(for: symbol) } }

    init(inline: Bool = true) {
        self.inline = inline
        super.init(frame: .zero)
        clipsToBounds = true
        hairline.backgroundColor = .separator
        hairline.isHidden = !inline
        close.configuration?.image = UIImage(systemName: "xmark", withConfiguration: UIImage.SymbolConfiguration(pointSize: 11, weight: .bold))?
            .withTintColor(.secondaryLabel, renderingMode: .alwaysOriginal)
        close.configuration?.contentInsets = .zero
        close.isUserInteractionEnabled = false
        close.isAccessibilityElement = false
        // The capsule's own press handler resets its transform, so the smaller look lives on a wrapper and a full-size control takes the touches.
        closeHit.addAction(UIAction { [weak self] _ in self?.onTap?() }, for: .primaryActionTriggered)
        closeHit.addAction(UIAction { [weak self] _ in self?.close.isHighlighted = true }, for: [.touchDown, .touchDragEnter])
        closeHit.addAction(UIAction { [weak self] _ in self?.close.isHighlighted = false }, for: [.touchUpInside, .touchUpOutside, .touchDragExit, .touchCancel])
        closeHit.isHidden = true
        let closeBox = UIView()
        closeBox.isUserInteractionEnabled = false
        closeBox.transform = CGAffineTransform(scaleX: 16.0 / 28, y: 16.0 / 28)
        closeBox.addSubview(close)
        closeBox.translatesAutoresizingMaskIntoConstraints = false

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
        (inline ? closeHit : button).accessibilityIdentifier = "composer-notice"

        for view in [icon, label, pillBackground, button, hairline, closeBox, closeHit] { addSubview(view) }
        for view in [icon, label, pill, pillBackground, button, hairline, close, closeHit] { view.translatesAutoresizingMaskIntoConstraints = false }
        NSLayoutConstraint.activate([
            icon.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Spacing.l),
            icon.centerYAnchor.constraint(equalTo: centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: 18),
            icon.heightAnchor.constraint(equalToConstant: 18),
            label.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: Spacing.s),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
            pillBackground.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Spacing.s),
            pillBackground.centerYAnchor.constraint(equalTo: centerYAnchor),
            pillBackground.heightAnchor.constraint(equalToConstant: 28),
            pill.leadingAnchor.constraint(equalTo: pillBackground.leadingAnchor, constant: Spacing.m),
            pill.trailingAnchor.constraint(equalTo: pillBackground.trailingAnchor, constant: -Spacing.m),
            pill.centerYAnchor.constraint(equalTo: pillBackground.centerYAnchor),
            button.topAnchor.constraint(equalTo: topAnchor),
            button.bottomAnchor.constraint(equalTo: bottomAnchor),
            button.leadingAnchor.constraint(equalTo: leadingAnchor),
            button.trailingAnchor.constraint(equalTo: trailingAnchor),
            hairline.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Spacing.m),
            hairline.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Spacing.m),
            hairline.bottomAnchor.constraint(equalTo: bottomAnchor),
            hairline.heightAnchor.constraint(equalToConstant: 0.5),
            closeBox.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Spacing.s),
            closeBox.centerYAnchor.constraint(equalTo: centerYAnchor),
            closeBox.widthAnchor.constraint(equalToConstant: 28),
            closeBox.heightAnchor.constraint(equalToConstant: 28),
            close.topAnchor.constraint(equalTo: closeBox.topAnchor),
            close.bottomAnchor.constraint(equalTo: closeBox.bottomAnchor),
            close.leadingAnchor.constraint(equalTo: closeBox.leadingAnchor),
            close.trailingAnchor.constraint(equalTo: closeBox.trailingAnchor),
            closeHit.trailingAnchor.constraint(equalTo: trailingAnchor),
            closeHit.topAnchor.constraint(equalTo: topAnchor),
            closeHit.bottomAnchor.constraint(equalTo: bottomAnchor),
            closeHit.widthAnchor.constraint(equalToConstant: 44),
        ])
        labelTrailing = label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Spacing.l)
        labelTrailing.isActive = true
        labelToAction = label.trailingAnchor.constraint(lessThanOrEqualTo: (inline ? closeHit : pillBackground).leadingAnchor, constant: -Spacing.s)
    }

    private var labelTrailing: NSLayoutConstraint!
    private var labelToAction: NSLayoutConstraint!

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    func configure(text: String?, action: String?) {
        label.text = text
        pill.text = action
        pillBackground.isHidden = inline || action == nil
        close.isHidden = !inline || action == nil
        closeHit.isHidden = close.isHidden
        closeHit.accessibilityLabel = action
        button.accessibilityLabel = text
        button.accessibilityValue = inline ? nil : action
        button.isUserInteractionEnabled = !inline && action != nil
        labelTrailing.isActive = false
        labelToAction.isActive = action != nil
        labelTrailing.isActive = action == nil
        label.textAlignment = .natural
    }
}

final class ComposerFloatingNotice: UIVisualEffectView {
    let notice = ComposerNoticeView(inline: false)
    var isShown = true {
        didSet {
            guard isShown != oldValue else { return }
            effect = isShown ? Self.glass : nil
            notice.alpha = isShown ? 1 : 0
        }
    }

    private static var glass: UIGlassEffect {
        let glass = UIGlassEffect(style: .regular)
        glass.isInteractive = true
        return glass
    }

    init() {
        super.init(effect: Self.glass)
        cornerConfiguration = .capsule()
        notice.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(notice)
        NSLayoutConstraint.activate([
            notice.topAnchor.constraint(equalTo: contentView.topAnchor),
            notice.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            notice.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            notice.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }
}
