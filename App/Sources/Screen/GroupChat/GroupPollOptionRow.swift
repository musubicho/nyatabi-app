import UIKit

final class GroupPollOptionRow: UIControl {
    private let fill = UIView()
    private let check = UIView()
    private let checkmark = UIImageView(image: UIImage(systemName: "checkmark"))
    private let title = UILabel()
    private let detail = UILabel()
    private let faces = UIStackView()
    private let count = UILabel()
    private var fillWidth: NSLayoutConstraint?
    private var tapAction: (() -> Void)?

    override var isHighlighted: Bool {
        didSet {
            guard tapAction != nil else { return }
            UIView.animate(withDuration: 0.15, delay: 0, options: [.allowUserInteraction, .beginFromCurrentState]) {
                self.alpha = self.isHighlighted ? 0.6 : 1
            }
        }
    }

    init() {
        super.init(frame: .zero)
        backgroundColor = .pageBackground
        layer.cornerRadius = Spacing.m
        layer.cornerCurve = .continuous
        clipsToBounds = true
        fill.backgroundColor = UIColor.accent.withAlphaComponent(0.1)
        fill.isUserInteractionEnabled = false
        check.layer.cornerRadius = 6
        check.layer.cornerCurve = .continuous
        check.layer.borderWidth = 1.5
        checkmark.tintColor = .onAccent
        checkmark.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 11, weight: .bold)
        checkmark.translatesAutoresizingMaskIntoConstraints = false
        check.addSubview(checkmark)
        title.font = .preferredFont(.subheadline, weight: .semibold)
        detail.font = .preferredFont(forTextStyle: .caption1)
        detail.textColor = .secondaryLabel
        count.font = .monospacedDigitSystemFont(ofSize: UIFont.preferredFont(forTextStyle: .footnote).pointSize, weight: .semibold)
        count.textColor = .secondaryLabel
        for label in [title, detail, count] { label.adjustsFontForContentSizeCategory = true }
        title.numberOfLines = 2
        faces.spacing = -6
        let text = UIStackView(arrangedSubviews: [title, detail])
        text.axis = .vertical
        text.spacing = 1
        let row = UIStackView(arrangedSubviews: [check, text, faces, count])
        row.alignment = .center
        row.spacing = Spacing.m
        row.setCustomSpacing(Spacing.s, after: faces)
        row.isUserInteractionEnabled = false
        text.setContentHuggingPriority(.defaultLow, for: .horizontal)
        for view in [fill, row] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        NSLayoutConstraint.activate([
            heightAnchor.constraint(greaterThanOrEqualToConstant: 48),
            fill.topAnchor.constraint(equalTo: topAnchor),
            fill.bottomAnchor.constraint(equalTo: bottomAnchor),
            fill.leadingAnchor.constraint(equalTo: leadingAnchor),
            check.widthAnchor.constraint(equalToConstant: 20),
            check.heightAnchor.constraint(equalToConstant: 20),
            checkmark.centerXAnchor.constraint(equalTo: check.centerXAnchor),
            checkmark.centerYAnchor.constraint(equalTo: check.centerYAnchor),
            row.topAnchor.constraint(equalTo: topAnchor, constant: Spacing.s + 2),
            row.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -Spacing.s - 2),
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Spacing.m),
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Spacing.m),
        ])
        addAction(UIAction { [weak self] _ in self?.tapAction?() }, for: .primaryActionTriggered)
        isAccessibilityElement = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    func show(_ option: GroupPollPresentation.Option, checkable: Bool, onTap: (() -> Void)?) {
        tapAction = onTap
        isEnabled = onTap != nil
        title.text = option.title
        detail.text = option.detail
        detail.isHidden = option.detail == nil
        check.isHidden = !checkable
        check.backgroundColor = option.mine ? .accent : .clear
        check.layer.borderColor = (option.mine ? UIColor.accent : UIColor.separator).cgColor
        checkmark.isHidden = !option.mine
        count.text = option.voters.isEmpty ? nil : "\(option.voters.count)"
        faces.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for voter in option.voters.prefix(4) { faces.addArrangedSubview(Self.face(voter)) }
        fill.backgroundColor = UIColor.accent.withAlphaComponent(option.winner ? 0.16 : 0.1)
        fillWidth?.isActive = false
        fillWidth = fill.widthAnchor.constraint(equalTo: widthAnchor, multiplier: max(0.0001, min(1, option.share)))
        fillWidth?.isActive = true
        accessibilityLabel = option.title
        let votes = String(localized: "\(option.voters.count) votes")
        accessibilityValue = [option.detail, votes, option.voters.map(\.name).joined(separator: ", ")].compactMap { $0?.isEmpty == false ? $0 : nil }.joined(separator: ", ")
        accessibilityTraits = onTap == nil ? .staticText : option.mine ? [.button, .selected] : .button
    }

    private static func face(_ voter: GroupPollPresentation.Voter) -> UIView {
        let side: CGFloat = 20
        let image = UIImageView(image: AvatarArtwork.image(name: voter.name, avatar: voter.avatar, side: side * 3))
        image.contentMode = .scaleAspectFill
        image.layer.cornerRadius = side / 2
        image.layer.borderWidth = 2
        image.layer.borderColor = UIColor.pageBackground.cgColor
        image.clipsToBounds = true
        image.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([image.widthAnchor.constraint(equalToConstant: side), image.heightAnchor.constraint(equalToConstant: side)])
        guard voter.proxied else { return image }
        let badge = UIImageView(image: UIImage(named: "musubi-guest"))
        badge.backgroundColor = .cardBackground
        badge.layer.cornerRadius = 5
        badge.clipsToBounds = true
        badge.translatesAutoresizingMaskIntoConstraints = false
        let holder = UIView()
        holder.translatesAutoresizingMaskIntoConstraints = false
        holder.addSubview(image)
        holder.addSubview(badge)
        NSLayoutConstraint.activate([
            holder.widthAnchor.constraint(equalToConstant: side), holder.heightAnchor.constraint(equalToConstant: side),
            image.centerXAnchor.constraint(equalTo: holder.centerXAnchor), image.centerYAnchor.constraint(equalTo: holder.centerYAnchor),
            badge.widthAnchor.constraint(equalToConstant: 10), badge.heightAnchor.constraint(equalToConstant: 10),
            badge.trailingAnchor.constraint(equalTo: holder.trailingAnchor, constant: 2), badge.bottomAnchor.constraint(equalTo: holder.bottomAnchor, constant: 2),
        ])
        return holder
    }
}
