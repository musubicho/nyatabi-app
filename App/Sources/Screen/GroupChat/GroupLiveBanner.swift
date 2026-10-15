import SwiftUI
import UIKit

final class GroupLiveBanner: UIView {
    static let height: CGFloat = 52
    private static let avatarSide: CGFloat = 30

    var onOpen: () -> Void = {}
    var onStop: () -> Void = {}
    var isStopping = false { didSet { updateStop() } }
    private(set) var state: GroupLiveBannerState?
    private var online = false

    private let capsule = UIVisualEffectView(effect: nil)
    private let opener = UIControl()
    private let avatars = UIHostingController(rootView: GroupLiveAvatars(sharers: []))
    private let titleLabel = UILabel()
    private let detailLabel = UILabel()
    private let stopButton = UIButton.capsule(.neutral, small: true)
    private let stopBox = UIView()
    private var textTrailing: NSLayoutConstraint?

    override init(frame: CGRect) {
        super.init(frame: frame)
        let glass = UIGlassEffect(style: .regular)
        glass.isInteractive = true
        capsule.effect = glass
        capsule.cornerConfiguration = .capsule()
        avatars.view.backgroundColor = .clear
        avatars.sizingOptions = .intrinsicContentSize
        avatars.view.isUserInteractionEnabled = false
        avatars.view.setContentHuggingPriority(.required, for: .horizontal)
        avatars.view.setContentCompressionResistancePriority(.required, for: .horizontal)
        titleLabel.font = .preferredFont(.subheadline, weight: .semibold)
        titleLabel.textColor = .label
        detailLabel.font = .preferredFont(forTextStyle: .caption1)
        detailLabel.textColor = .secondaryLabel
        for label in [titleLabel, detailLabel] {
            label.adjustsFontForContentSizeCategory = true
            label.lineBreakMode = .byTruncatingTail
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        }
        let text = UIStackView(arrangedSubviews: [titleLabel, detailLabel])
        text.axis = .vertical
        text.spacing = 1
        text.isUserInteractionEnabled = false
        opener.isAccessibilityElement = true
        opener.accessibilityTraits = .button
        opener.accessibilityIdentifier = "group-live-banner"
        opener.addAction(UIAction { [weak self] _ in self?.onOpen() }, for: .touchUpInside)
        stopButton.configuration?.title = String(localized: "liveBanner.stop", defaultValue: "Stop")
        stopButton.accessibilityLabel = String(localized: "Stop Sharing")
        stopButton.accessibilityIdentifier = "group-live-banner-stop"
        stopButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        stopButton.setContentHuggingPriority(.required, for: .horizontal)
        stopButton.addAction(UIAction { [weak self] _ in self?.onStop() }, for: .primaryActionTriggered)

        stopBox.addSubview(stopButton)
        stopBox.setContentHuggingPriority(.required, for: .horizontal)
        opener.setContentHuggingPriority(.defaultLow - 1, for: .horizontal)
        let row = UIStackView(arrangedSubviews: [opener, stopBox])
        addSubview(capsule)
        capsule.contentView.addSubview(row)
        let avatarView: UIView = avatars.view
        for view in [avatarView, text] { opener.addSubview(view) }
        for view in [capsule, row, avatarView, text, stopButton] { view.translatesAutoresizingMaskIntoConstraints = false }
        let textTrailing = text.trailingAnchor.constraint(equalTo: opener.trailingAnchor, constant: -Spacing.l)
        self.textTrailing = textTrailing
        NSLayoutConstraint.activate([
            capsule.topAnchor.constraint(equalTo: topAnchor),
            capsule.leadingAnchor.constraint(equalTo: leadingAnchor),
            capsule.trailingAnchor.constraint(equalTo: trailingAnchor),
            capsule.bottomAnchor.constraint(equalTo: bottomAnchor),
            capsule.heightAnchor.constraint(greaterThanOrEqualToConstant: Self.height),
            row.topAnchor.constraint(equalTo: capsule.contentView.topAnchor),
            row.bottomAnchor.constraint(equalTo: capsule.contentView.bottomAnchor),
            row.leadingAnchor.constraint(equalTo: capsule.contentView.leadingAnchor),
            row.trailingAnchor.constraint(equalTo: capsule.contentView.trailingAnchor),
            avatarView.leadingAnchor.constraint(equalTo: opener.leadingAnchor, constant: (Self.height - Self.avatarSide) / 2 - 1),
            avatarView.centerYAnchor.constraint(equalTo: opener.centerYAnchor),
            text.leadingAnchor.constraint(equalTo: avatarView.trailingAnchor, constant: Spacing.s),
            textTrailing,
            text.centerYAnchor.constraint(equalTo: opener.centerYAnchor),
            text.topAnchor.constraint(greaterThanOrEqualTo: opener.topAnchor, constant: Spacing.s),
            stopButton.topAnchor.constraint(greaterThanOrEqualTo: stopBox.topAnchor, constant: Spacing.s),
            stopButton.leadingAnchor.constraint(equalTo: stopBox.leadingAnchor),
            stopButton.trailingAnchor.constraint(equalTo: stopBox.trailingAnchor, constant: -Spacing.m),
            stopButton.centerYAnchor.constraint(equalTo: stopBox.centerYAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    func attach(to parent: UIViewController) {
        parent.addChild(avatars)
        avatars.didMove(toParent: parent)
    }

    func configure(_ state: GroupLiveBannerState, online: Bool) {
        self.state = state
        self.online = online
        avatars.rootView = GroupLiveAvatars(sharers: Array(state.sharers.prefix(GroupLiveBannerState.maxShown)))
        titleLabel.text = state.title
        detailLabel.text = state.detail
        opener.accessibilityLabel = "\(state.title), \(state.detail)"
        stopBox.isHidden = !state.canStop
        textTrailing?.constant = state.canStop ? -Spacing.s : -Spacing.l
        updateStop()
    }

    private func updateStop() {
        stopButton.isEnabled = online && !isStopping
    }
}

private struct GroupLiveAvatars: View {
    let sharers: [GroupLiveBannerState.Sharer]

    var body: some View {
        HStack(spacing: -10) {
            ForEach(sharers, id: \.participantId) { sharer in
                AvatarView(name: sharer.name, avatar: sharer.avatar, size: 30)
                    .background(Color.cardBackground, in: Circle())
                    .overlay(Circle().stroke(Color.cardBackground, lineWidth: 2))
            }
        }
        .padding(1)
    }
}
