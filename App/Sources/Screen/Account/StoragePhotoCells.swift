import UIKit

final class StoragePhotoCell: UICollectionViewCell {
    var source: StoragePhotosViewController.Source?
    var loading: Task<Void, Never>?
    var image: UIImage? {
        didSet {
            imageView.image = image
            placeholder.isHidden = image != nil
        }
    }

    private let imageView = UIImageView()
    private let placeholder = UIImageView()
    private let check = UIImageView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        contentView.backgroundColor = .cardBackground
        contentView.layer.cornerRadius = Spacing.s
        contentView.layer.cornerCurve = .continuous
        contentView.clipsToBounds = true
        imageView.contentMode = .scaleAspectFill
        imageView.clipsToBounds = true
        placeholder.contentMode = .scaleAspectFit
        placeholder.alpha = 0.5
        check.layer.shadowColor = UIColor.black.cgColor
        check.layer.shadowRadius = 2
        check.layer.shadowOffset = .zero
        for view in [imageView, placeholder, check] {
            view.translatesAutoresizingMaskIntoConstraints = false
            contentView.addSubview(view)
        }
        NSLayoutConstraint.activate([
            imageView.topAnchor.constraint(equalTo: contentView.topAnchor),
            imageView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            imageView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            imageView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            placeholder.centerXAnchor.constraint(equalTo: contentView.centerXAnchor),
            placeholder.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
            placeholder.widthAnchor.constraint(equalToConstant: 28),
            placeholder.heightAnchor.constraint(equalToConstant: 28),
            check.topAnchor.constraint(equalTo: contentView.topAnchor, constant: Spacing.xs),
            check.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -Spacing.xs),
        ])
        isAccessibilityElement = true
        accessibilityLabel = String(localized: "Photo")
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (cell: StoragePhotoCell, _) in cell.updateSelection() }
        updateSelection()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    func configure(kind: StoragePhotosViewController.Kind) {
        placeholder.image = MusubiIcon.uiImage(for: kind == .group ? "icloud" : "photo")
    }

    override var isSelected: Bool {
        didSet { updateSelection() }
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        loading?.cancel()
        loading = nil
        source = nil
        image = nil
    }

    private func updateSelection() {
        contentView.layer.borderWidth = isSelected ? 3 : 0
        contentView.layer.borderColor = tintColor.resolvedColor(with: traitCollection).cgColor
        let style = UIImage.SymbolConfiguration(textStyle: .title3)
        check.preferredSymbolConfiguration = isSelected ? style.applying(UIImage.SymbolConfiguration(paletteColors: [.white, tintColor])) : style
        check.image = UIImage(systemName: isSelected ? "checkmark.circle.fill" : "circle")
        check.tintColor = .white
        check.layer.shadowOpacity = isSelected ? 0 : 0.35
        accessibilityTraits = isSelected ? [.button, .selected] : .button
    }
}

final class StoragePhotoGroupHeader: UICollectionReusableView {
    var onToggle: (() -> Void)?
    var allSelected = false {
        didSet { toggle.configuration?.title = allSelected ? String(localized: "Deselect All") : String(localized: "Select All") }
    }

    private let title = UILabel()
    private let detail = UILabel()
    private let toggle = UIButton(configuration: .plain())

    override init(frame: CGRect) {
        super.init(frame: frame)
        title.font = .appPreferredFont(forTextStyle: .headline)
        detail.font = .monospacedDigitSystemFont(ofSize: UIFont.appPreferredFont(forTextStyle: .footnote).pointSize, weight: .regular)
        detail.textColor = .secondaryLabel
        for label in [title, detail] {
            label.adjustsFontForContentSizeCategory = true
            label.numberOfLines = 0
        }
        toggle.configuration?.contentInsets = .zero
        toggle.setContentCompressionResistancePriority(.required, for: .horizontal)
        toggle.setContentHuggingPriority(.required, for: .horizontal)
        toggle.addAction(UIAction { [weak self] _ in self?.onToggle?() }, for: .primaryActionTriggered)
        let labels = UIStackView(arrangedSubviews: [title, detail])
        labels.axis = .vertical
        labels.spacing = 2
        let row = UIStackView(arrangedSubviews: [labels, toggle])
        row.alignment = .center
        row.spacing = Spacing.s
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: topAnchor),
            row.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -Spacing.s),
            row.leadingAnchor.constraint(equalTo: leadingAnchor),
            row.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
        allSelected = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    func configure(title: String, detail: String) {
        self.title.text = title
        self.detail.text = detail
    }
}

final class StoragePhotoNoteView: UICollectionReusableView {
    private let note = UILabel()
    private let error = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        note.textColor = .secondaryLabel
        error.textColor = .systemRed
        let stack = UIStackView(arrangedSubviews: [note, error])
        stack.axis = .vertical
        stack.spacing = Spacing.s
        for label in [note, error] {
            label.font = .appPreferredFont(forTextStyle: .footnote)
            label.adjustsFontForContentSizeCategory = true
            label.numberOfLines = 0
        }
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -Spacing.xl),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    func configure(note: String, error: String?) {
        self.note.text = note
        self.error.text = error
        self.error.isHidden = error == nil
    }
}
