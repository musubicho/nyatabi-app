import SwiftUI
import UIKit

struct GroupAgentAvatar: View {
    var size: CGFloat = 32

    var body: some View {
        Image(.onigiriCloud)
            .resizable()
            .scaledToFit()
            .padding(size * 0.06)
            .frame(width: size, height: size)
            .background(Color.kin.opacity(0.14), in: Circle())
            .accessibilityHidden(true)
    }
}

final class GroupAgentAvatarView: UIImageView {
    init(size: CGFloat) {
        super.init(image: UIImage(resource: .onigiriCloud))
        contentMode = .scaleAspectFit
        backgroundColor = UIColor.kin.withAlphaComponent(0.14)
        layer.cornerRadius = size / 2
        clipsToBounds = true
        translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([widthAnchor.constraint(equalToConstant: size), heightAnchor.constraint(equalToConstant: size)])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    static func image(size: CGFloat) -> UIImage {
        let bounds = CGRect(x: 0, y: 0, width: size, height: size)
        return UIGraphicsImageRenderer(bounds: bounds).image { _ in
            UIColor.kin.withAlphaComponent(0.14).setFill()
            UIBezierPath(ovalIn: bounds).fill()
            UIImage(resource: .onigiriCloud).draw(in: bounds.insetBy(dx: size * 0.06, dy: size * 0.06))
        }
    }
}

struct GroupAgentTypingConfiguration: UIContentConfiguration {
    func makeContentView() -> UIView & UIContentView { GroupAgentTypingView(configuration: self) }
    func updated(for state: UIConfigurationState) -> GroupAgentTypingConfiguration { self }
}

private final class GroupAgentTypingView: UIView, UIContentView {
    var configuration: UIContentConfiguration

    init(configuration: UIContentConfiguration) {
        self.configuration = configuration
        super.init(frame: .zero)
        let avatar = GroupAgentAvatarView(size: 32)
        let bubble = TypingBubbleView()
        bubble.isAccessibilityElement = false
        let label = UILabel()
        label.text = String(localized: "Musubi is thinking…")
        label.font = .preferredFont(forTextStyle: .caption2)
        label.adjustsFontForContentSizeCategory = true
        label.textColor = .secondaryLabel
        let column = UIStackView(arrangedSubviews: [bubble, label])
        column.axis = .vertical
        column.alignment = .leading
        column.spacing = Spacing.xs
        let row = UIStackView(arrangedSubviews: [avatar, column])
        row.alignment = .top
        row.spacing = Spacing.s
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: topAnchor, constant: 3),
            row.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -3),
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Spacing.l),
            row.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -Spacing.l),
        ])
        isAccessibilityElement = true
        accessibilityLabel = label.text
        accessibilityIdentifier = "group-agent-typing"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }
}
