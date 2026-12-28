import UIKit

// The prediction above the chat composer: what the typed line would record, with Edit and Record.
final class QuickEntryCardView: UIVisualEffectView {
    struct Content: Equatable {
        var category: String?
        var title: String
        var amount: String
        var people: String
    }

    var onEdit: (() -> Void)?
    var onRecord: (() -> Void)?
    private let tile = UIView()
    private let icon = UIImageView()
    private let title = UILabel()
    private let detail = UILabel()
    private let edit = UIButton.capsule(.neutral)
    private let record = UIButton.capsule(.primary)

    init() {
        let glass = UIGlassEffect(style: .regular)
        glass.isInteractive = true
        super.init(effect: glass)
        cornerConfiguration = .uniformCorners(radius: .fixed(24))
        accessibilityIdentifier = "quick-entry-card"
        tile.layer.cornerRadius = 12
        tile.layer.cornerCurve = .continuous
        icon.contentMode = .scaleAspectFit
        title.font = .preferredFont(.body, weight: .semibold)
        title.adjustsFontForContentSizeCategory = true
        detail.font = .preferredFont(forTextStyle: .footnote)
        detail.textColor = .secondaryLabel
        detail.numberOfLines = 2
        detail.adjustsFontForContentSizeCategory = true
        edit.configuration?.title = String(localized: "Edit")
        edit.accessibilityIdentifier = "quick-entry-edit"
        edit.addAction(UIAction { [weak self] _ in self?.onEdit?() }, for: .primaryActionTriggered)
        record.configuration?.title = String(localized: "Record")
        record.accessibilityIdentifier = "quick-entry-record"
        record.addAction(UIAction { [weak self] _ in self?.onRecord?() }, for: .primaryActionTriggered)

        let text = UIStackView(arrangedSubviews: [title, detail])
        text.axis = .vertical
        text.spacing = 2
        let buttons = UIStackView(arrangedSubviews: [edit, record])
        buttons.spacing = Spacing.s
        for button in [edit, record] {
            button.setContentCompressionResistancePriority(.required, for: .horizontal)
            button.setContentHuggingPriority(.required, for: .horizontal)
        }
        title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        detail.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let row = UIStackView(arrangedSubviews: [tile, text, buttons])
        row.spacing = Spacing.m
        row.alignment = .center
        [tile, icon, row].forEach { $0.translatesAutoresizingMaskIntoConstraints = false }
        tile.addSubview(icon)
        contentView.addSubview(row)
        NSLayoutConstraint.activate([
            tile.widthAnchor.constraint(equalToConstant: 40),
            tile.heightAnchor.constraint(equalToConstant: 40),
            icon.widthAnchor.constraint(equalToConstant: 28),
            icon.heightAnchor.constraint(equalToConstant: 28),
            icon.centerXAnchor.constraint(equalTo: tile.centerXAnchor),
            icon.centerYAnchor.constraint(equalTo: tile.centerYAnchor),
            row.topAnchor.constraint(equalTo: contentView.topAnchor, constant: Spacing.m),
            row.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -Spacing.m),
            row.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: Spacing.m),
            row.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -Spacing.m),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    func configure(_ content: Content) {
        let color = CategoryStyle.color(for: content.category)
        icon.image = UIImage(named: CategoryStyle.illustration(for: content.category))
        icon.alpha = content.category == nil ? 0.45 : 1
        tile.backgroundColor = content.category == nil ? UIColor.kin.withAlphaComponent(0.06) : color.withAlphaComponent(0.12)
        title.text = content.title
        detail.text = "\(content.amount)\n\(content.people)"
        accessibilityElements = [title, detail, edit, record]
    }
}
