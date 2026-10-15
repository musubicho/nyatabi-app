import LedgerDomain
import UIKit

final class LedgerMembersView: UIStackView {
    init(me: String, members: [String], myAvatar: String?) {
        super.init(frame: .zero)
        spacing = Spacing.s + 2
        alignment = .center
        let tints: [UIColor] = [.kin, .matcha, .secondaryLabel]
        let discs = UIStackView(arrangedSubviews: ([me] + members).prefix(4).enumerated().map { index, name in
            MemberDisc(name: name, avatar: index == 0 ? myAvatar : nil, tint: index == 0 ? .accent : tints[(index - 1) % tints.count])
        })
        discs.spacing = -10
        discs.isAccessibilityElement = false
        discs.accessibilityElementsHidden = true
        discs.setContentHuggingPriority(.required, for: .horizontal)
        let font = UIFont.appPreferredFont(forTextStyle: .subheadline)
        let text = NSMutableAttributedString(string: me, attributes: [.font: UIFont.preferredFont(.subheadline, weight: .semibold), .foregroundColor: UIColor.accent])
        text.append(NSAttributedString(string: members.map { String(localized: "list.separator", defaultValue: ", ") + $0 }.joined(),
                                       attributes: [.font: font, .foregroundColor: UIColor.secondaryLabel]))
        let label = UILabel()
        label.attributedText = text
        label.numberOfLines = 0
        label.accessibilityLabel = ([String(localized: "\(me) (me)")] + members).formatted(.list(type: .and))
        addArrangedSubview(discs)
        addArrangedSubview(label)
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError() }
}

// The 32pt card-colored disc behind a 28pt avatar stands in for SwiftUI's 2pt stroke centered on a 30pt circle.
private final class MemberDisc: UIView {
    init(name: String, avatar: String?, tint: UIColor) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        backgroundColor = .cardBackground
        layer.cornerRadius = 16
        let disc = UIView()
        disc.layer.cornerRadius = 14
        disc.clipsToBounds = true
        let content: UIView
        if let avatar, let image = UIImage(named: "avatar-" + avatar) {
            disc.backgroundColor = UIColor.kin.withAlphaComponent(0.14)
            let view = UIImageView(image: image)
            view.contentMode = .scaleAspectFit
            content = view
        } else {
            let letter = UILabel()
            letter.textAlignment = .center
            if avatar != nil {
                let palette: [UIColor] = [.systemIndigo, .systemGreen, .systemOrange, .systemPink, .systemTeal, .systemPurple, .systemBlue, .systemBrown]
                disc.backgroundColor = palette[name.unicodeScalars.reduce(0) { $0 + Int($1.value) } % palette.count]
                letter.text = name.prefix(1).uppercased()
                letter.font = .systemFont(ofSize: 30 * 0.46, weight: .semibold)
                letter.textColor = .white
            } else {
                disc.backgroundColor = tint.withAlphaComponent(0.16)
                letter.text = String(name.prefix(1))
                letter.font = .preferredFont(.caption1, weight: .bold)
                letter.textColor = tint
            }
            content = letter
        }
        for view in [disc, content] { view.translatesAutoresizingMaskIntoConstraints = false }
        addSubview(disc)
        disc.addSubview(content)
        let pad: CGFloat = content is UIImageView ? 30 * 0.06 - 1 : -1
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 32),
            heightAnchor.constraint(equalToConstant: 32),
            disc.widthAnchor.constraint(equalToConstant: 28),
            disc.heightAnchor.constraint(equalToConstant: 28),
            disc.centerXAnchor.constraint(equalTo: centerXAnchor),
            disc.centerYAnchor.constraint(equalTo: centerYAnchor),
            content.topAnchor.constraint(equalTo: disc.topAnchor, constant: pad),
            content.leadingAnchor.constraint(equalTo: disc.leadingAnchor, constant: pad),
            content.trailingAnchor.constraint(equalTo: disc.trailingAnchor, constant: -pad),
            content.bottomAnchor.constraint(equalTo: disc.bottomAnchor, constant: -pad),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }
}

final class LedgerStaysBar: UIStackView {
    private static let tints: [UIColor] = [.systemPurple, .systemTeal]
    private let bar = UIView()
    private var spans: [(label: UILabel, offset: CGFloat, width: CGFloat)] = []

    init(stays: [LedgerProposal.Stay], startsOn: String, endsOn: String) {
        super.init(frame: .zero)
        axis = .vertical
        spacing = Spacing.xs
        let title = UILabel()
        title.text = String(localized: "Where to stay")
        title.font = .appPreferredFont(forTextStyle: .footnote)
        title.adjustsFontForContentSizeCategory = true
        title.textColor = .secondaryLabel
        addArrangedSubview(title)
        addArrangedSubview(bar)
        bar.heightAnchor.constraint(equalToConstant: 34).isActive = true
        let total = CGFloat(max(1, LocalClock.days(from: startsOn, to: endsOn) ?? 0))
        for (index, stay) in stays.enumerated() {
            let nights = LocalClock.days(from: stay.checkIn, to: stay.checkOut) ?? 1
            let tint = Self.tints[index % Self.tints.count]
            let label = UILabel()
            label.text = "\(stay.area) · \(String(localized: "\(nights) nights"))"
            label.font = .preferredFont(.footnote, weight: .semibold)
            label.textColor = tint
            label.textAlignment = .center
            label.adjustsFontSizeToFitWidth = true
            label.minimumScaleFactor = 0.7
            label.backgroundColor = tint.withAlphaComponent(0.16)
            label.layer.cornerRadius = 8
            label.layer.cornerCurve = .continuous
            label.clipsToBounds = true
            bar.addSubview(label)
            spans.append((label, CGFloat(LocalClock.days(from: startsOn, to: stay.checkIn) ?? 0) / total, CGFloat(nights) / total))
        }
        isAccessibilityElement = true
        accessibilityLabel = ([title] + spans.map(\.label)).compactMap(\.text).joined(separator: ", ")
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        let width = bar.bounds.width
        for span in spans {
            span.label.frame = CGRect(x: width * span.offset, y: 0, width: max(0, width * span.width - 3), height: 34)
        }
    }
}

final class LedgerCreatedRow: UIControl {
    init(cover: String, name: String, detail: String, action: @escaping @MainActor () -> Void) {
        super.init(frame: .zero)
        backgroundColor = .cardBackground
        layer.cornerRadius = Spacing.radius + 4
        layer.cornerCurve = .continuous
        let image = UIImageView(image: UIImage(named: "cover-" + cover))
        image.contentMode = .scaleAspectFit
        let badge = UIView()
        badge.backgroundColor = .cardBackground
        badge.layer.cornerRadius = 11
        let check = UIImageView(image: UIImage(systemName: "checkmark", withConfiguration: UIImage.SymbolConfiguration(pointSize: 10, weight: .heavy)))
        check.tintColor = .white
        check.contentMode = .center
        check.backgroundColor = .matcha
        check.layer.cornerRadius = 9
        check.clipsToBounds = true
        let title = UILabel()
        title.text = name
        title.font = .preferredFont(.body, weight: .semibold)
        let subtitle = UILabel()
        subtitle.text = detail
        subtitle.font = .appPreferredFont(forTextStyle: .caption1)
        subtitle.textColor = .secondaryLabel
        let text = UIStackView(arrangedSubviews: [title, subtitle])
        text.axis = .vertical
        text.spacing = 2
        let open = UILabel()
        open.text = String(localized: "Open")
        open.font = .preferredFont(.subheadline, weight: .semibold)
        open.textColor = .tintColor
        let chevron = UIImageView(image: UIImage(systemName: "chevron.right", withConfiguration: UIImage.SymbolConfiguration(font: .preferredFont(.caption1, weight: .semibold))))
        chevron.tintColor = .tintColor
        for view in [open, chevron] {
            view.setContentHuggingPriority(.required, for: .horizontal)
            view.setContentCompressionResistancePriority(.required, for: .horizontal)
        }
        let row = UIStackView(arrangedSubviews: [image, text, open, chevron])
        row.spacing = Spacing.m
        row.alignment = .center
        row.isUserInteractionEnabled = false
        for view in [row, badge, check] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: topAnchor, constant: Spacing.m + 2),
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Spacing.l),
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Spacing.l),
            row.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -Spacing.m - 2),
            image.widthAnchor.constraint(equalToConstant: 48),
            image.heightAnchor.constraint(equalToConstant: 48),
            badge.widthAnchor.constraint(equalToConstant: 22),
            badge.heightAnchor.constraint(equalToConstant: 22),
            badge.trailingAnchor.constraint(equalTo: image.trailingAnchor, constant: 5),
            badge.bottomAnchor.constraint(equalTo: image.bottomAnchor, constant: 5),
            check.widthAnchor.constraint(equalToConstant: 18),
            check.heightAnchor.constraint(equalToConstant: 18),
            check.centerXAnchor.constraint(equalTo: badge.centerXAnchor),
            check.centerYAnchor.constraint(equalTo: badge.centerYAnchor),
        ])
        badge.isUserInteractionEnabled = false
        check.isUserInteractionEnabled = false
        addAction(UIAction { _ in action() }, for: .touchUpInside)
        isAccessibilityElement = true
        accessibilityTraits = .button
        accessibilityLabel = name
        accessibilityValue = detail
        accessibilityHint = open.text
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var isHighlighted: Bool {
        didSet { alpha = isHighlighted ? 0.6 : 1 }
    }
}
